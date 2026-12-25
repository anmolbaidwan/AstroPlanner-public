import SwiftUI

/// Tab 4 — Sites, Location Search, Sky Quality Controls & Display Preferences.
/// Uses native MapKit autocomplete & natural-language place search (zero hardcoded presets),
/// high-contrast Bortle badges, Bortle fine-tuning, and plain-English settings copy.
struct SitesAndDisplayTVView: View {
    let locationStore: TVLocationStore
    let viewModel: MissionControlViewModel

    @State private var searchController = TVLocationSearchController()
    @State private var queryText = ""

    private let suggestionColumns = [
        GridItem(.flexible(minimum: 420), spacing: 18),
        GridItem(.flexible(minimum: 420), spacing: 18)
    ]

    private let siteColumns = [
        GridItem(.flexible(minimum: 300), spacing: 22),
        GridItem(.flexible(minimum: 300), spacing: 22),
        GridItem(.flexible(minimum: 300), spacing: 22)
    ]

    var body: some View {
        let nv = locationStore.nightVisionEnabled
        let selected = locationStore.selectedLocation
        let tz = viewModel.siteTimeZone(for: selected)

        TVScreenContainer(nightVision: nv, showHeroVignette: true) {
            header(nightVision: nv)

            locationSearchSection(nightVision: nv)

            if let selected {
                activeSiteSkyQualityCard(site: selected, nightVision: nv)
            }

            savedSitesSection(selected: selected, nightVision: nv)

            refreshSection(selected: selected, timeZone: tz, nightVision: nv)

            displayAndUnitsSection(nightVision: nv)
        }
        .onChange(of: queryText) { _, newValue in
            searchController.updateQuery(newValue)
        }
    }

    // MARK: - Header

