import SwiftUI

/// Smart Sky Planner backed by bundled offline OpenNGC (`TargetsCatalog.json`, ~12,500+
/// Messier, Caldwell, NGC, and IC objects + Solar System planets), real-time offline ephemeris,
/// Moon-aware Filter Auto-Recommender, and active-rig framing fit badges.
struct TargetsView: View {
    @Bindable var viewModel: DashboardViewModel

    @State private var searchText = ""
    @State private var selectedFilter: TargetFilter = .bestNow
    @State private var selectedTarget: TargetNightReport?
    @State private var displayedReports: [TargetNightReport] = []
    @State private var recommendationsByTargetID: [String: IntegrationRecommendation] = [:]
    @State private var isSearching = false
    @State private var filterTask: Task<Void, Never>?
    @FocusState private var isSearchFieldFocused: Bool

    private var catalogStore: TargetCatalogStore { .shared }
    private var sessionStore: SessionLogStore { .shared }

    private enum TargetFilter: String, CaseIterable, Identifiable {
        case bestNow = "Best Now"
        case inProgress = "In Progress"
        case nebulae = "Nebulae"
        case galaxies = "Galaxies"
        case clusters = "Clusters"
        case wideField = "Wide-Field"
        case moonSafe = "Moon-Safe >45°"

        var id: String { rawValue }
    }

    private var isSearchActive: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let nv = viewModel.nightVisionEnabled

