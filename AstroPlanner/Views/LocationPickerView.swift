import SwiftUI

struct LocationPickerView: View {
    @Bindable var viewModel: DashboardViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var autocomplete = LocationAutocompleteController()
    @State private var fallbackResults: [ObservingLocation] = []
    @State private var isRunningFallbackSearch = false
    @State private var resolvingSuggestionID: String?
    @State private var starringSuggestionID: String?
    @State private var resolveTask: Task<Void, Never>?
    @State private var starTask: Task<Void, Never>?
    @State private var fallbackSearchTask: Task<Void, Never>?
    @FocusState private var isSearchFocused: Bool

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        let nv = viewModel.nightVisionEnabled

        NavigationStack {
            ZStack {
                AstroCanvasBackground(nightVision: nv)

                VStack(spacing: 0) {
                    searchBar(nightVision: nv)
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                        .padding(.bottom, 6)

                    List {
                        if !trimmedQuery.isEmpty {
                            autocompleteResultsSection(nightVision: nv)
                        } else {
                            currentGPSSection(nightVision: nv)

                            if !viewModel.activeLocation.isCurrentLocation {
                                activeSiteSection(nightVision: nv)
                            }

                            bortleEstimateSection(nightVision: nv)

                            savedSitesSection(nightVision: nv)
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                    .scrollDismissesKeyboard(.interactively)
                }
            }
            .navigationTitle("Observing Site")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: query) { _, newValue in
                fallbackSearchTask?.cancel()
                fallbackSearchTask = nil
                fallbackResults = []
                isRunningFallbackSearch = false
                autocomplete.updateQuery(newValue)
            }
            .onDisappear {
                autocomplete.cancel()
                resolveTask?.cancel()
                resolveTask = nil
                starTask?.cancel()
                starTask = nil
                fallbackSearchTask?.cancel()
                fallbackSearchTask = nil
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                }
            }
            .toolbarBackground(AstroTheme.canvas(nightVision: nv), for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        }
    }

    // MARK: - Pinned Live Autocomplete Search Bar

