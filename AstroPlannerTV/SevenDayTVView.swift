import Charts
import SwiftUI

/// Tab 3 — Redesigned 16:9 7-Day Imaging Outlook.
/// Displays all 7 compact night cards cleanly across the full 16:9 width without clipping
/// or empty voids, paired with a synchronized dual-encoded hourly score + cloud-cover Swift Chart.
struct SevenDayTVView: View {
    let locationStore: TVLocationStore
    let viewModel: MissionControlViewModel
    let onOpenSitesTab: () -> Void

    @State private var selectedNightID: Date?
    @FocusState private var focusedNightID: Date?

    private struct HourlyChartSlot: Identifiable {
        let index: Int
        let key: String
        let sample: TVNightHourlySample
        var id: String { key }
    }

    private var activeNight: DailyNightForecast? {
        if let focused = focusedNightID,
           let match = viewModel.dailyNights.first(where: { $0.id == focused }) {
            return match
        }
        if let selected = selectedNightID,
           let match = viewModel.dailyNights.first(where: { $0.id == selected }) {
            return match
        }
        return viewModel.dailyNights.first
    }

    var body: some View {
        let nv = locationStore.nightVisionEnabled

        TVScreenContainer(nightVision: nv, showHeroVignette: true) {
            if let location = locationStore.selectedLocation {
                let tz = viewModel.siteTimeZone(for: location)

                header(location: location, nightVision: nv)

                if viewModel.dailyNights.isEmpty {
                    emptyForecastCard(nightVision: nv)
                } else {
                    sevenNightGrid(timeZone: tz, nightVision: nv)

                    if let night = activeNight {
                        focusedNightDetail(
                            night: night,
                            location: location,
                            timeZone: tz,
                            nightVision: nv
                        )
                    }
                }
            } else {
                Text("7-DAY OUTLOOK")
                    .font(.system(size: 16, weight: .bold))
                    .tracking(2.0)
                    .foregroundStyle(AstroTheme.accent(nightVision: nv))

                TVEmptySitePromptView(
                    title: "Choose a Site for 7-Day Forecasts",
                    message: "Search and save an observing location to compare the next seven nights of cloud cover, seeing, wind, and moon illumination.",
                    nightVision: nv,
                    onOpenSites: onOpenSitesTab
                )
            }
        }
        .onAppear {
            if selectedNightID == nil {
                selectedNightID = viewModel.dailyNights.first?.id
            }
        }
        .onChange(of: viewModel.dailyNights.first?.id) { _, firstID in
            if let firstID,
               selectedNightID == nil || !viewModel.dailyNights.contains(where: { $0.id == selectedNightID }) {
                selectedNightID = firstID
            }
        }
        .onChange(of: focusedNightID) { _, newValue in
            if let newValue {
                selectedNightID = newValue
            }
        }
    }

    // MARK: - Header

