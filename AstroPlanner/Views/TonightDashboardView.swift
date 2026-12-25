import SwiftUI

/// Tab 1 — Apple Weather / Astrospheric-inspired Go / No-Go Dashboard.
/// Includes Hero score + Bortle rating + vector Moon Phase graphic, Hourly | 7-Day | 14-Day segmented picker,
/// Swift Charts 0–100 Astrophotography Rating Bar Graph, Clear Sky Strip / Multi-Day Outlook,
/// full-width Aurora Forecast card, and unobtrusive active/upcoming Meteor Shower banner.
struct TonightDashboardView: View {
    @Bindable var viewModel: DashboardViewModel
    let onOpenTargetsTab: () -> Void

    @State private var showLocationPicker = false
    @State private var showMeteorCalendar = false
    @State private var showAuroraSheet = false
    @State private var selectedTarget: TargetNightReport?
    @State private var forecastMode: ForecastMode = .hourly
    @State private var topTargetRecommendations: [String: IntegrationRecommendation] = [:]

    private enum ForecastMode: String, CaseIterable, Identifiable {
        case hourly = "Hourly"
        case sevenDay = "7-Day"
        case fourteenDay = "14-Day"

        var id: String { rawValue }
    }

    var body: some View {
        let nv = viewModel.nightVisionEnabled

        NavigationStack {
            ZStack {
                AstroCanvasBackground(nightVision: nv, showHeroVignette: true)

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let snapshot = viewModel.snapshot {
                            // Anchored 3-state G1–G5 storm banner — hidden completely when quiet
                            if let banner = snapshot.stormBanner {
                                activeStormBanner(banner, nightVision: nv)
                            }

                            siteMetaRow(snapshot, nightVision: nv)

                            if viewModel.activeLocation.isBroadRegion {
                                broadRegionCaption(for: viewModel.activeLocation, nightVision: nv)
                            }

                            if viewModel.needsLocationSetup {
                                Button {
                                    showLocationPicker = true
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "location.slash")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(AstroTheme.accent(nightVision: nv))
                                        Text("Location access unavailable — tap to set your observing site.")
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                            .multilineTextAlignment(.leading)
                                        Spacer()
                                        Text("Set Location")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(AstroTheme.accent(nightVision: nv))
                                    }
                                    .padding(.vertical, 9)
                                    .padding(.horizontal, 12)
                                    .instrumentCard(nightVision: nv, cornerRadius: 10)
                                }
                                .buttonStyle(.plain)
                            } else if let notice = viewModel.locationNotice ?? viewModel.weatherNotice {
                                inlineStatus(notice, nightVision: nv)
                            }

                            // Meteor Showers box — hidden completely when no shower falls inside
                            // [activeStartDate - 7 days, morningDawnAfter(activeEndDate)).
                            if !viewModel.featuredShowers.isEmpty {
                                MeteorShowerBannerView(
                                    showers: viewModel.featuredShowers,
                                    occurrences: viewModel.showerOccurrences,
                                    referenceDate: snapshot.generatedAt,
                                    timeZone: snapshot.displayTimeZone,
                                    alertsEnabled: viewModel.alertPreferences.meteorShowerAlerts,
                                    nightVision: nv,
                                    onToggleAlerts: {
                                        let next = !viewModel.alertPreferences.meteorShowerAlerts
                                        Task {
                                            await viewModel.updateAlertPreference { $0.meteorShowerAlerts = next }
                                        }
                                    },
                                    onOpenCalendar: {
                                        showMeteorCalendar = true
                                    }
                                )
                            }

                            heroVerdictSection(snapshot, nightVision: nv)

                            // Native SwiftUI segmented picker directly below the Best Window bar
                            Picker("Forecast Range", selection: $forecastMode) {
                                ForEach(ForecastMode.allCases) { mode in
                                    Text(mode.rawValue).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            .id("forecast-seg-\(nv)")
                            .overlay(
                                nv
                                    ? RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(AstroTheme.redBorder, lineWidth: 0.75)
                                    : nil
                            )

                            // Unified column-synced forecast card (merged bar chart + expandable telemetry)
                            // across Hourly, 7-Day, and 14-Day timeframes.
                            switch forecastMode {
                            case .hourly:
                                AstroTimelineStripView(
                                    columns: snapshot.hourlyColumns,
                                    sevenTimerAvailable: snapshot.weather.sevenTimerAvailable,
                                    unitSystem: viewModel.unitSystem,
                                    nightVision: nv
                                )
                            case .sevenDay:
                                MultiDayForecastView(
                                    nights: snapshot.weather.daily,
                                    daysToShow: 7,
                                    unitSystem: viewModel.unitSystem,
                                    nightVision: nv,
                                    timeZone: snapshot.displayTimeZone
                                )
                            case .fourteenDay:
                                MultiDayForecastView(
                                    nights: snapshot.weather.daily,
                                    daysToShow: 14,
                                    unitSystem: viewModel.unitSystem,
                                    nightVision: nv,
                                    timeZone: snapshot.displayTimeZone
                                )
                            }

                            // Full-width Location-Aware Aurora Forecast card beneath forecast
                            AuroraDarkSkyCardView(
                                location: snapshot.location,
                                spaceWeather: snapshot.weather.spaceWeather,
                                visibility: snapshot.localAurora,
                                timeZone: snapshot.displayTimeZone,
                                referenceDate: max(
                                    snapshot.generatedAt,
                                    snapshot.weather.spaceWeather?.fetchedAt ?? snapshot.generatedAt
                                ),
                                nightVision: nv
                            )

                            // Darkness & Moon Curve Card
                            DarknessMoonCurveView(
                                twilight: snapshot.twilight,
                                moon: snapshot.moon,
                                sunSamples: snapshot.sunSamples,
                                moonSamples: snapshot.moonSamples,
                                moonlessDarkHours: snapshot.summary.moonlessDarkHours,
                                referenceDate: snapshot.generatedAt,
                                nightVision: nv,
                                timeZone: snapshot.displayTimeZone
                            )
                            .padding(14)
                            .instrumentCard(nightVision: nv)

                            // Compact environmental strip
                            environmentalCard(snapshot, nightVision: nv)

                            // Top Targets Preview
                            topTargetsCard(snapshot, nightVision: nv)

                            footerBar(snapshot, nightVision: nv)
                        } else {
                            initialLoadingCard(nightVision: nv)
                        }
                    }
                    .animation(nil, value: viewModel.snapshot?.location.id)
                    .animation(nil, value: viewModel.snapshot?.generatedAt)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 30)
                }
                .scrollIndicators(.hidden)
                .refreshable {
                    await viewModel.refreshForecast()
                }
                .onChange(of: viewModel.snapshot != nil, initial: true) { _, hasSnapshot in
                    if hasSnapshot {
                        viewModel.markFirstDashboardRenderCompleted()
                    }
                }
                .onChange(of: topTargetsRecommendationKey, initial: true) { _, _ in
                    refreshTopTargetRecommendations()
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Section("Current GPS") {
                            Button {
                                Task { await viewModel.useCurrentLocation() }
                            } label: {
                                HStack {
                                    if let gps = viewModel.currentGPSLocation {
                                        Label("\(gps.name) · B\(gps.bortleClass)", systemImage: "location.fill")
                                    } else {
                                        Label("Use GPS Location", systemImage: "location.fill")
                                    }
                                    if viewModel.activeLocation.isCurrentLocation {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }

                        if !viewModel.savedLocations.isEmpty {
                            Section("Saved Sites") {
                                ForEach(viewModel.savedLocations) { site in
                                    Button {
                                        viewModel.selectLocation(site)
                                    } label: {
                                        HStack {
                                            Text("\(site.name) · B\(site.bortleClass)")
                                            if site.representsSameSite(as: viewModel.activeLocation) {
                                                Image(systemName: "checkmark")
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        Divider()

                        Button {
                            showLocationPicker = true
                        } label: {
                            Label("Search & Manage Sites…", systemImage: "magnifyingglass")
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: viewModel.activeLocation.isCurrentLocation ? "location.fill" : "mappin.circle.fill")
                                .font(.caption)
                            Text(shortLocationName(viewModel.activeLocation.name))
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                    }
                    .accessibilityLabel("Change observing location")
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        viewModel.toggleNightVision()
                    } label: {
                        Image(systemName: nv ? "eye.fill" : "eye")
                            .foregroundStyle(nv ? AstroTheme.redPrimary : AstroTheme.primaryText(nightVision: false))
                    }
                    .accessibilityLabel(nv ? "Disable Red Night Mode" : "Enable Red Night Mode")

                    Button {
                        Task { await viewModel.refreshForecast() }
                    } label: {
                        if viewModel.isLoading {
                            ProgressView()
                                .controlSize(.small)
                                .tint(AstroTheme.accent(nightVision: nv))
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                        }
                    }
                    .accessibilityLabel("Refresh forecast")
                }
            }
            .toolbarBackground(AstroTheme.canvas(nightVision: nv), for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
            .sheet(isPresented: $showLocationPicker) {
                LocationPickerView(viewModel: viewModel)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showMeteorCalendar) {
                MeteorShowerCalendarSheet(viewModel: viewModel)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showAuroraSheet) {
                PolarOvalSheet(viewModel: viewModel)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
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

    private func shortLocationName(_ full: String) -> String {
        if let comma = full.firstIndex(of: ",") {
            return String(full[..<comma])
        }
        return full
    }

    private func activeStormColor(for storm: ActiveGeomagneticStorm, nightVision nv: Bool) -> Color {
        if nv {
            return AstroTheme.redPrimary
        }
        switch storm.scale {
        case 1: return AstroTheme.amberMarginal
        case 2: return AstroTheme.tierPoor
        case 3: return AstroTheme.tierTerrible
        case 4: return Color(red: 0.94, green: 0.22, blue: 0.34)
        default: return Color(red: 0.92, green: 0.24, blue: 0.62)
        }
    }

    @ViewBuilder
    private func activeStormBanner(
        _ banner: TonightStormBanner,
        nightVision nv: Bool
    ) -> some View {
        let severityColor = activeStormColor(for: banner.storm, nightVision: nv)
        let isProminent: Bool = {
            switch banner.state {
            case .warningOrAlert, .liveEstimate: return true
            case .stormWindow, .watch: return false
            }
        }()
        let isWatch: Bool = {
            if case .watch = banner.state { return true }
            return false
        }()

        Button {
            showAuroraSheet = true
        } label: {
            if isWatch {
                // State 3: Subtle Watch pill
                HStack(spacing: 8) {
                    Text(banner.badgeCode)
                        .font(.system(size: 10.5, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(nv ? AstroTheme.redPrimary : severityColor)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2.5)
                        .background(
                            nv ? Color.black : severityColor.opacity(0.12),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .stroke(
                                    (nv ? AstroTheme.redPrimary : severityColor).opacity(nv ? 0.55 : 0.35),
                                    lineWidth: 0.6
                                )
                        )

                    Text(banner.headline)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(nv ? AstroTheme.redPrimary : AstroTheme.primaryText(nightVision: false))
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Text(banner.subtitle)
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(nv ? AstroTheme.redSecondary : AstroTheme.secondaryText(nightVision: false))
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(nv ? AstroTheme.redTertiary : AstroTheme.tertiaryText(nightVision: false))
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(
                    Capsule()
                        .fill(nv ? Color.black : AstroTheme.graphiteGlass)
                )
                .overlay(
                    Capsule()
                        .stroke(
                            (nv ? AstroTheme.redBorder : severityColor.opacity(0.3)),
                            lineWidth: 0.75
                        )
                )
            } else {
                // State 1 (Warning/Alert or Live Est.: prominent) & State 2 (3-Hour Storm Window: steady)
                HStack(spacing: 10) {
                    Text(banner.badgeCode)
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(isProminent && !nv ? Color.black : severityColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            nv
                                ? Color.black
                                : (isProminent ? severityColor : severityColor.opacity(0.14)),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .stroke(severityColor.opacity(nv ? 0.75 : (isProminent ? 0.0 : 0.45)), lineWidth: 0.75)
                        )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(banner.headline)
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(nv ? AstroTheme.redPrimary : AstroTheme.primaryText(nightVision: false))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        Text(banner.subtitle)
                            .font(.caption2.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(nv ? AstroTheme.redSecondary : AstroTheme.secondaryText(nightVision: false))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(nv ? AstroTheme.redTertiary : AstroTheme.tertiaryText(nightVision: false))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(nv ? Color.black : AstroTheme.graphiteGlass)
                        if isProminent && !nv {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(severityColor.opacity(0.08))
                        }
                    }
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(
                            severityColor.opacity(nv ? (isProminent ? 0.8 : 0.6) : (isProminent ? 0.55 : 0.38)),
                            lineWidth: isProminent ? 1.0 : 0.75
                        )
                )
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(banner.headline). \(banner.subtitle). Open aurora forecast.")
    }

    private func siteMetaRow(_ snapshot: TonightSnapshot, nightVision nv: Bool) -> some View {
        let activeLoc = viewModel.activeLocation
        let isSwitchingLocation = snapshot.location.id != activeLoc.id

        return HStack(spacing: 8) {
            Text(activeLoc.coordinateSummary)
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                .lineLimit(1)

            Spacer(minLength: 4)

            if isSwitchingLocation {
                Text("Switching to \(shortLocationName(activeLoc.name))…")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(AstroTheme.accent(nightVision: nv))
                    .lineLimit(1)
            } else if viewModel.isLoading {
                Text("Updating…")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                    .lineLimit(1)
            } else {
                Text(viewModel.activeRig.name)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                    .lineLimit(1)
            }

            if !activeLoc.isCurrentLocation {
                let isSaved = viewModel.isLocationSaved(activeLoc)
                Button {
                    viewModel.toggleSavedLocation(activeLoc)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: isSaved ? "star.fill" : "star")
                            .font(.system(size: 10, weight: .semibold))
                        Text(isSaved ? "Saved" : "Save")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(
                        isSaved
                            ? (nv ? AstroTheme.redPrimary : AstroTheme.amberMarginal)
                            : AstroTheme.secondaryText(nightVision: nv)
                    )
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        nv ? Color.black : AstroTheme.subtleSurface(nightVision: false),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule()
                            .stroke(
                                isSaved
                                    ? (nv ? AstroTheme.redBorder : AstroTheme.amberMarginal.opacity(0.45))
                                    : AstroTheme.hairline(nightVision: nv),
                                lineWidth: nv ? 0.75 : 0.5
                            )
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isSaved ? "Remove site from Saved Sites" : "Save site to Saved Sites")
            }
        }
        .padding(.horizontal, 2)
    }

    private func broadRegionCaption(for location: ObservingLocation, nightVision nv: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "map")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(AstroTheme.accent(nightVision: nv))
            Text("Region centroid for \(shortLocationName(location.name)) — pick a specific town or park for local twilight & timezone.")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 10)
        .instrumentCard(nightVision: nv, cornerRadius: 10)
    }

    private func initialLoadingCard(nightVision nv: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(viewModel.activeLocation.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                Spacer()
                ProgressView()
                    .controlSize(.small)
                    .tint(AstroTheme.accent(nightVision: nv))
            }

            Text(viewModel.activeLocation.coordinateSummary)
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))

            Text("Preparing tonight’s darkness window & forecast…")
                .font(.caption)
                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .instrumentCard(nightVision: nv, cornerRadius: 16)
    }

    private func inlineStatus(_ text: String, nightVision nv: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.caption2)
                .foregroundStyle(AstroTheme.warningColor(nightVision: nv))
            Text(text)
                .font(.caption2)
                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
            Spacer()
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .instrumentCard(nightVision: nv, cornerRadius: 10)
    }

    // MARK: - Hero Verdict, Vector Moon Phase & Best Window

    private func heroVerdictSection(_ snapshot: TonightSnapshot, nightVision nv: Bool) -> some View {
        let summary = snapshot.summary
        let tierColor = AstroTheme.scoreColor(for: summary.score, nightVision: nv)

        return VStack(alignment: .leading, spacing: 14) {
            // Active astro-night header + site Bortle & SQM pill
            HStack(spacing: 6) {
                if snapshot.isAstroNightInProgress {
                    Circle()
                        .fill(nv ? AstroTheme.redPrimary : AstroTheme.accent(nightVision: false))
                        .frame(width: 6, height: 6)
                } else {
                    Image(systemName: "moon.stars")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                }
                Text(snapshot.astroNightLabel)
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(
                        snapshot.isAstroNightInProgress
                            ? AstroTheme.primaryText(nightVision: nv)
                            : AstroTheme.secondaryText(nightVision: nv)
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                bortleRatingPill(for: snapshot.location, nightVision: nv)
            }

            HStack(alignment: .center, spacing: 14) {
                Text("\(summary.score)")
                    .font(.system(size: 62, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(nv ? AstroTheme.redPrimary : tierColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        AstroRatingBadge(score: summary.score, nightVision: nv)

                        if summary.usesNauticalFallback {
                            Text("NAUTICAL −12°")
                                .font(.system(size: 8.5, weight: .bold))
                                .tracking(0.5)
                                .foregroundStyle(AstroTheme.warningColor(nightVision: nv))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(
                                    nv ? Color.black : AstroTheme.subtleSurface(nightVision: false),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().stroke(
                                        AstroTheme.hairline(nightVision: nv),
                                        lineWidth: 0.5
                                    )
                                )
                        }
                    }

                    Text(summary.rationale)
                        .font(.caption)
                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                // Crisp vector Moon Phase graphic right next to the hero score
                MoonPhaseGraphicView(
                    illumination: snapshot.moon.illumination,
                    isWaxing: snapshot.moon.isWaxing,
                    phaseName: snapshot.moon.phaseName,
                    nightVision: nv,
                    diameter: 54,
                    showPercentLabel: true
                )
            }

            // 5-factor compact horizontal readout
            HStack(spacing: 0) {
                ForEach(summary.factorScores) { factor in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(factor.title)
                            .font(.system(size: 9, weight: .semibold))
                            .tracking(0.5)
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                        Text(factor.id == "wind"
                             ? "\(viewModel.unitSystem.formatWind(summary.averageWindKph)) \(viewModel.unitSystem.windUnit)"
                             : factor.displayValue)
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            // Best Imaging Window + Peak Dark Hour bar directly above Hourly | 7-Day | 14-Day switcher
            VStack(spacing: 6) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "clock")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AstroTheme.accent(nightVision: nv))
                    Text("BEST WINDOW")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.8)
                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                    Spacer()
                    if let bestWindowText = snapshot.formattedBestWindow {
                        Text(bestWindowText)
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                    } else {
                        Text("NONE")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                    }
                }

                if let peakTimeLabel = snapshot.formattedPeakTime, let peakScore = summary.peakScore {
                    InstrumentDivider(nightVision: nv)
                    HStack(spacing: 8) {
                        Text("PEAK DARK HOUR")
                            .font(.system(size: 9, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                        Spacer()
                        Text(peakTimeLabel)
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                        AstroRatingBadge(score: peakScore, nightVision: nv, showScore: true, compact: true)
                    }
                }
            }
            .padding(.vertical, 9)
            .padding(.horizontal, 12)
            .background(
                nv ? Color.black : AstroTheme.subtleSurface(nightVision: false),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.5)
            )
        }
        .padding(16)
        .instrumentCard(nightVision: nv, cornerRadius: 16)
    }

    private func bortleRatingPill(for location: ObservingLocation, nightVision nv: Bool) -> some View {
        HStack(spacing: 4) {
            Text("Bortle \(location.bortleClass)")
                .font(.system(size: 10, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
            Text(String(format: "· SQM %.1f", location.estimatedSQM))
                .font(.system(size: 9.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            nv ? Color.black : AstroTheme.subtleSurface(nightVision: false),
            in: Capsule()
        )
        .overlay(
            Capsule()
                .stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.5)
        )
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel("Bortle Class \(location.bortleClass), sky quality \(String(format: "%.1f", location.estimatedSQM))")
    }

    // MARK: - Compact Environmental Card

    private func environmentalCard(_ snapshot: TonightSnapshot, nightVision nv: Bool) -> some View {
        let elevation = snapshot.location.elevationMeters ?? snapshot.weather.elevationMeters

        return HStack(spacing: 0) {
            envCell(
                label: "ELEVATION",
                value: elevation.map { viewModel.unitSystem.formatElevation($0) } ?? "—",
                sub: "MSL",
                nightVision: nv
            )
            verticalDivider(nv)
            envCell(
                label: "HUMIDITY",
                value: String(format: "%.0f%%", snapshot.summary.averageHumidity),
                sub: "Avg dark",
                nightVision: nv
            )
            verticalDivider(nv)
            envCell(
                label: "VISIBILITY",
                value: viewModel.unitSystem.formatDistanceKm(snapshot.summary.averageVisibilityKm),
                sub: "Surface",
                nightVision: nv
            )
            verticalDivider(nv)
            envCell(
                label: "DEW Δ MIN",
                value: viewModel.unitSystem.formatTempDelta(snapshot.summary.minDewSpreadC),
                sub: snapshot.summary.minDewSpreadC <= 2.0 ? "Risk" : "Safe",
                nightVision: nv
            )
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 8)
        .instrumentCard(nightVision: nv)
    }

    private func envCell(label: String, value: String, sub: String, nightVision nv: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 8.5, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                .lineLimit(1)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(sub)
                .font(.system(size: 9))
                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
    }

    private func verticalDivider(_ nv: Bool) -> some View {
        Rectangle()
            .fill(AstroTheme.gridline(nightVision: nv))
            .frame(width: 0.5, height: 36)
    }

    // MARK: - Top Targets Preview

    private var topTargetsRecommendationKey: String {
        let snap = viewModel.snapshot
        let gen = snap?.generatedAt.timeIntervalSince1970 ?? 0
        let ready = snap?.isTargetsCatalogReady ?? false
        let ids = snap?.topVisibleTargets.map(\.id).joined(separator: ",") ?? ""
        let bortle = viewModel.activeLocation.bortleClass
        let rig = viewModel.activeRig
        return "\(gen)|\(ready)|\(ids)|\(bortle)|\(rig.id)|\(rig.focalLengthMm)|\(rig.apertureMm)|\(rig.activeOpticsMode.rawValue)"
    }

    private func refreshTopTargetRecommendations() {
        guard let top = viewModel.snapshot?.topVisibleTargets, !top.isEmpty else {
            topTargetRecommendations = [:]
            return
        }
        let bortle = viewModel.activeLocation.bortleClass
        let rig = viewModel.activeRig
        var map: [String: IntegrationRecommendation] = [:]
        map.reserveCapacity(top.count)
        for report in top {
            map[report.id] = IntegrationRecommender.recommend(
                for: report.target,
                bortleClass: bortle,
                rig: rig,
                filterChoice: report.filterRecommendation.choice
            )
        }
        topTargetRecommendations = map
    }

    private func topTargetsCard(_ snapshot: TonightSnapshot, nightVision nv: Bool) -> some View {
        let top = snapshot.topVisibleTargets

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("TOP TARGETS")
                    .font(.caption2.weight(.semibold))
                    .tracking(1.0)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                Spacer()
                Button("All Targets") {
                    onOpenTargetsTab()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(AstroTheme.accent(nightVision: nv))
            }
            .padding(.bottom, 2)

            if !snapshot.isTargetsCatalogReady && top.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(AstroTheme.accent(nightVision: nv))
                    Text("Indexing offline OpenNGC catalog…")
                        .font(.caption)
                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                    Spacer()
                }
                .padding(.vertical, 12)
            } else {
                let sessionStore = SessionLogStore.shared
                ForEach(Array(top.enumerated()), id: \.element.id) { index, report in
                    let canonicalID = report.target.canonicalTargetID
                    let progress = sessionStore.progressSummary(forCanonicalID: canonicalID)
                    let customGoal = sessionStore.customGoalMinutes(forCanonicalID: canonicalID)
                    let recommendation = topTargetRecommendations[report.id]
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

                    if index < top.count - 1 {
                        InstrumentDivider(nightVision: nv)
                    }
                }
            }
        }
        .padding(14)
        .instrumentCard(nightVision: nv)
    }

    private func footerBar(_ snapshot: TonightSnapshot, nightVision nv: Bool) -> some View {
        HStack {
            Text(snapshot.isUsingCachedWeather ? "CACHED" : "LIVE")
                .font(.system(size: 9, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
            if let updatedLabel = viewModel.formattedLastUpdated {
                Text("· Updated \(updatedLabel)")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
            }
            Spacer()
            Text("UTC Ephemeris")
                .font(.caption2)
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
        }
        .padding(.horizontal, 4)
    }
}

#Preview {
    TonightDashboardView(viewModel: .preview(profile: .clearNight), onOpenTargetsTab: {})
        .preferredColorScheme(.dark)
}