        NavigationStack {
            ZStack {
                AstroCanvasBackground(nightVision: nv)

                VStack(alignment: .leading, spacing: 10) {
                    pinnedSearchField(nightVision: nv)
                        .padding(.horizontal, 18)

                    if !isSearchActive {
                        filterChipsBar(nightVision: nv)
                    }

                    // Active rig context + catalog coverage line
                    HStack {
                        Text(viewModel.activeRig.formattedSummary)
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                        Spacer()
                        if isSearching || (!catalogStore.isLoaded && displayedReports.isEmpty) {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(AstroTheme.accent(nightVision: nv))
                        } else {
                            let totalCatalog = catalogStore.totalCount
                            Text(
                                isSearchActive
                                    ? "\(displayedReports.count) MATCHES"
                                    : (totalCatalog > 0
                                        ? "\(displayedReports.count) / \(totalCatalog) OBJ"
                                        : "\(displayedReports.count) OBJ")
                            )
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                        }
                    }
                    .padding(.horizontal, 18)

                    InstrumentDivider(nightVision: nv)
                        .padding(.horizontal, 18)

                    if displayedReports.isEmpty {
                        emptyState(nightVision: nv)
                    } else {
                        List {
                            ForEach(displayedReports) { report in
                                let canonicalID = report.target.canonicalTargetID
                                let progress = sessionStore.progressSummary(forCanonicalID: canonicalID)
                                let customGoal = sessionStore.customGoalMinutes(forCanonicalID: canonicalID)
                                let recommendation = recommendationsByTargetID[report.id]
                                Button {
                                    selectedTarget = report
                                } label: {
                                    TargetRowView(
                                        report: report,
                                        nightVision: nv,
                                        progress: progress,
                                        customGoalMinutes: customGoal,
                                        recommendation: recommendation
                                    )
                                }
                                .buttonStyle(.plain)
                                .listRowBackground(Color.clear)
                                .listRowInsets(EdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 18))
                                .listRowSeparatorTint(AstroTheme.gridline(nightVision: nv))
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                        .scrollIndicators(.hidden)
                        .scrollDismissesKeyboard(.interactively)
                        .environment(\.defaultMinListRowHeight, 10)
                    }
                }
                .padding(.top, 8)
            }
            .navigationTitle("Targets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        viewModel.toggleNightVision()
                    } label: {
                        Image(systemName: nv ? "eye.fill" : "eye")
                            .foregroundStyle(nv ? AstroTheme.redPrimary : AstroTheme.primaryText(nightVision: false))
                    }
                }
            }
            .toolbarBackground(AstroTheme.canvas(nightVision: nv), for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
            .onAppear {
                TargetCatalogStore.shared.ensureLoaded()
                SessionLogStore.shared.ensureLoaded()
                scheduleResultsRefresh(debounceMs: 0)
            }
            .onDisappear {
                filterTask?.cancel()
                filterTask = nil
            }
            .onChange(of: searchText) { _, newValue in
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                scheduleResultsRefresh(debounceMs: trimmed.isEmpty ? 0 : 180)
            }
            .onChange(of: selectedFilter) { _, _ in
                scheduleResultsRefresh(debounceMs: 0)
            }
            .onChange(of: viewModel.snapshot?.generatedAt) { _, _ in
                scheduleResultsRefresh(debounceMs: 0)
            }
            .onChange(of: viewModel.snapshot?.isTargetsCatalogReady) { _, _ in
                scheduleResultsRefresh(debounceMs: 0)
            }
            .onChange(of: viewModel.activeLocation.bortleClass) { _, _ in
                recomputeDisplayedRecommendations()
            }
            .onChange(of: viewModel.activeRig) { _, _ in
                recomputeDisplayedRecommendations()
            }
            .onChange(of: sessionStore.progressRevision) { _, _ in
                if selectedFilter == .inProgress {
                    scheduleResultsRefresh(debounceMs: 0)
                }
            }
            .sheet(item: $selectedTarget) { report in
                if let snapshot = viewModel.snapshot {
                    TargetDetailView(
                        report: report,
                        twilight: snapshot.twilight,
                        moon: snapshot.moon,
                        viewModel: viewModel
                    )
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                }
            }
        }
    }

    @ViewBuilder
    private func emptyState(nightVision nv: Bool) -> some View {
        VStack(spacing: 8) {
            if isSearching || (!catalogStore.isLoaded && !isSearchActive) {
                ProgressView()
                    .tint(AstroTheme.accent(nightVision: nv))
                Text(isSearching ? "Searching OpenNGC catalog…" : "Loading offline OpenNGC catalog…")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
            } else if !isSearchActive && selectedFilter == .inProgress {
                Image(systemName: "chart.bar.doc.horizontal")
                    .font(.title3)
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                Text("No targets in progress")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                Text("Open any target to log an imaging session or set a custom integration goal.")
                    .font(.caption2)
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            } else {
                Image(systemName: "magnifyingglass")
                    .font(.title3)
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                Text("No matching targets")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                Text("Try Messier (M31), Caldwell (C33), NGC (NGC 7000), or IC (IC 1805)")
                    .font(.caption2)
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 52)
    }

    private func recomputeDisplayedRecommendations() {
        recommendationsByTargetID = Self.buildRecommendations(
            for: displayedReports,
            bortle: viewModel.activeLocation.bortleClass,
            rig: viewModel.activeRig
        )
    }

    private nonisolated static func buildRecommendations(
        for reports: [TargetNightReport],
        bortle: Int,
        rig: RigProfile
    ) -> [String: IntegrationRecommendation] {
        var map: [String: IntegrationRecommendation] = [:]
        map.reserveCapacity(reports.count)
        for report in reports {
            map[report.id] = IntegrationRecommender.recommend(
                for: report.target,
                bortleClass: bortle,
                rig: rig,
                filterChoice: report.filterRecommendation.choice
            )
        }
        return map
    }

    private func scheduleResultsRefresh(debounceMs: Int) {
        filterTask?.cancel()

        guard let snapshot = viewModel.snapshot else {
            displayedReports = []
            recommendationsByTargetID = [:]
            isSearching = false
            return
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeFilter = selectedFilter
        let rig = viewModel.activeRig
        let bortle = viewModel.activeLocation.bortleClass

        // In Progress filter: includes all showcase AND non-showcase OpenNGC targets with logged time or custom goals.
        if query.isEmpty && activeFilter == .inProgress {
            let trackedIDs = sessionStore.trackedTargetIDs
            let progressByID = sessionStore.progressByTargetID
            let goalsByID = sessionStore.targetGoals

            if trackedIDs.isEmpty {
                isSearching = false
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) {
                    displayedReports = []
                    recommendationsByTargetID = [:]
                }
                return
            }

            let prebuiltReports = snapshot.targetReports
            let referenceDate = snapshot.generatedAt
            let location = snapshot.location
            let twilight = snapshot.twilight
            let moon = snapshot.moon
            let timeZone = snapshot.displayTimeZone

            filterTask = Task {
                let payload = await TargetCatalogLoader.shared.loadPayload()
                guard !Task.isCancelled else { return }

                let (evaluated, recs) = await Task.detached(priority: .userInitiated) {
                    var prebuiltByCanonical: [String: TargetNightReport] = [:]
                    prebuiltByCanonical.reserveCapacity(prebuiltReports.count)
                    for report in prebuiltReports {
                        prebuiltByCanonical[report.target.canonicalTargetID] = report
                    }

                    var results: [TargetNightReport] = []
                    results.reserveCapacity(trackedIDs.count)

                    for canonicalID in trackedIDs {
                        if let existing = prebuiltByCanonical[canonicalID] {
                            results.append(existing)
                        } else if let target = payload.target(forCanonicalID: canonicalID) {
                            results.append(
                                TargetCatalog.buildReport(
                                    for: target,
                                    referenceDate: referenceDate,
                                    location: location,
                                    twilight: twilight,
                                    moon: moon,
                                    rig: rig,
                                    timeZone: timeZone
                                )
                            )
                        }
                    }

                    let sorted = results.sorted { lhs, rhs in
                        let lID = lhs.target.canonicalTargetID
                        let rID = rhs.target.canonicalTargetID
                        let lDate = progressByID[lID]?.lastShotDate ?? goalsByID[lID]?.updatedAt ?? .distantPast
                        let rDate = progressByID[rID]?.lastShotDate ?? goalsByID[rID]?.updatedAt ?? .distantPast
                        if lDate != rDate { return lDate > rDate }
                        let lMins = progressByID[lID]?.totalLoggedMinutes ?? 0
                        let rMins = progressByID[rID]?.totalLoggedMinutes ?? 0
                        if abs(lMins - rMins) > 0.5 { return lMins > rMins }
                        return lhs.score > rhs.score
                    }
                    let recs = Self.buildRecommendations(for: sorted, bortle: bortle, rig: rig)
                    return (sorted, recs)
                }.value

                guard !Task.isCancelled else { return }
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) {
                    displayedReports = evaluated
                    recommendationsByTargetID = recs
                    isSearching = false
                }
            }
            return
        }

        // Fast synchronous path for non-search showcase filtering (no animation on bulk swaps)
        if query.isEmpty {
            isSearching = false
            let filtered = Self.filterShowcase(snapshot.targetReports, by: activeFilter)
            let recs = Self.buildRecommendations(for: filtered, bortle: bortle, rig: rig)
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                displayedReports = filtered
                recommendationsByTargetID = recs
            }
            return
        }

        // Debounced off-main full OpenNGC search + on-demand ephemeris evaluation
        isSearching = true
        let prebuiltReports = snapshot.targetReports
        let referenceDate = snapshot.generatedAt
        let location = snapshot.location
        let twilight = snapshot.twilight
        let moon = snapshot.moon
        let timeZone = snapshot.displayTimeZone

        filterTask = Task {
            if debounceMs > 0 {
                try? await Task.sleep(for: .milliseconds(debounceMs))
                guard !Task.isCancelled else { return }
            }

            let matchedTargets = await TargetCatalogLoader.shared.search(query, limit: 60)
            guard !Task.isCancelled else { return }

            let (evaluated, recs) = await Task.detached(priority: .userInitiated) {
                let prebuiltByID = Dictionary(
                    prebuiltReports.map { ($0.id, $0) },
                    uniquingKeysWith: { first, _ in first }
                )
                let reports = matchedTargets.map { target in
                    if let existing = prebuiltByID[target.id] {
                        return existing
                    }
                    return TargetCatalog.buildReport(
                        for: target,
                        referenceDate: referenceDate,
                        location: location,
                        twilight: twilight,
                        moon: moon,
                        rig: rig,
                        timeZone: timeZone
                    )
                }
                let recs = Self.buildRecommendations(for: reports, bortle: bortle, rig: rig)
                return (reports, recs)
            }.value

            guard !Task.isCancelled else { return }
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                displayedReports = evaluated
                recommendationsByTargetID = recs
                isSearching = false
            }
        }
    }

    private static func filterShowcase(
        _ reports: [TargetNightReport],
        by filter: TargetFilter
    ) -> [TargetNightReport] {
        reports.filter { report in
            switch filter {
            case .bestNow:
                report.isVisibleTonight
            case .inProgress:
                true
            case .nebulae:
                report.target.category == .nebula || report.target.category == .planetaryNebula
            case .galaxies:
                report.target.category == .galaxy
            case .clusters:
                report.target.category == .cluster
            case .wideField:
                report.target.isWideFieldCandidate || report.framingFit == .wideField
            case .moonSafe:
                report.isVisibleTonight && report.isMoonSafe
            }
        }
    }

    private func pinnedSearchField(nightVision nv: Bool) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))

                TextField(
                    "",
                    text: $searchText,
                    prompt: Text("Search Messier, Caldwell, NGC, IC, planet")
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                )
                .font(.subheadline)
                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                .tint(AstroTheme.accent(nightVision: nv))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($isSearchFieldFocused)

                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear target search")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .instrumentCard(nightVision: nv, cornerRadius: 12)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(
                        isSearchFieldFocused
                            ? (nv ? AstroTheme.redPrimary.opacity(0.75) : AstroTheme.accent(nightVision: false).opacity(0.45))
                            : Color.clear,
                        lineWidth: 0.75
                    )
            )

            if isSearchFieldFocused {
                Button("Cancel") {
                    searchText = ""
                    isSearchFieldFocused = false
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(AstroTheme.accent(nightVision: nv))
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.2), value: isSearchFieldFocused)
    }

    private func filterChipsBar(nightVision nv: Bool) -> some View {
        let trackedCount = sessionStore.trackedTargetIDs.count

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(TargetFilter.allCases) { filter in
                    let isSelected = selectedFilter == filter
                    let chipTitle: String = {
                        if filter == .inProgress && trackedCount > 0 {
                            return "\(filter.rawValue) (\(trackedCount))"
                        }
                        return filter.rawValue
                    }()
                    Button {
                        selectedFilter = filter
                    } label: {
                        Text(chipTitle)
                            .font(.caption.weight(isSelected ? .semibold : .medium))
                            .monospacedDigit()
                            .foregroundStyle(
                                isSelected
                                    ? AstroTheme.primaryText(nightVision: nv)
                                    : AstroTheme.secondaryText(nightVision: nv)
                            )
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .adaptiveGlass(
                                nightVision: nv,
                                in: Capsule(),
                                tint: isSelected ? AstroTheme.graphiteElevated.opacity(0.92) : nil,
                                interactive: true
                            )
                            .overlay(
                                isSelected
                                    ? Capsule().stroke(
                                        nv ? AstroTheme.redPrimary : Color.white.opacity(0.28),
                                        lineWidth: nv ? 0.9 : 0.6
                                    )
                                    : nil
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 2)
        }
    }
}

#Preview {
    TargetsView(viewModel: .preview())
        .preferredColorScheme(.dark)
}