    private func header(nightVision nv: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("SITES & DISPLAY")
                .font(.system(size: 15, weight: .bold))
                .tracking(2.0)
                .foregroundStyle(AstroTheme.accent(nightVision: nv))

            Text("Observing Sites & Settings")
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))

            Text("Search and save dark-sky locations, adjust local sky quality, or switch to Red Night Mode.")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
        }
    }

    // MARK: - Real MapKit Location Search (No Hardcoded Presets)

    private func locationSearchSection(nightVision nv: Bool) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Text("SEARCH LOCATIONS")
                    .font(.system(size: 15, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))

                if searchController.isSearching || searchController.isResolving {
                    ProgressView()
                        .tint(AstroTheme.accent(nightVision: nv))
                }

                Spacer()
            }

            HStack(spacing: 16) {
                HStack(spacing: 14) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(AstroTheme.accent(nightVision: nv))

                    TextField("Search city, park, observatory, or region…", text: $queryText)
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                        .submitLabel(.search)
                        .onSubmit {
                            Task {
                                await searchController.searchNaturalLanguage(queryText)
                            }
                        }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 14)
                .background(
                    nv ? Color.black : AstroTheme.graphiteElevated.opacity(0.75),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 1)
                )

                Button {
                    Task {
                        await searchController.searchNaturalLanguage(queryText)
                    }
                } label: {
                    Text("Search")
                        .font(.system(size: 19, weight: .bold))
                }
                .buttonStyle(
                    TVPillButtonStyle(
                        nightVision: nv,
                        isSelected: !queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                        horizontalPadding: 28,
                        verticalPadding: 15
                    )
                )

                if !queryText.isEmpty || !searchController.suggestions.isEmpty || !searchController.fallbackResults.isEmpty {
                    Button {
                        queryText = ""
                        searchController.cancel()
                    } label: {
                        Text("Clear")
                            .font(.system(size: 19, weight: .semibold))
                    }
                    .buttonStyle(
                        TVPillButtonStyle(
                            nightVision: nv,
                            isSelected: false,
                            horizontalPadding: 24,
                            verticalPadding: 15
                        )
                    )
                }
            }
            .focusSection()

            if let error = searchController.searchError {
                Text(error)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(AstroTheme.warningColor(nightVision: nv))
            }

            if !searchController.suggestions.isEmpty {
                LazyVGrid(columns: suggestionColumns, spacing: 14) {
                    ForEach(searchController.suggestions) { suggestion in
                        Button {
                            Task {
                                if let resolved = await searchController.resolveSuggestion(suggestion) {
                                    applyNewLocation(resolved)
                                }
                            }
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "mappin.and.ellipse")
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(AstroTheme.accent(nightVision: nv))

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(suggestion.title)
                                        .font(.system(size: 20, weight: .bold))
                                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                        .lineLimit(1)

                                    if !suggestion.subtitle.isEmpty {
                                        Text(suggestion.subtitle)
                                            .font(.system(size: 15, weight: .medium))
                                            .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                                            .lineLimit(1)
                                    }
                                }

                                Spacer(minLength: 10)

                                Text("Add & Select")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(AstroTheme.accent(nightVision: nv))
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 16)
                        }
                        .buttonStyle(TVFocusCardButtonStyle(nightVision: nv, cornerRadius: 16, focusScale: 1.02))
                    }
                }
                .focusSection()
            } else if !searchController.fallbackResults.isEmpty {
                LazyVGrid(columns: suggestionColumns, spacing: 14) {
                    ForEach(searchController.fallbackResults) { candidate in
                        Button {
                            applyNewLocation(candidate)
                        } label: {
                            HStack(spacing: 14) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(candidate.name)
                                        .font(.system(size: 20, weight: .bold))
                                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                        .lineLimit(1)

                                    HStack(spacing: 10) {
                                        TVBortleBadge(bortleClass: candidate.bortleClass, nightVision: nv, compact: true)
                                        Text(String(format: "%.2f°, %.2f°", candidate.latitude, candidate.longitude))
                                            .font(.system(size: 15, weight: .medium))
                                            .monospacedDigit()
                                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                                    }
                                }

                                Spacer(minLength: 10)

                                Text("Add & Select")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(AstroTheme.accent(nightVision: nv))
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 16)
                        }
                        .buttonStyle(TVFocusCardButtonStyle(nightVision: nv, cornerRadius: 16, focusScale: 1.02))
                    }
                }
                .focusSection()
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .instrumentCard(nightVision: nv, cornerRadius: 22)
    }

    private func applyNewLocation(_ location: ObservingLocation) {
        locationStore.selectLocation(location)
        queryText = ""
        searchController.cancel()
        Task {
            await viewModel.refresh(for: location, force: false)
        }
    }

    // MARK: - Active Site & Sky Quality Controls

    private func activeSiteSkyQualityCard(site: ObservingLocation, nightVision nv: Bool) -> some View {
        let sqm = BortleEstimator.sqmEstimate(for: site.bortleClass)
        let skyDescription = BortleEstimator.description(for: site.bortleClass)
        let milkyWayNote = BortleEstimator.milkyWayNote(for: site.bortleClass)

        return HStack(alignment: .center, spacing: 28) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Text("ACTIVE OBSERVING SITE")
                        .font(.system(size: 14, weight: .bold))
                        .tracking(1.4)
                        .foregroundStyle(AstroTheme.accent(nightVision: nv))

                    if site.isBortleManualOverride {
                        Text("Custom Bortle")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 3)
                            .background(
                                nv ? Color.black : AstroTheme.graphiteElevated,
                                in: Capsule()
                            )
                            .overlay(Capsule().stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.8))
                    }
                }

                HStack(spacing: 14) {
                    Text(site.name)
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                        .lineLimit(1)

                    TVBortleBadge(bortleClass: site.bortleClass, sqm: sqm, nightVision: nv)
                }

                Text("\(skyDescription) · \(milkyWayNote)")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                    .lineLimit(2)

                HStack(spacing: 20) {
                    Text(String(format: "%.3f°, %.3f°", site.latitude, site.longitude))
                        .font(.system(size: 15, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))

                    Text(site.timeZoneIdentifier ?? site.localTimeZone.identifier)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Bortle Class Fine-Tuning Controls
            VStack(alignment: .trailing, spacing: 12) {
                Text("ADJUST SKY QUALITY")
                    .font(.system(size: 13, weight: .bold))
                    .tracking(1.1)
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))

                HStack(spacing: 12) {
                    Button {
                        locationStore.updateBortleClass(site.bortleClass - 1, for: site.id)
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 20, weight: .bold))
                            .frame(width: 28)
                    }
                    .buttonStyle(TVPillButtonStyle(nightVision: nv, isSelected: false, horizontalPadding: 18, verticalPadding: 12))
                    .disabled(site.bortleClass <= 1)

                    Text("Class \(site.bortleClass)")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(BortleEstimator.badgeForegroundColor(for: site.bortleClass, nightVision: nv))
                        .frame(minWidth: 100)

                    Button {
                        locationStore.updateBortleClass(site.bortleClass + 1, for: site.id)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 20, weight: .bold))
                            .frame(width: 28)
                    }
                    .buttonStyle(TVPillButtonStyle(nightVision: nv, isSelected: false, horizontalPadding: 18, verticalPadding: 12))
                    .disabled(site.bortleClass >= 9)
                }

                if site.isBortleManualOverride {
                    Button {
                        locationStore.resetBortleToEstimate(for: site.id)
                    } label: {
                        Text("Reset to Estimate")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .buttonStyle(TVPillButtonStyle(nightVision: nv, isSelected: false, horizontalPadding: 18, verticalPadding: 8))
                }
            }
            .focusSection()
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .instrumentCard(nightVision: nv, cornerRadius: 22)
    }

    // MARK: - Saved Sites Grid

    private func savedSitesSection(selected: ObservingLocation?, nightVision nv: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("SAVED SITES")
                    .font(.system(size: 15, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))

                if !locationStore.savedLocations.isEmpty {
                    Text("(\(locationStore.savedLocations.count))")
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                }

                Spacer()
            }

            if locationStore.savedLocations.isEmpty {
                HStack(spacing: 16) {
                    Image(systemName: "map")
                        .font(.system(size: 32, weight: .medium))
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))

                    VStack(alignment: .leading, spacing: 4) {
                        Text("No observing sites saved yet")
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                        Text("Use Search Locations above to add your backyard, observatory, or favorite dark-sky park.")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                    }
                }
                .padding(26)
                .frame(maxWidth: .infinity, alignment: .leading)
                .instrumentCard(nightVision: nv, cornerRadius: 20)
            } else {
                LazyVGrid(columns: siteColumns, spacing: 22) {
                    ForEach(locationStore.savedLocations) { site in
                        let isSelected = site.id == selected?.id

                        VStack(alignment: .leading, spacing: 10) {
                            Button {
                                locationStore.selectLocation(site)
                                Task {
                                    await viewModel.refresh(for: site, force: false)
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 12) {
                                    HStack(alignment: .center, spacing: 10) {
                                        Text(site.name)
                                            .font(.system(size: 22, weight: .bold))
                                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                            .lineLimit(1)

                                        Spacer(minLength: 8)

                                        if isSelected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 24))
                                                .foregroundStyle(AstroTheme.accent(nightVision: nv))
                                        }
                                    }

                                    HStack(spacing: 10) {
                                        TVBortleBadge(bortleClass: site.bortleClass, nightVision: nv, compact: true)

                                        if let elev = site.elevationMeters {
                                            Text(locationStore.unitSystem.formatElevation(elev))
                                                .font(.system(size: 15, weight: .semibold))
                                                .monospacedDigit()
                                                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                                        }
                                    }

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(String(format: "%.3f°, %.3f°", site.latitude, site.longitude))
                                            .font(.system(size: 15, weight: .medium))
                                            .monospacedDigit()
                                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))

                                        Text(site.timeZoneIdentifier ?? site.localTimeZone.identifier)
                                            .font(.system(size: 14, weight: .medium))
                                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                                            .lineLimit(1)
                                    }
                                }
                                .padding(22)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(
                                TVFocusCardButtonStyle(
                                    nightVision: nv,
                                    cornerRadius: 18,
                                    isSelected: isSelected,
                                    focusScale: 1.025
                                )
                            )

                            HStack {
                                Spacer()
                                Button {
                                    removeSite(site)
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "trash")
                                            .font(.system(size: 13, weight: .bold))
                                        Text("Remove")
                                            .font(.system(size: 14, weight: .semibold))
                                    }
                                }
                                .buttonStyle(
                                    TVPillButtonStyle(
                                        nightVision: nv,
                                        isSelected: false,
                                        accentColor: nv ? AstroTheme.redPrimary : AstroTheme.tierTerrible,
                                        horizontalPadding: 16,
                                        verticalPadding: 7
                                    )
                                )
                            }
                        }
                    }
                }
                .focusSection()
            }
        }
    }

    private func removeSite(_ site: ObservingLocation) {
        let wasSelected = locationStore.selectedLocation?.id == site.id
        locationStore.removeLocation(site)
        if let nextSite = locationStore.selectedLocation {
            if wasSelected {
                Task {
                    await viewModel.refresh(for: nextSite, force: false)
                }
            }
        } else {
            viewModel.clearSiteSpecificData()
        }
    }

    // MARK: - Forecast Refresh

    private func refreshSection(
        selected: ObservingLocation?,
        timeZone: TimeZone,
        nightVision nv: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("FORECAST DATA")
                .font(.system(size: 15, weight: .bold))
                .tracking(1.4)
                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))

            HStack(spacing: 22) {
                Button {
                    Task {
                        if let selected {
                            await viewModel.refresh(for: selected, force: true)
                        } else {
                            await viewModel.refreshGlobalSpaceWeather(force: true)
                        }
                    }
                } label: {
                    HStack(spacing: 16) {
                        if viewModel.isRefreshing {
                            ProgressView()
                                .tint(AstroTheme.accent(nightVision: nv))
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 26, weight: .bold))
                                .foregroundStyle(AstroTheme.accent(nightVision: nv))
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(viewModel.isRefreshing ? "Refreshing…" : "Refresh Now")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                            Text("Pull the latest weather and aurora forecasts")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 22)
                }
                .buttonStyle(TVFocusCardButtonStyle(nightVision: nv, cornerRadius: 18, focusScale: 1.02))

                VStack(alignment: .leading, spacing: 12) {
                    timestampRow(
                        label: "Weather Forecast",
                        date: viewModel.lastWeatherUpdatedAt,
                        timeZone: timeZone,
                        nightVision: nv
                    )
                    timestampRow(
                        label: "Aurora & Space Weather",
                        date: viewModel.lastSpaceWeatherUpdatedAt,
                        timeZone: timeZone,
                        nightVision: nv
                    )
                    if let error = viewModel.errorMessage {
                        Text(error)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(AstroTheme.warningColor(nightVision: nv))
                            .lineLimit(2)
                    }
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .instrumentCard(nightVision: nv, cornerRadius: 18)
            }
            .focusSection()
        }
    }

    private func timestampRow(
        label: String,
        date: Date?,
        timeZone: TimeZone,
        nightVision nv: Bool
    ) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
            Spacer()
            Text(date.map { AstroTimeFormat.shortDateTime($0, timeZone: timeZone) } ?? "Not loaded yet")
                .font(.system(size: 18, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
        }
    }

    // MARK: - Display & Units

    private func displayAndUnitsSection(nightVision nv: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("DISPLAY & UNITS")
                .font(.system(size: 15, weight: .bold))
                .tracking(1.4)
                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))

            HStack(spacing: 22) {
                Button {
                    locationStore.toggleNightVision()
                } label: {
                    HStack(spacing: 18) {
                        Image(systemName: nv ? "eye.fill" : "moon.stars.fill")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(nv ? AstroTheme.redPrimary : AstroTheme.instrumentCyan)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Red Night Mode")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                            Text(nv ? "Pure black display for dark rooms" : "Standard dark slate display")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                        }

                        Spacer()

                        Text(nv ? "ON" : "OFF")
                            .font(.system(size: 18, weight: .heavy))
                            .foregroundStyle(nv ? AstroTheme.redPrimary : AstroTheme.tertiaryText(nightVision: nv))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(
                                nv ? Color.black : AstroTheme.graphiteElevated,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().stroke(
                                    nv ? AstroTheme.redPrimary.opacity(0.8) : AstroTheme.hairline(nightVision: false),
                                    lineWidth: 1
                                )
                            )
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(
                    TVFocusCardButtonStyle(
                        nightVision: nv,
                        accentColor: nv ? AstroTheme.redPrimary : AstroTheme.instrumentCyan,
                        cornerRadius: 18,
                        isSelected: nv,
                        focusScale: 1.02
                    )
                )

                HStack(spacing: 18) {
                    ForEach(UnitSystem.allCases) { unit in
                        let isSelected = locationStore.unitSystem == unit
                        Button {
                            locationStore.setUnitSystem(unit)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(unit == .metric ? "Metric" : "Imperial")
                                        .font(.system(size: 22, weight: .bold))
                                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                    Text(unit == .metric ? "°C · km/h · m" : "°F · mph · ft")
                                        .font(.system(size: 16, weight: .medium))
                                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                                }

                                Spacer()

                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 22))
                                        .foregroundStyle(AstroTheme.accent(nightVision: nv))
                                }
                            }
                            .padding(24)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(
                            TVFocusCardButtonStyle(
                                nightVision: nv,
                                cornerRadius: 18,
                                isSelected: isSelected,
                                focusScale: 1.02
                            )
                        )
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .focusSection()
        }
    }
}