    private func header(location: ObservingLocation, nightVision nv: Bool) -> some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 3) {
                Text("7-DAY OUTLOOK")
                    .font(.system(size: 15, weight: .bold))
                    .tracking(2.0)
                    .foregroundStyle(AstroTheme.accent(nightVision: nv))

                HStack(spacing: 14) {
                    Text(location.name)
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                        .lineLimit(1)

                    TVBortleBadge(bortleClass: location.bortleClass, nightVision: nv, compact: true)
                }
            }

            Spacer(minLength: 16)

            // Clean 5-tier rating legend (no developer jargon)
            HStack(spacing: 16) {
                ForEach(SkyConditionTier.allCases) { tier in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(AstroTheme.tierColor(tier, nightVision: nv))
                            .frame(width: 9, height: 9)
                        Text(tier.rawValue)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                    }
                }
            }
        }
    }

    private func emptyForecastCard(nightVision nv: Bool) -> some View {
        VStack(spacing: 18) {
            if viewModel.isRefreshing {
                ProgressView()
                    .tint(AstroTheme.accent(nightVision: nv))
            } else {
                Image(systemName: "cloud.moon.fill")
                    .font(.system(size: 50))
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
            }

            Text(viewModel.isRefreshing ? "Loading 7-day night forecast…" : "Forecast unavailable right now.")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))

            if !viewModel.isRefreshing {
                Button(action: onOpenSitesTab) {
                    Text("Open Sites to Refresh")
                        .font(.system(size: 18, weight: .bold))
                }
                .buttonStyle(TVPillButtonStyle(nightVision: nv, isSelected: true))
            }
        }
        .frame(maxWidth: .infinity, minHeight: 320)
        .instrumentCard(nightVision: nv, cornerRadius: 22)
    }

    // MARK: - Full-Width 7-Card Row (Zero Clipping, Zero Empty Voids)

    private func sevenNightGrid(timeZone: TimeZone, nightVision nv: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ForEach(Array(viewModel.dailyNights.prefix(7).enumerated()), id: \.element.id) { idx, night in
                let isSelected = activeNight?.id == night.id
                nightCard(
                    night: night,
                    isTonight: idx == 0,
                    isSelected: isSelected,
                    timeZone: timeZone,
                    nightVision: nv
                )
            }
        }
        .padding(.vertical, 10)
        .focusSection()
    }

    private func nightCard(
        night: DailyNightForecast,
        isTonight: Bool,
        isSelected: Bool,
        timeZone: TimeZone,
        nightVision nv: Bool
    ) -> some View {
        let tier = night.ratingTier
        let tierColor = AstroTheme.tierColor(tier, nightVision: nv)
        let unit = locationStore.unitSystem
        let moonPct = isTonight
            ? (viewModel.tonightMoonIlluminationPercent ?? night.moonIlluminationPercent)
            : night.moonIlluminationPercent

        return Button {
            selectedNightID = night.id
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                // Header: Day + Score
                HStack(alignment: .top, spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isTonight ? "Tonight" : AstroTimeFormat.weekday(night.nightDate, timeZone: timeZone))
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        Text(AstroTimeFormat.shortDate(night.nightDate, timeZone: timeZone))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Text("\(night.score)")
                        .font(.system(size: 34, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(tierColor)
                        .lineLimit(1)
                }

                // Rating Badge Pill
                HStack {
                    TVRatingBadge(score: night.score, nightVision: nv, compact: true)
                    Spacer(minLength: 0)
                }

                InstrumentDivider(nightVision: nv)

                // Compact 4-Metric Stack (Zero Vertical Void)
                VStack(alignment: .leading, spacing: 7) {
                    cardRow(
                        icon: "cloud.fill",
                        text: "\(night.cloudCoverPercent.safeRoundedInt())% cloud",
                        color: AstroTheme.cloudIndicatorColor(night.cloudCoverPercent, nightVision: nv),
                        nightVision: nv
                    )
                    cardRow(
                        icon: "wind",
                        text: "\(unit.formatWind(night.avgWindKph)) \(unit.windUnit)",
                        color: AstroTheme.windIndicatorColor(night.avgWindKph, nightVision: nv),
                        nightVision: nv
                    )
                    cardRow(
                        icon: "drop.fill",
                        text: night.hasDewRisk
                            ? "Dew \(unit.formatTempDelta(night.minDewSpreadC))"
                            : "Dew Δ \(unit.formatTempDelta(night.minDewSpreadC))",
                        color: AstroTheme.dewIndicatorColor(night.minDewSpreadC, nightVision: nv),
                        nightVision: nv
                    )
                    cardRow(
                        icon: night.moonSystemImage,
                        text: "\(moonPct)% moon",
                        color: AstroTheme.moonColor(nightVision: nv),
                        nightVision: nv
                    )
                }

                // Darkness Window Footer
                if let window = night.darknessWindow {
                    Text(AstroTimeFormat.timeRange(window, timeZone: timeZone))
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.top, 2)
                } else {
                    Text("No full darkness")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                        .lineLimit(1)
                        .padding(.top, 2)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .buttonStyle(
            TVFocusCardButtonStyle(
                nightVision: nv,
                accentColor: tierColor,
                cornerRadius: 18,
                isSelected: isSelected,
                focusScale: 1.035
            )
        )
        .focused($focusedNightID, equals: night.id)
    }

    private func cardRow(
        icon: String,
        text: String,
        color: Color,
        nightVision nv: Bool
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 18)
            Text(text)
                .font(.system(size: 15, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
    }

    // MARK: - Synchronized Focused Night Detail & Dual-Encoded Hourly Chart

    private func focusedNightDetail(
        night: DailyNightForecast,
        location: ObservingLocation,
        timeZone: TimeZone,
        nightVision nv: Bool
    ) -> some View {
        let samples = viewModel.hourlyBreakdown(for: night, location: location)
        let slots: [HourlyChartSlot] = samples.enumerated().map { idx, sample in
            HourlyChartSlot(index: idx, key: "d_\(idx)", sample: sample)
        }
        let slotLookup = Dictionary(uniqueKeysWithValues: slots.map { ($0.key, $0) })
        let unit = locationStore.unitSystem
        let tierColor = AstroTheme.tierColor(night.ratingTier, nightVision: nv)
        let cloudColor = nv ? AstroTheme.redSecondary : AstroTheme.instrumentSlate
        let isTonightSelected = viewModel.dailyNights.first?.id == night.id
        let moonPct = isTonightSelected
            ? (viewModel.tonightMoonIlluminationPercent ?? night.moonIlluminationPercent)
            : night.moonIlluminationPercent

        return VStack(alignment: .leading, spacing: 20) {
            // Night Header & Key Metrics
            HStack(alignment: .center, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) {
                        Text(
                            (isTonightSelected ? "Tonight · " : "") +
                            AstroTimeFormat.nightSpan(eveningDay: night.nightDate, timeZone: timeZone)
                        )
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))

                        TVRatingBadge(score: night.score, nightVision: nv, showScore: true)

                        if night.usesNauticalFallback {
                            Text("Nautical Twilight")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(AstroTheme.warningColor(nightVision: nv))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 4)
                                .background(
                                    nv ? Color.black : AstroTheme.warningColor(nightVision: false).opacity(0.16),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().stroke(
                                        AstroTheme.warningColor(nightVision: nv).opacity(0.45),
                                        lineWidth: 0.9
                                    )
                                )
                        }
                    }

                    HStack(spacing: 18) {
                        if let window = night.darknessWindow {
                            Text("Darkness \(AstroTimeFormat.timeRange(window, timeZone: timeZone))")
                                .font(.system(size: 17, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                        }
                        legendSwatch(
                            color: tierColor,
                            label: "Hourly Score (0–100)",
                            isLine: false,
                            nightVision: nv
                        )
                        legendSwatch(
                            color: cloudColor,
                            label: "Cloud Cover (%)",
                            isLine: true,
                            nightVision: nv
                        )
                    }
                }

                Spacer(minLength: 16)

                HStack(spacing: 26) {
                    detailMetric(
                        label: "AVG CLOUD",
                        value: "\(night.cloudCoverPercent.safeRoundedInt())%",
                        color: AstroTheme.cloudIndicatorColor(night.cloudCoverPercent, nightVision: nv),
                        nightVision: nv
                    )
                    detailMetric(
                        label: "WIND",
                        value: "\(unit.formatWind(night.avgWindKph)) \(unit.windUnit)",
                        color: AstroTheme.windIndicatorColor(night.avgWindKph, nightVision: nv),
                        nightVision: nv
                    )
                    detailMetric(
                        label: "PRECIP",
                        value: "\(night.precipitationChance.safeRoundedInt())%",
                        color: AstroTheme.secondaryText(nightVision: nv),
                        nightVision: nv
                    )
                    detailMetric(
                        label: "SEEING",
                        value: night.peakSeeingLabel + (night.isSeeingEstimated ? " est." : ""),
                        color: AstroTheme.indexIndicatorColor(night.peakSeeingIndex, nightVision: nv),
                        nightVision: nv
                    )
                    detailMetric(
                        label: "MOON",
                        value: "\(moonPct)% \(night.moonPhaseName)",
                        color: AstroTheme.moonColor(nightVision: nv),
                        nightVision: nv
                    )
                }
            }

            // Dual-Encoded Hourly Chart (Score Bars + Cloud Cover Curve/Tint)
            if slots.isEmpty {
                VStack(spacing: 8) {
                    Text("Detailed hourly breakdown isn’t available for this night.")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                    Text("Nightly score and cloud, wind, and moon summaries above reflect the full darkness window.")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                }
                .frame(maxWidth: .infinity, minHeight: 220)
            } else {
                Chart {
                    // Cloud cover soft area backdrop (makes overcast nights unmistakably legible & intentional)
                    ForEach(slots) { slot in
                        AreaMark(
                            x: .value("Hour", slot.key),
                            yStart: .value("Base", 0),
                            yEnd: .value("Cloud", slot.sample.cloudCoverPercent)
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [
                                    cloudColor.opacity(nv ? 0.18 : 0.24),
                                    cloudColor.opacity(0.02)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }

                    // Score bars (categorical string X keys guarantee crisp bars on tvOS)
                    ForEach(slots) { slot in
                        let barColor = AstroTheme.scoreColor(for: slot.sample.score, nightVision: nv)
                        let isOvercastFloor = slot.sample.score <= 5
                        let visualHeight = max(Double(slot.sample.score), 6.0)

                        BarMark(
                            x: .value("Hour", slot.key),
                            y: .value("Score", visualHeight),
                            width: .ratio(0.56)
                        )
                        .foregroundStyle(
                            isOvercastFloor
                                ? barColor.opacity(nv ? 0.42 : 0.50)
                                : barColor.opacity(nv ? 0.90 : 0.94)
                        )
                        .cornerRadius(6)
                        .annotation(position: .top, spacing: 6) {
                            VStack(spacing: 2) {
                                Text("\(slot.sample.score)")
                                    .font(.system(size: 15, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(barColor)

                                Text("\(slot.sample.cloudCoverPercent.safeRoundedInt())%☁")
                                    .font(.system(size: 12, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                            }
                        }
                    }

                    // Crisp dashed cloud cover curve
                    ForEach(slots) { slot in
                        LineMark(
                            x: .value("Hour", slot.key),
                            y: .value("Cloud", slot.sample.cloudCoverPercent)
                        )
                        .interpolationMethod(.catmullRom)
                        .lineStyle(StrokeStyle(lineWidth: 2.2, dash: [6, 4]))
                        .foregroundStyle(cloudColor.opacity(nv ? 0.80 : 0.88))
                    }
                }
                .chartXScale(domain: slots.map(\.key))
                .chartYScale(domain: 0...120)
                .chartPlotStyle { plot in
                    plot.padding(.leading, 10).padding(.top, 10)
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { val in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.75))
                            .foregroundStyle(AstroTheme.gridline(nightVision: nv).opacity(0.65))
                        AxisValueLabel {
                            if let score = val.as(Int.self) {
                                Text("\(score)")
                                    .font(.system(size: 14, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: slots.map(\.key)) { val in
                        AxisValueLabel {
                            if let key = val.as(String.self), let slot = slotLookup[key] {
                                Text(AstroTimeFormat.hour(slot.sample.date, timeZone: timeZone))
                                    .font(.system(size: 15, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                            }
                        }
                    }
                }
                .frame(height: 255)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .instrumentCard(nightVision: nv, cornerRadius: 22)
    }

    private func legendSwatch(
        color: Color,
        label: String,
        isLine: Bool,
        nightVision nv: Bool
    ) -> some View {
        HStack(spacing: 7) {
            if isLine {
                RoundedRectangle(cornerRadius: 2)
                    .fill(color)
                    .frame(width: 16, height: 3)
            } else {
                RoundedRectangle(cornerRadius: 3)
                    .fill(color)
                    .frame(width: 12, height: 12)
            }
            Text(label)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
        }
    }

    private func detailMetric(
        label: String,
        value: String,
        color: Color,
        nightVision nv: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 12, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
            Text(value)
                .font(.system(size: 18, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
        }
    }
}

#Preview("7-Day Outlook") {
    let defaults = UserDefaults(suiteName: "Preview.SevenDayTVView") ?? .standard
    let store = TVLocationStore(userDefaults: defaults)
    let site = ObservingLocation(
        id: "preview-jasper",
        name: "Jasper Dark Sky Preserve",
        latitude: 52.8737,
        longitude: -118.0814,
        elevationMeters: 1062,
        bortleClass: 2,
        isCurrentLocation: false,
        timeZoneIdentifier: "America/Edmonton"
    )
    store.selectLocation(site)
    let vm = MissionControlViewModel()
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = site.localTimeZone
    let evening = cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 0)) ?? Date()
    let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 20)) ?? Date()
    let tw = AstronomyEngine.twilightSchedule(forNightStartingOn: evening, latitudeDegrees: site.latitude, longitudeDegrees: site.longitude, calendar: cal)
    let win = tw.effectiveImagingWindow ?? DateInterval(start: now, duration: 8 * 3600)
    var hourly: [HourlyWeatherPoint] = []
    var cursor = win.start
    while cursor <= win.end {
        hourly.append(HourlyWeatherPoint(
            date: cursor,
            cloudCoverTotal: 96,
            cloudCoverLow: 85,
            cloudCoverMid: 70,
            cloudCoverHigh: 40,
            temperatureC: 2,
            relativeHumidity: 92,
            dewPointC: 1,
            windSpeedKph: 14,
            windGustsKph: 22,
            visibilityMeters: 11_000,
            precipitationProbability: 45,
            seeingIndex: 2,
            transparencyIndex: 2
        ))
        cursor = cursor.addingTimeInterval(3600)
    }
    let scores = [6, 18, 44, 72, 86, 62, 34]
    let clouds: [Double] = [96, 84, 52, 22, 8, 28, 66]
    let daily = (0..<7).map { offset in
        DailyNightForecast(
            nightDate: cal.date(byAdding: .day, value: offset, to: evening) ?? evening,
            cloudCoverPercent: clouds[offset],
            avgWindKph: 10 + Double(offset),
            minTempC: -2,
            minDewSpreadC: offset == 0 ? 1.0 : 4.5,
            precipitationChance: offset == 0 ? 45 : 5,
            moonIllumination: 0.97,
            moonPhaseName: "Full Moon",
            moonSystemImage: "moonphase.full.moon",
            peakSeeingIndex: offset == 4 ? 5 : 3,
            isSeeingEstimated: offset >= 3,
            score: scores[offset],
            usesNauticalFallback: false,
            darknessStart: win.start,
            darknessEnd: win.end
        )
    }
    let forecast = WeatherForecast(
        fetchedAt: now,
        sourceName: "Preview",
        elevationMeters: 1062,
        hourly: hourly,
        daily: daily,
        spaceWeather: nil,
        sevenTimerAvailable: true,
        timeZoneIdentifier: site.timeZoneIdentifier
    )
    vm.applySnapshotForTesting(location: site, forecast: forecast, spaceWeather: nil, now: now)
    return SevenDayTVView(
        locationStore: store,
        viewModel: vm,
        onOpenSitesTab: {}
    )
}

