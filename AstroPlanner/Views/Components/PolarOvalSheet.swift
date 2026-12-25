import SwiftUI
import UIKit

/// NOAA SWPC Aurora Forecast sheet presented from both the Map tab's "Aurora" button
/// and the Tonight screen's conditional active G-class storm banner.
/// Displays:
/// 1. Live NOAA SWPC Polar Oval projection image + OVATION metadata (instant cached UIImage render)
/// 2. Live L1 Solar Wind telemetry (`rtsw_mag_1m.json` + `rtsw_wind_1m.json`)
/// 3. Horizontally scrollable 48-hour 3h Kp timeline (reusing fetched/backfilled forecast)
/// 4. Compact 3-Day local-timezone Kp outlook (reusing fetched/backfilled forecast)
struct PolarOvalSheet: View {
    let viewModel: DashboardViewModel

    @Environment(\.dismiss) private var dismiss
    @State private var isNorth: Bool
    @State private var refreshTask: Task<Void, Never>?
    @State private var cachedEvalDate: Date
    @State private var cachedHorizonRequiredKp: Double
    @State private var cachedTimelinePoints: [KpForecastPoint]
    @State private var cachedOutlookDays: [DailyKpOutlook]
    @State private var cachedActiveBulletins: [NoaaGeomagneticBulletin]

    init(viewModel: DashboardViewModel) {
        self.viewModel = viewModel
        self._isNorth = State(initialValue: viewModel.activeLocation.latitude >= 0)
        let now = Date()
        let activeSW = viewModel.activeSpaceWeather
        let loc = viewModel.activeLocation
        let tz = viewModel.snapshot?.displayTimeZone ?? loc.localTimeZone
        self._cachedEvalDate = State(initialValue: now)
        self._cachedHorizonRequiredKp = State(initialValue: GeomagneticLocationModel.horizonRequiredKp(
            latitude: loc.latitude,
            longitude: loc.longitude
        ))
        self._cachedTimelinePoints = State(initialValue: activeSW?.kpTimeline48h(relativeTo: now) ?? [])
        self._cachedOutlookDays = State(initialValue: activeSW?.threeDayOutlook(relativeTo: now, timeZone: tz) ?? [])
        self._cachedActiveBulletins = State(initialValue: activeSW?.inForceBulletins(at: now) ?? [])
    }

    private var activeLocation: ObservingLocation { viewModel.activeLocation }
    private var timeZone: TimeZone { viewModel.snapshot?.displayTimeZone ?? viewModel.activeLocation.localTimeZone }
    private var nightVision: Bool { viewModel.nightVisionEnabled }
    private var polarImage: UIImage? { viewModel.auroraPolarImage(northernHemisphere: isNorth) }
    private var metadata: AuroraOvalMetadata? { viewModel.auroraOvalMetadata }
    private var localSample: AuroraLocalSample? { viewModel.auroraLocalSample ?? viewModel.activeSpaceWeather?.ovationSample }
    private var solarWindL1: LiveSolarWindSnapshot? { viewModel.auroraSolarWindL1 }
    private var isManualRefreshing: Bool { viewModel.isManualRefreshingAurora }
    private var isLoadingImage: Bool { viewModel.isLoadingAuroraImage }
    private var imageLoadFailed: Bool { viewModel.auroraImageLoadFailed }
    private var isLoadingMetadata: Bool { viewModel.isLoadingAuroraMetadata }
    private var isLoadingSolarWind: Bool { viewModel.isLoadingAuroraSolarWind }
    private var didAttemptSolarWind: Bool { viewModel.didAttemptAuroraSolarWind }

    private var derivedMetricsKey: String {
        let sw = viewModel.activeSpaceWeather
        let swFetched = sw?.fetchedAt.timeIntervalSince1970 ?? 0
        let kp = sw?.kpIndex ?? -1
        let forecastCount = sw?.forecast.count ?? 0
        let bulletinCount = sw?.bulletins.count ?? 0
        let loc = activeLocation
        return "\(swFetched)|\(kp)|\(forecastCount)|\(bulletinCount)|\(loc.id)|\(String(format: "%.3f", loc.latitude))|\(String(format: "%.3f", loc.longitude))|\(timeZone.identifier)"
    }