    private func searchBar(nightVision nv: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))

            TextField(
                "",
                text: $query,
                prompt: Text("Search city, region, park, or address")
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
            )
            .font(.subheadline)
            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
            .tint(AstroTheme.accent(nightVision: nv))
            .autocorrectionDisabled()
            .submitLabel(.search)
            .focused($isSearchFocused)
            .onSubmit {
                handleSearchSubmit()
            }

            if !query.isEmpty {
                Button {
                    query = ""
                    fallbackResults = []
                    autocomplete.cancel()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear location search")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .instrumentCard(nightVision: nv, cornerRadius: 12)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    isSearchFocused
                        ? (nv ? AstroTheme.redPrimary.opacity(0.75) : AstroTheme.accent(nightVision: false).opacity(0.45))
                        : Color.clear,
                    lineWidth: 0.75
                )
        )
    }

    // MARK: - Live Autocomplete Suggestions

    @ViewBuilder
    private func autocompleteResultsSection(nightVision nv: Bool) -> some View {
        if !autocomplete.suggestions.isEmpty {
            Section("Suggestions") {
                ForEach(autocomplete.suggestions) { suggestion in
                    suggestionRow(suggestion, nightVision: nv)
                }
            }
            .listRowBackground(AstroTheme.surface(nightVision: nv))
        } else if !fallbackResults.isEmpty {
            Section("Search Results") {
                ForEach(fallbackResults) { place in
                    locationRow(place, showStar: true, nightVision: nv)
                }
            }
            .listRowBackground(AstroTheme.surface(nightVision: nv))
        } else if autocomplete.isSearching || isRunningFallbackSearch {
            Section("Suggestions") {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(AstroTheme.accent(nightVision: nv))
                    Text("Searching places…")
                        .font(.caption)
                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                }
            }
            .listRowBackground(AstroTheme.surface(nightVision: nv))
        } else {
            Section("Suggestions") {
                Text("No matching places found for “\(trimmedQuery)”.")
                    .font(.caption)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
            }
            .listRowBackground(AstroTheme.surface(nightVision: nv))
        }
    }

    private func suggestionRow(_ suggestion: LocationAutocompleteSuggestion, nightVision nv: Bool) -> some View {
        let isResolving = resolvingSuggestionID == suggestion.id
        let isStarring = starringSuggestionID == suggestion.id
        let isLikelySaved = viewModel.isSuggestionSaved(suggestion)

        return HStack(spacing: 10) {
            Button {
                selectSuggestion(suggestion)
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(suggestion.title)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                            .lineLimit(1)
                        if !suggestion.subtitle.isEmpty {
                            Text(suggestion.subtitle)
                                .font(.caption2)
                                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    if isResolving {
                        ProgressView()
                            .controlSize(.small)
                            .tint(AstroTheme.accent(nightVision: nv))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isResolving)

            Button {
                toggleStarForSuggestion(suggestion)
            } label: {
                if isStarring {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(AstroTheme.accent(nightVision: nv))
                        .frame(width: 28, height: 28)
                } else {
                    Image(systemName: isLikelySaved ? "star.fill" : "star")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(
                            isLikelySaved
                                ? (nv ? AstroTheme.redPrimary : AstroTheme.amberMarginal)
                                : AstroTheme.tertiaryText(nightVision: nv)
                        )
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                }
            }
            .buttonStyle(.plain)
            .disabled(isStarring)
            .accessibilityLabel(isLikelySaved ? "Remove \(suggestion.title) from Saved Sites" : "Save \(suggestion.title) to Saved Sites")
        }
    }

    // MARK: - Pinned Current GPS (No Star Needed)

    private func currentGPSSection(nightVision nv: Bool) -> some View {
        Section("Current GPS") {
            Button {
                dismiss()
                viewModel.requestCurrentLocation()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "location.fill")
                        .foregroundStyle(AstroTheme.accent(nightVision: nv))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(viewModel.currentGPSLocation?.name ?? "Use Current GPS Location")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                        if let gps = viewModel.currentGPSLocation {
                            Text("\(gps.coordinateSummary)  ·  B\(gps.bortleClass)")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                        } else {
                            Text("Updates coordinates, elevation, and local forecast")
                                .font(.caption2)
                                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                        }
                    }
                    Spacer()
                    if viewModel.isLocating {
                        ProgressView()
                            .controlSize(.small)
                            .tint(AstroTheme.accent(nightVision: nv))
                    } else if viewModel.activeLocation.isCurrentLocation {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(AstroTheme.accent(nightVision: nv))
                    }
                }
            }
        }
        .listRowBackground(AstroTheme.surface(nightVision: nv))
    }

    // MARK: - Active Non-GPS Site (With Save Star)

    private func activeSiteSection(nightVision nv: Bool) -> some View {
        let active = viewModel.activeLocation
        let isSaved = viewModel.isLocationSaved(active)

        return Section("Active Site") {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(active.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                        Text("\(active.coordinateSummary)  ·  B\(active.bortleClass)")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                    }

                    Spacer(minLength: 4)

                    Button {
                        viewModel.toggleSavedLocation(active)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isSaved ? "star.fill" : "star")
                                .font(.system(size: 13, weight: .semibold))
                            Text(isSaved ? "Saved" : "Save")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(
                            isSaved
                                ? (nv ? AstroTheme.redPrimary : AstroTheme.amberMarginal)
                                : AstroTheme.secondaryText(nightVision: nv)
                        )
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            nv ? Color.black : AstroTheme.subtleSurface(nightVision: false),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.5)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isSaved ? "Remove active site from Saved Sites" : "Save active site to Saved Sites")
                }

                if active.isBroadRegion {
                    HStack(spacing: 5) {
                        Image(systemName: "map")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(AstroTheme.accent(nightVision: nv))
                        Text("Broad region centroid — select a specific town or park for local twilight & timezone accuracy.")
                            .font(.caption2)
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .listRowBackground(AstroTheme.surface(nightVision: nv))
    }

    // MARK: - Bortle Estimate Stepper

    private func bortleEstimateSection(nightVision nv: Bool) -> some View {
        Section("Bortle Estimate") {
            Stepper(value: Binding(
                get: { viewModel.activeLocation.bortleClass },
                set: { viewModel.updateBortleClass($0) }
            ), in: 1...9) {
                HStack {
                    Text("Bortle \(viewModel.activeLocation.bortleClass)")
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                    Spacer()
                    Text(String(format: "SQM %.1f · %@", viewModel.activeLocation.estimatedSQM, viewModel.activeLocation.bortleDescription))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                }
            }
            if viewModel.activeLocation.isBortleManualOverride {
                Button("Reset to GPS Estimate") {
                    viewModel.resetBortleToEstimate()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(AstroTheme.accent(nightVision: nv))
            }
        }
        .listRowBackground(AstroTheme.surface(nightVision: nv))
    }

    // MARK: - Starred Saved Sites

    private func savedSitesSection(nightVision nv: Bool) -> some View {
        Section("Saved Sites") {
            if viewModel.savedLocations.isEmpty {
                Text("Star any searched location to keep it in Saved Sites with offline forecast caching.")
                    .font(.caption)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
            } else {
                ForEach(viewModel.savedLocations) { site in
                    locationRow(site, showStar: true, nightVision: nv)
                }
            }
        }
        .listRowBackground(AstroTheme.surface(nightVision: nv))
    }

    private func locationRow(_ site: ObservingLocation, showStar: Bool, nightVision nv: Bool) -> some View {
        let isSaved = viewModel.isLocationSaved(site)
        let isActive = viewModel.activeLocation.representsSameSite(as: site)

        return HStack(spacing: 10) {
            Button {
                viewModel.selectLocation(site)
                dismiss()
            } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(site.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                        Text("\(site.coordinateSummary)  ·  B\(site.bortleClass)")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                    }
                    Spacer(minLength: 4)
                    if isActive {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(AstroTheme.accent(nightVision: nv))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showStar && !site.isCurrentLocation {
                Button {
                    viewModel.toggleSavedLocation(site)
                } label: {
                    Image(systemName: isSaved ? "star.fill" : "star")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(
                            isSaved
                                ? (nv ? AstroTheme.redPrimary : AstroTheme.amberMarginal)
                                : AstroTheme.tertiaryText(nightVision: nv)
                        )
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isSaved ? "Remove \(site.name) from Saved Sites" : "Save \(site.name) to Saved Sites")
            }
        }
    }

    // MARK: - Actions

    private func selectSuggestion(_ suggestion: LocationAutocompleteSuggestion) {
        resolveTask?.cancel()
        resolvingSuggestionID = suggestion.id
        resolveTask = Task {
            let resolved = await viewModel.resolveSuggestion(suggestion)
            guard !Task.isCancelled else { return }
            resolvingSuggestionID = nil
            if let resolved {
                viewModel.selectLocation(resolved)
                dismiss()
            }
        }
    }

    private func toggleStarForSuggestion(_ suggestion: LocationAutocompleteSuggestion) {
        starTask?.cancel()
        starringSuggestionID = suggestion.id
        starTask = Task {
            let resolved = await viewModel.resolveSuggestion(suggestion)
            guard !Task.isCancelled else { return }
            starringSuggestionID = nil
            if let resolved {
                viewModel.toggleSavedLocation(resolved)
            }
        }
    }

    private func handleSearchSubmit() {
        if let first = autocomplete.suggestions.first {
            selectSuggestion(first)
            return
        }
        guard !trimmedQuery.isEmpty else { return }
        fallbackSearchTask?.cancel()
        isRunningFallbackSearch = true
        let q = trimmedQuery
        fallbackSearchTask = Task {
            let results = await viewModel.searchPlaces(q)
            guard !Task.isCancelled else { return }
            fallbackResults = results
            isRunningFallbackSearch = false
            fallbackSearchTask = nil
        }
    }
}