    private func refreshDerivedAuroraMetrics(at now: Date = Date()) {
        let activeSW = viewModel.activeSpaceWeather
        let loc = activeLocation
        let tz = timeZone
        cachedEvalDate = now
        cachedHorizonRequiredKp = GeomagneticLocationModel.horizonRequiredKp(
            latitude: loc.latitude,
            longitude: loc.longitude
        )
        cachedTimelinePoints = activeSW?.kpTimeline48h(relativeTo: now) ?? []
        cachedOutlookDays = activeSW?.threeDayOutlook(relativeTo: now, timeZone: tz) ?? []
        cachedActiveBulletins = activeSW?.inForceBulletins(at: now) ?? []
    }

    var body: some View {
        let nv = nightVision
        let now = cachedEvalDate
        let activeSW = viewModel.activeSpaceWeather
        let horizonRequiredKp = cachedHorizonRequiredKp
        let timelinePoints = cachedTimelinePoints
        let outlookDays = cachedOutlookDays
        let activeBulletins = cachedActiveBulletins

        NavigationStack {
            ZStack {
                AstroCanvasBackground(nightVision: nv)

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Picker("Hemisphere", selection: $isNorth) {
                            Text("Northern Hemisphere").tag(true)
                            Text("Southern Hemisphere").tag(false)
                        }
                        .pickerStyle(.segmented)
                        .id("polar-hemi-\(nv)")

                        // Official NOAA SWPC Polar Projection Image (cached UIImage, lazy per-hemisphere)
                        polarOvalImageCard(nightVision: nv)

                        // Forecast timing & telemetry metadata (site-local AM/PM timestamps + live validity)
                        forecastMetadataCard(spaceWeather: activeSW, now: now, nightVision: nv)

                        // Live L1 Solar Wind (DSCOVR / ACE / SOLAR-1 / IMAP)
                        solarWindL1Card(nightVision: nv)

                        // 48-Hour 3h Kp Timeline (reuses already-fetched & backfilled Kp series)
                        if !timelinePoints.isEmpty {
                            kpTimeline48hCard(
                                points: timelinePoints,
                                horizonRequiredKp: horizonRequiredKp,
                                now: now,
                                nightVision: nv
                            )
                        }

                        // 3-Day Local-Timezone Kp Outlook (reuses already-fetched & backfilled Kp series)
                        if !outlookDays.isEmpty {
                            threeDayOutlookCard(days: outlookDays, now: now, nightVision: nv)
                        }

                        // Official NOAA SWPC Active Bulletins (hidden when none are in force)
                        if !activeBulletins.isEmpty {
                            noaaActiveBulletinsCard(bulletins: activeBulletins, now: now, nightVision: nv)
                        }
                    }
                    .padding(16)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("NOAA Polar Oval")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        triggerRefresh(forceRefresh: true)
                    } label: {
                        if isManualRefreshing {
                            ProgressView()
                                .controlSize(.small)
                                .tint(AstroTheme.accent(nightVision: nv))
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .foregroundStyle(AstroTheme.accent(nightVision: nv))
                        }
                    }
                    .disabled(isManualRefreshing)
                    .accessibilityLabel("Refresh aurora forecast")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(AstroTheme.accent(nightVision: nv))
                }
            }
            .toolbarBackground(AstroTheme.canvas(nightVision: nv), for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
            .task {
                refreshDerivedAuroraMetrics()
                await viewModel.refreshAuroraSpaceWeather(force: false, northernHemisphere: isNorth)
                guard !Task.isCancelled else { return }
                refreshDerivedAuroraMetrics()
            }
            .onChange(of: derivedMetricsKey) { _, _ in
                refreshDerivedAuroraMetrics()
            }
            .onChange(of: isNorth) { _, newIsNorth in
                // Swap instantaneously to cached image for the newly selected hemisphere if present,
                // and lazy-load only that hemisphere if missing or past its 3-minute cooldown.
                viewModel.loadAuroraHemisphereImage(northernHemisphere: newIsNorth, force: false)
            }
            .onDisappear {
                refreshTask?.cancel()
                refreshTask = nil
            }
        }
    }

    // MARK: - Polar Oval Image & Metadata Cards

    private func polarOvalImageCard(nightVision nv: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black)

            if let polarImage {
                Image(uiImage: polarImage)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        if nv {
                            Color(red: 0.60, green: 0.0, blue: 0.0)
                                .opacity(0.65)
                                .blendMode(.multiply)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
            } else if imageLoadFailed && !isLoadingImage {
                VStack(spacing: 8) {
                    Image(systemName: "wifi.slash")
                        .font(.title2)
                        .foregroundStyle(AstroTheme.warningColor(nightVision: nv))
                    Text("Unable to load NOAA polar image while offline.")
                        .font(.caption)
                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                    Button("Retry") {
                        triggerRefresh(forceRefresh: true)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AstroTheme.accent(nightVision: nv))
                }
                .frame(maxWidth: .infinity, minHeight: 280)
            } else {
                VStack(spacing: 10) {
                    ProgressView()
                        .tint(AstroTheme.accent(nightVision: nv))
                    Text("Loading NOAA SWPC Aurora Oval…")
                        .font(.caption)
                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                }
                .frame(maxWidth: .infinity, minHeight: 320)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.5)
        )
    }

    private func forecastMetadataCard(
        spaceWeather: SpaceWeatherSnapshot?,
        now: Date,
        nightVision nv: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("FORECAST METADATA")
                    .font(.caption2.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                Spacer()
                if isLoadingMetadata && metadata == nil {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(AstroTheme.accent(nightVision: nv))
                } else if let validity = metadata?.relativeValidityLabel(relativeTo: now) {
                    Text(validity)
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.accent(nightVision: nv))
                }
            }

            HStack(spacing: 16) {
                if let obs = metadata?.observationTime {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("OBSERVED")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                        Text(AstroTimeFormat.time(obs, timeZone: timeZone))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                    }
                }
                if let fcst = metadata?.forecastTime {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("FORECAST VALID")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                        Text(AstroTimeFormat.time(fcst, timeZone: timeZone))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.accent(nightVision: nv))
                    }
                }
                if let sw = spaceWeather {
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("GLOBAL (\(sw.globalStatus.shortLabel.uppercased()))")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                            .lineLimit(1)
                        let kpText = String(format: "Kp %.1f", sw.kpIndex)
                        let geoText = sw.effectiveRollingBzNt != nil ? "\(kpText) · \(sw.bzShortLabel)" : kpText
                        Text(geoText)
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                    }
                }
            }

            if let sample = localSample {
                let geomagLat = GeomagneticLocationModel.geomagneticLatitude(
                    latitude: activeLocation.latitude,
                    longitude: activeLocation.longitude
                )
                let dir = GeomagneticLocationModel.shortCompassPoleward(geomagneticLatitude: geomagLat)
                InstrumentDivider(nightVision: nv)
                HStack(spacing: 8) {
                    Text("OVATION · \(activeLocation.name.uppercased())")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                        .lineLimit(1)
                    Spacer()
                    Text("Overhead \(sample.overheadProbability)% · \(dir) \(sample.horizonPeakProbability)%")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                }
            }

            Text("Source: NOAA Space Weather Prediction Center (SWPC) OVATION Prime Aurora Forecast.")
                .font(.caption2)
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
        }
        .padding(14)
        .instrumentCard(nightVision: nv, cornerRadius: 14)
    }

    // MARK: - Live Solar Wind (L1) Card

    private func solarWindL1Card(nightVision nv: Bool) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("SOLAR WIND (L1)")
                    .font(.caption2.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))

                Spacer(minLength: 4)

                if isLoadingSolarWind && solarWindL1 == nil {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(AstroTheme.accent(nightVision: nv))
                } else if let wind = solarWindL1 {
                    let metaParts: [String] = [
                        wind.spacecraftDisplayName,
                        wind.latestObservedAt.map { AstroTimeFormat.time($0, timeZone: timeZone) }
                    ].compactMap { $0 }

                    if !metaParts.isEmpty {
                        Text(metaParts.joined(separator: " · "))
                            .font(.system(size: 10, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                            .lineLimit(1)
                    }
                } else if didAttemptSolarWind {
                    Text("Unavailable")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                }
            }

            if let wind = solarWindL1 {
                VStack(spacing: 10) {
                    solarWindMetricRow(
                        label: "Bz",
                        value: wind.bzFormatted,
                        status: wind.bzStatusLabel,
                        progress: wind.bzProgress,
                        color: bzMetricColor(wind.bzTone, nightVision: nv),
                        nightVision: nv
                    )

                    solarWindMetricRow(
                        label: "Bt",
                        value: wind.btFormatted,
                        status: wind.btStatusLabel,
                        progress: wind.btProgress,
                        color: solarWindMetricColor(wind.btTone, nightVision: nv),
                        nightVision: nv
                    )

                    solarWindMetricRow(
                        label: "Speed",
                        value: wind.speedFormatted,
                        status: wind.speedStatusLabel,
                        progress: wind.speedProgress,
                        color: solarWindMetricColor(wind.speedTone, nightVision: nv),
                        nightVision: nv
                    )

                    solarWindMetricRow(
                        label: "Density",
                        value: wind.densityFormatted,
                        status: wind.densityStatusLabel,
                        progress: wind.densityProgress,
                        color: solarWindMetricColor(wind.densityTone, nightVision: nv),
                        nightVision: nv
                    )
                }

                InstrumentDivider(nightVision: nv)

                HStack(spacing: 6) {
                    Image(systemName: "wind")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(bzMetricColor(wind.bzTone, nightVision: nv))

                    Text(wind.summaryLine)
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if isLoadingSolarWind {
                Text("Fetching real-time L1 solar wind telemetry…")
                    .font(.caption)
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
            } else {
                Text("Real-time L1 solar wind telemetry is temporarily unavailable.")
                    .font(.caption)
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
            }
        }
        .padding(14)
        .instrumentCard(nightVision: nv, cornerRadius: 14)
    }

    private func solarWindMetricRow(
        label: String,
        value: String,
        status: String,
        progress: Double,
        color: Color,
        nightVision nv: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                    .frame(width: 52, alignment: .leading)

                Text(value)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                    .lineLimit(1)

                Spacer(minLength: 6)

                Text(status)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(color)
                    .lineLimit(1)
            }

            GeometryReader { geo in
                let clamped = max(0.0, min(1.0, progress))
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(nv ? AstroTheme.redGridline.opacity(0.55) : Color.white.opacity(0.09))
                    if clamped > 0 {
                        Capsule()
                            .fill(color)
                            .frame(width: max(6, geo.size.width * clamped))
                    }
                }
            }
            .frame(height: 4)
        }
    }

    // MARK: - 48-Hour Kp Timeline Card

    private func kpTimeline48hCard(
        points: [KpForecastPoint],
        horizonRequiredKp: Double,
        now: Date,
        nightVision nv: Bool
    ) -> some View {
        let peakPoint = points.max(by: { $0.kp < $1.kp })
        let nowSlotID = currentKpSlotID(in: points, now: now)
        let yAxisMax = SpaceWeatherSnapshot.kpTimelineYAxisMax(for: points)
        let labelHeadroom: CGFloat = 18
        let plotHeight: CGFloat = 96
        let totalPlotHeight = labelHeadroom + plotHeight
        let barColumnWidth: CGFloat = 40
        let barSpacing: CGFloat = 6
        let clampedThresholdKp = min(yAxisMax, max(0.0, horizonRequiredKp))
        let thresholdY = labelHeadroom + plotHeight * (1.0 - clampedThresholdKp / yAxisMax)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("KP TIMELINE (NEXT 48H)")
                    .font(.caption2.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))

                Spacer(minLength: 4)

                if let peak = peakPoint {
                    let peakDay = AstroTimeFormat.weekday(peak.time, timeZone: timeZone)
                    let peakHour = AstroTimeFormat.hour(peak.time, timeZone: timeZone)
                    Text("PEAK Kp \(SpaceWeatherSnapshot.formattedKpValue(peak.kp)) · \(peakDay) \(peakHour)")
                        .font(.system(size: 9.5, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(kpTimelineBarColor(for: peak.kp, isPeak: peak.kp > 0, nightVision: nv))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }

            // Compact Legend: Observed (solid) vs Predicted (tinted outline) + single Local horizon threshold
            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(nv ? AstroTheme.redPrimary : AstroTheme.instrumentCyan)
                        .frame(width: 8, height: 8)
                    Text("Observed")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                }

                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(nv ? Color.black : AstroTheme.instrumentCyan.opacity(0.16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .stroke(nv ? AstroTheme.redPrimary : AstroTheme.instrumentCyan, lineWidth: 1.25)
                        )
                        .frame(width: 8, height: 8)
                    Text("Predicted")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                }

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    Rectangle()
                        .fill(Color.clear)
                        .frame(width: 12, height: 1)
                        .overlay(
                            Path { p in
                                p.move(to: CGPoint(x: 0, y: 0.5))
                                p.addLine(to: CGPoint(x: 12, y: 0.5))
                            }
                            .stroke(
                                nv ? AstroTheme.redSecondary.opacity(0.75) : AstroTheme.secondaryText(nightVision: false).opacity(0.7),
                                style: StrokeStyle(lineWidth: 1, dash: [3, 2])
                            )
                        )
                    Text(String(format: "Local ~Kp %.1f", horizonRequiredKp))
                        .font(.system(size: 9.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                        .lineLimit(1)
                }
            }

            // Horizontally scrollable 3-hour Kp bar chart
            ScrollView(.horizontal, showsIndicators: false) {
                let totalWidth = CGFloat(points.count) * barColumnWidth + CGFloat(max(0, points.count - 1)) * barSpacing

                VStack(alignment: .leading, spacing: 0) {
                    ZStack(alignment: .topLeading) {
                        // Faint horizontal dashed reference line spanning the full chart behind the bars
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: thresholdY))
                            path.addLine(to: CGPoint(x: totalWidth, y: thresholdY))
                        }
                        .stroke(
                            nv ? AstroTheme.redSecondary.opacity(0.55) : Color.white.opacity(0.22),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                        )

                        // 3-hour bars with score labels anchored 5 pt directly above each bar's top cap
                        HStack(alignment: .bottom, spacing: barSpacing) {
                            ForEach(points) { pt in
                                let isObserved = pt.isObservedOrEstimated
                                let isPeak = peakPoint?.id == pt.id && pt.kp > 0
                                let barColor = kpTimelineBarColor(for: pt.kp, isPeak: isPeak, nightVision: nv)
                                let barHeight = max(6, plotHeight * min(1.0, max(0.0, pt.kp) / yAxisMax))

                                ZStack(alignment: .bottom) {
                                    Color.clear
                                        .frame(width: barColumnWidth, height: totalPlotHeight)

                                    VStack(spacing: 5) {
                                        Text(SpaceWeatherSnapshot.formattedKpValue(pt.kp))
                                            .font(.system(size: 9.5, weight: isPeak ? .bold : .semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(
                                                isPeak
                                                    ? barColor
                                                    : AstroTheme.primaryText(nightVision: nv).opacity(isObserved ? 0.96 : 0.80)
                                            )
                                            .lineLimit(1)
                                            .fixedSize()

                                        if isObserved {
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .fill(barColor)
                                                .frame(width: 18, height: barHeight)
                                        } else {
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .fill(nv ? Color.black : barColor.opacity(0.16))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                        .strokeBorder(barColor, lineWidth: 1.5)
                                                )
                                                .frame(width: 18, height: barHeight)
                                        }
                                    }
                                }
                                .frame(width: barColumnWidth, height: totalPlotHeight)
                            }
                        }
                    }
                    .frame(width: totalWidth, height: totalPlotHeight, alignment: .topLeading)

                    // Single continuous subtle horizontal baseline spanning the full scrollable chart width
                    Rectangle()
                        .fill(AstroTheme.hairline(nightVision: nv))
                        .frame(width: totalWidth, height: 0.5)

                    // Strict 12-hour AM/PM time labels + day-change headers + NOW indicator
                    HStack(alignment: .top, spacing: barSpacing) {
                        ForEach(Array(points.enumerated()), id: \.element.id) { index, pt in
                            let isNowSlot = nowSlotID == pt.id
                            let showDayPrefix: Bool = {
                                if index == 0 { return true }
                                return !cal.isDate(points[index - 1].time, inSameDayAs: pt.time)
                            }()

                            VStack(spacing: 0) {
                                VStack(spacing: 1) {
                                    Text(showDayPrefix ? AstroTimeFormat.weekday(pt.time, timeZone: timeZone) : " ")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                                        .lineLimit(1)

                                    Text(AstroTimeFormat.hour(pt.time, timeZone: timeZone))
                                        .font(.system(size: 9, weight: isNowSlot ? .bold : .medium))
                                        .monospacedDigit()
                                        .foregroundStyle(
                                            isNowSlot
                                                ? AstroTheme.accent(nightVision: nv)
                                                : AstroTheme.tertiaryText(nightVision: nv)
                                        )
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                                .padding(.top, 5)

                                HStack(spacing: 2) {
                                    if isNowSlot {
                                        Circle()
                                            .fill(AstroTheme.accent(nightVision: nv))
                                            .frame(width: 4.5, height: 4.5)
                                        Text("NOW")
                                            .font(.system(size: 7.5, weight: .bold))
                                            .foregroundStyle(AstroTheme.accent(nightVision: nv))
                                    }
                                }
                                .frame(height: 11)
                                .padding(.top, 1)
                            }
                            .frame(width: barColumnWidth)
                        }
                    }
                    .frame(width: totalWidth, alignment: .leading)
                }
                .padding(.vertical, 2)
            }
        }
        .padding(14)
        .instrumentCard(nightVision: nv, cornerRadius: 14)
    }

    // MARK: - 3-Day Outlook Card

    private func threeDayOutlookCard(
        days: [DailyKpOutlook],
        now: Date,
        nightVision nv: Bool
    ) -> some View {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("3-DAY OUTLOOK")
                    .font(.caption2.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                Spacer()
                Text("LOCAL TIME · KP 0–9")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
            }

            VStack(spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.element.id) { idx, day in
                    if idx > 0 {
                        InstrumentDivider(nightVision: nv)
                            .padding(.vertical, 8)
                    }

                    let isToday = cal.isDate(day.dayStart, inSameDayAs: now)
                    let dayTitle = isToday ? "Today" : AstroTimeFormat.weekday(day.dayStart, timeZone: timeZone)
                    let dateText = AstroTimeFormat.shortDate(day.dayStart, timeZone: timeZone)
                    let severityColor = statusColor(for: day.peakStatus, nightVision: nv)

                    HStack(alignment: .center, spacing: 10) {
                        // Day name + date
                        VStack(alignment: .leading, spacing: 1) {
                            Text(dayTitle)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                .lineLimit(1)
                            Text(dateText)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                                .lineLimit(1)
                        }
                        .frame(width: 62, alignment: .leading)

                        // Slim min–max range bar + min – max caption
                        VStack(alignment: .leading, spacing: 4) {
                            GeometryReader { geo in
                                let width = geo.size.width
                                let minFrac = max(0.0, min(1.0, day.minKp / 9.0))
                                let maxFrac = max(minFrac, min(1.0, day.maxKp / 9.0))
                                let barX = width * minFrac
                                let barW = max(8, width * (maxFrac - minFrac))
                                let clampedX = min(barX, max(0, width - barW))

                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(nv ? AstroTheme.redGridline.opacity(0.55) : Color.white.opacity(0.09))
                                    Capsule()
                                        .fill(severityColor)
                                        .frame(width: barW)
                                        .offset(x: clampedX)
                                }
                            }
                            .frame(height: 5.5)

                            Text("\(SpaceWeatherSnapshot.formattedKpValue(day.minKp)) – \(SpaceWeatherSnapshot.formattedKpValue(day.maxKp))")
                                .font(.system(size: 9.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                                .lineLimit(1)
                        }

                        // Peak Kp + severity pill
                        HStack(spacing: 6) {
                            Text(SpaceWeatherSnapshot.formattedKpValue(day.maxKp))
                                .font(.subheadline.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                .frame(width: 26, alignment: .trailing)

                            Text(day.peakStatus.outlookLabel)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(severityColor)
                                .lineLimit(1)
                                .frame(minWidth: 56)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    nv ? Color.black : AstroTheme.subtleSurface(nightVision: false),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule()
                                        .stroke(severityColor.opacity(nv ? 0.65 : 0.45), lineWidth: 0.6)
                                )
                        }
                    }
                }
            }
        }
        .padding(14)
        .instrumentCard(nightVision: nv, cornerRadius: 14)
    }

    // MARK: - NOAA Active Bulletins Card

    private func noaaActiveBulletinsCard(
        bulletins: [NoaaGeomagneticBulletin],
        now: Date,
        nightVision nv: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("NOAA ACTIVE BULLETINS")
                    .font(.caption2.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                Spacer()
                Text("SWPC")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
            }

            VStack(spacing: 0) {
                ForEach(Array(bulletins.enumerated()), id: \.element.id) { idx, bulletin in
                    if idx > 0 {
                        InstrumentDivider(nightVision: nv)
                            .padding(.vertical, 8)
                    }

                    let scale = bulletin.displayScale(at: now)
                    let badgeText = bulletin.badgeCode(at: now)
                    let tint = bulletinColor(scale: scale, nightVision: nv)
                    let kindTag: String = {
                        switch bulletin.kind {
                        case .alert: return "ALERT"
                        case .warning: return bulletin.isExtended ? "EXTENDED" : "WARNING"
                        case .watch: return "WATCH"
                        }
                    }()

                    HStack(alignment: .center, spacing: 10) {
                        Text(badgeText)
                            .font(.system(size: 10.5, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(tint)
                            .frame(minWidth: 28)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(
                                nv ? Color.black : tint.opacity(0.14),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .stroke(tint.opacity(nv ? 0.65 : 0.4), lineWidth: 0.6)
                            )

                        VStack(alignment: .leading, spacing: 2) {
                            Text(bulletin.shortTitle(at: now))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                .lineLimit(1)

                            Text(bulletin.validWindowLabel(timeZone: timeZone, now: now))
                                .font(.caption2.weight(.medium))
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }

                        Spacer(minLength: 4)

                        Text(kindTag)
                            .font(.system(size: 8.5, weight: .bold))
                            .tracking(0.4)
                            .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(14)
        .instrumentCard(nightVision: nv, cornerRadius: 14)
    }

    private func bulletinColor(scale: Int, nightVision nv: Bool) -> Color {
        if nv {
            return scale >= 1 ? AstroTheme.redPrimary : AstroTheme.redSecondary
        }
        switch scale {
        case 0: return AstroTheme.instrumentCyan
        case 1: return AstroTheme.amberMarginal
        case 2: return AstroTheme.tierPoor
        case 3: return AstroTheme.tierTerrible
        case 4: return Color(red: 0.94, green: 0.22, blue: 0.34)
        default: return Color(red: 0.92, green: 0.24, blue: 0.62)
        }
    }

    // MARK: - Telemetry Loading (Routed Through Shared DashboardViewModel)

    private func triggerRefresh(forceRefresh: Bool) {
        refreshTask?.cancel()
        let targetNorth = isNorth
        refreshTask = Task {
            await viewModel.refreshAuroraSpaceWeather(
                force: forceRefresh,
                northernHemisphere: targetNorth
            )
            guard !Task.isCancelled else { return }
            refreshDerivedAuroraMetrics()
            refreshTask = nil
        }
    }

    // MARK: - Helpers & Color Mapping

    private func kpTimelineBarColor(for kp: Double, isPeak: Bool, nightVision nv: Bool) -> Color {
        let status = GeomagneticActivityStatus.from(kp: kp)
        if nv {
            if status.gScaleLevel >= 1 || isPeak {
                return AstroTheme.redPrimary
            }
            return AstroTheme.redSecondary
        }
        if status.gScaleLevel >= 1 {
            return statusColor(for: status, nightVision: false)
        }
        if isPeak {
            return AstroTheme.amberMarginal
        }
        return AstroTheme.instrumentCyan
    }

    private func currentKpSlotID(in points: [KpForecastPoint], now: Date) -> Date? {
        if let active = points.last(where: { $0.time <= now && $0.time.addingTimeInterval(3 * 3600) > now }) {
            return active.id
        }
        if let nearest = points.min(by: { abs($0.time.timeIntervalSince(now)) < abs($1.time.timeIntervalSince(now)) }),
           abs(nearest.time.timeIntervalSince(now)) <= 3 * 3600 {
            return nearest.id
        }
        return nil
    }

    private func bzMetricColor(_ tone: LiveSolarWindSnapshot.MetricTone, nightVision nv: Bool) -> Color {
        if nv {
            switch tone {
            case .strong, .favorable: return AstroTheme.redPrimary
            case .elevated, .mild: return AstroTheme.redSecondary
            case .quiet: return AstroTheme.redTertiary
            }
        }
        switch tone {
        case .strong: return AstroTheme.tierExcellent
        case .favorable: return AstroTheme.tierGood
        case .elevated, .mild: return AstroTheme.instrumentCyan
        case .quiet: return AstroTheme.mutedSlate
        }
    }

    private func solarWindMetricColor(_ tone: LiveSolarWindSnapshot.MetricTone, nightVision nv: Bool) -> Color {
        if nv {
            switch tone {
            case .strong, .favorable: return AstroTheme.redPrimary
            case .elevated, .mild: return AstroTheme.redSecondary
            case .quiet: return AstroTheme.redTertiary
            }
        }
        switch tone {
        case .strong: return AstroTheme.amberMarginal
        case .favorable: return AstroTheme.tierGood
        case .elevated: return AstroTheme.instrumentCyan
        case .mild: return AstroTheme.secondaryText(nightVision: false)
        case .quiet: return AstroTheme.mutedSlate
        }
    }

    private func statusColor(for status: GeomagneticActivityStatus, nightVision nv: Bool) -> Color {
        if nv {
            switch status {
            case .g1Minor, .g2Moderate, .g3Strong, .g4Severe, .g5Extreme:
                return AstroTheme.redPrimary
            case .active, .unsettled:
                return AstroTheme.redSecondary
            case .quiet:
                return AstroTheme.redTertiary
            }
        }
        switch status {
        case .quiet: return AstroTheme.mutedSlate
        case .unsettled: return AstroTheme.secondaryText(nightVision: false)
        case .active: return AstroTheme.instrumentCyan
        case .g1Minor: return AstroTheme.amberMarginal
        case .g2Moderate: return AstroTheme.tierPoor
        case .g3Strong, .g4Severe, .g5Extreme: return AstroTheme.tierTerrible
        }
    }
}
