import SwiftUI

/// Full-width Location-Aware Aurora Forecast card placed directly beneath the forecast:
/// - Primary section: Local Aurora Visibility (5-segment tier bar + daylight/twilight/cloud
///   override + dipole geomagnetic threshold + OVATION sampling) paired with live/observed Kp
///   and site-local 12-hour AM/PM timestamp.
/// - Separated strip below: NOAA SWPC / Space Weather Canada Global Planetary Geomagnetic Status
///   + IMF Bz + tonight's forecast peak, followed by a compact 3-day Kp trend bar strip.
struct AuroraDarkSkyCardView: View {
    let location: ObservingLocation
    let spaceWeather: SpaceWeatherSnapshot?
    let visibility: LocalAuroraVisibility
    let timeZone: TimeZone
    let referenceDate: Date
    let nightVision: Bool

    init(
        location: ObservingLocation,
        spaceWeather: SpaceWeatherSnapshot?,
        visibility: LocalAuroraVisibility? = nil,
        timeZone: TimeZone? = nil,
        referenceDate: Date = Date(),
        nightVision: Bool
    ) {
        let resolvedTZ = timeZone ?? location.localTimeZone
        self.location = location
        self.spaceWeather = spaceWeather
        self.timeZone = resolvedTZ
        self.referenceDate = referenceDate
        self.nightVision = nightVision
        self.visibility = visibility ?? LocalAuroraVisibility.evaluate(
            spaceWeather: spaceWeather,
            location: location,
            hourly: [],
            moon: nil,
            now: referenceDate,
            timeZone: resolvedTZ
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("AURORA FORECAST")
                    .font(.caption2.weight(.semibold))
                    .tracking(1.0)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
                Spacer()
                Text(spaceWeather?.sourceName ?? "Offline")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
            }

            localVisibilitySection

            // Strictly separated Global Planetary Status (NOAA SWPC / SWC Kp scale + IMF Bz + Forecast Peak)
            InstrumentDivider(nightVision: nightVision)
            globalStatusRow

            // Compact 3-Day Kp trend micro-bars when NOAA forecast is present
            if let forecast = spaceWeather?.forecast, !forecast.isEmpty {
                let upcoming = forecast.filter { $0.time >= referenceDate.addingTimeInterval(-6 * 3600) }
                let displayPoints = Array((upcoming.isEmpty ? forecast : upcoming).prefix(24))
                InstrumentDivider(nightVision: nightVision)
                kpSparkline(displayPoints)
            }
        }
        .padding(14)
        .instrumentCard(nightVision: nightVision)
    }

    // MARK: - Full-Width Location-Aware Local Aurora Section

    private var localVisibilitySection: some View {
        let tier = visibility.potentialTier
        let isBlocked = visibility.isBlocked
        let activeColor = tierColor(for: tier, blocked: isBlocked)
        let polewardCompass = GeomagneticLocationModel.shortCompassPoleward(
            geomagneticLatitude: visibility.geomagneticLatitude
        )

        return VStack(alignment: .leading, spacing: 10) {
            // Top split: Local Visibility Status Badge on left, Current Kp + Site-Local Timestamp on right
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Label("LOCAL VISIBILITY", systemImage: "sparkles")
                        .font(.system(size: 9.5, weight: .semibold))
                        .tracking(0.5)
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                        .lineLimit(1)

                    Text(isBlocked ? visibility.displayBadgeLabel : "\(tier.rawValue)/5 \(tier.label)")
                        .font(.system(size: 11.5, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(activeColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            nightVision ? Color.black : AstroTheme.subtleSurface(nightVision: false),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .stroke(
                                    isBlocked
                                        ? AstroTheme.hairline(nightVision: nightVision)
                                        : activeColor.opacity(nightVision ? 0.65 : 0.45),
                                    lineWidth: 0.6
                                )
                        )
                }

                Spacer(minLength: 8)

                // Kp Index + exact site-local timestamp + source freshness
                VStack(alignment: .trailing, spacing: 3) {
                    if let sw = spaceWeather {
                        let kpPrefix: String = {
                            switch sw.kpSourceKind {
                            case .liveEstimated: return "Live Kp"
                            case .observed3h: return "Kp"
                            case .forecast: return "Fcst Kp"
                            }
                        }()

                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("\(kpPrefix) \(sw.formattedKpValue)")
                                .font(.system(size: 15.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.primaryText(nightVision: nightVision))
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)

                            if let timeLabel = sw.kpLocalTimeLabel(timeZone: timeZone) {
                                Text("· \(timeLabel)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                        }

                        HStack(spacing: 5) {
                            if let gCode = sw.globalStatus.gScaleCode {
                                Text("\(gCode) · \(sw.kpThirdsLabel)")
                                    .font(.system(size: 8, weight: .bold))
                                    .monospacedDigit()
                                    .foregroundStyle(globalStatusColor)
                                    .padding(.horizontal, 4.5)
                                    .padding(.vertical, 1)
                                    .background(
                                        nightVision ? Color.black : AstroTheme.subtleSurface(nightVision: false),
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule()
                                            .stroke(globalStatusColor.opacity(nightVision ? 0.6 : 0.4), lineWidth: 0.5)
                                    )
                            }

                            Text(sw.kpSourceKind == .liveEstimated ? "NOAA 1m Est." : sw.kpSourceCaption)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                                .lineLimit(1)

                            if sw.isKpStale(relativeTo: referenceDate) {
                                Text("STALE")
                                    .font(.system(size: 7.5, weight: .bold))
                                    .foregroundStyle(AstroTheme.warningColor(nightVision: nightVision))
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(
                                        nightVision ? Color.black : AstroTheme.subtleSurface(nightVision: false),
                                        in: Capsule()
                                    )
                            }
                        }
                    } else {
                        Text("Kp — · Offline")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                    }
                }
            }

            // Full-width 5-segment horizontal local visibility bar (dimmed when blocked to still convey potential)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    ForEach(LocalAuroraTier.allCases, id: \.rawValue) { seg in
                        let isFilled = seg.rawValue <= tier.rawValue
                        Capsule()
                            .fill(segmentFill(isFilled: isFilled, tier: tier, blocked: isBlocked))
                            .frame(height: 6)
                    }
                }

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if isBlocked {
                        Text("\(tier.rawValue)/5 \(tier.label) geomagnetic potential")
                            .font(.system(size: 9.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                            .lineLimit(1)
                    } else {
                        Text(String(
                            format: "%.0f° geomag · ~Kp %.1f+ %@",
                            abs(visibility.geomagneticLatitude),
                            visibility.horizonRequiredKp,
                            visibility.viewingDirection
                        ))
                        .font(.system(size: 9.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                        .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if let ovHorizon = visibility.ovationHorizonPercent,
                       let ovOverhead = visibility.ovationOverheadPercent {
                        let readout = ovOverhead >= ovHorizon
                            ? "OVATION \(ovOverhead)% overhead"
                            : "OVATION \(ovHorizon)% \(polewardCompass.lowercased())"
                        Text(readout)
                            .font(.system(size: 9.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                            .lineLimit(1)
                    } else {
                        Text(String(format: "Overhead ~Kp %.1f+", visibility.overheadRequiredKp))
                            .font(.system(size: 9.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                            .lineLimit(1)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Global NOAA SWPC / SWC Planetary Status Strip

    private var globalStatusRow: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "globe.americas")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(globalStatusColor)

                Text(visibility.globalStatusLine)
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)
            }

            if visibility.forecastPeakCaption != nil || visibility.kpTrend != nil {
                HStack(alignment: .center, spacing: 6) {
                    if let peakCaption = visibility.forecastPeakCaption {
                        Text(peakCaption)
                            .font(.system(size: 10, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }

                    if let trend = visibility.kpTrend {
                        let trendColor = kpTrendColor(for: trend)
                        Text(trend.rawValue)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(trendColor)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                nightVision ? Color.black : AstroTheme.subtleSurface(nightVision: false),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .stroke(
                                        trendColor.opacity(nightVision ? 0.55 : 0.35),
                                        lineWidth: 0.5
                                    )
                            )
                    }

                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: - Compact 3-Day Kp Micro-Bars

    private func kpSparkline(_ points: [KpForecastPoint]) -> some View {
        let required = visibility.horizonRequiredKp
        let overhead = visibility.overheadRequiredKp
        let magLatText = String(format: "%.0f° mag", abs(visibility.geomagneticLatitude))

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("3-DAY KP FORECAST")
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                Spacer()
                Text(String(format: "%@ · ~Kp %.1f+ horizon", magLatText, required))
                    .font(.system(size: 9.5))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
            }

            HStack(alignment: .bottom, spacing: 2.5) {
                ForEach(points) { pt in
                    let heightFrac = max(0.14, min(1.0, pt.kp / 9.0))
                    let barFill: AnyShapeStyle = {
                        if nightVision {
                            if pt.kp >= overhead { return AnyShapeStyle(AstroTheme.redPrimary) }
                            if pt.kp >= required { return AnyShapeStyle(AstroTheme.redSecondary) }
                            return AnyShapeStyle(AstroTheme.redGridline)
                        }
                        if pt.kp >= overhead {
                            return AnyShapeStyle(AstroTheme.tierExcellent)
                        }
                        if pt.kp >= required {
                            return AnyShapeStyle(AstroTheme.instrumentCyan)
                        }
                        if pt.kp >= 4.0 {
                            return AnyShapeStyle(AstroTheme.subtleSteel.opacity(0.75))
                        }
                        return AnyShapeStyle(AstroTheme.subtleSteel.opacity(0.4))
                    }()

                    RoundedRectangle(cornerRadius: 2)
                        .fill(barFill)
                        .frame(maxWidth: .infinity)
                        .frame(height: 22 * heightFrac)
                }
            }
            .frame(height: 24, alignment: .bottom)
        }
    }

    // MARK: - Color Mapping

    private func tierColor(for tier: LocalAuroraTier, blocked: Bool) -> Color {
        if blocked {
            return nightVision ? AstroTheme.redTertiary : AstroTheme.mutedSlate
        }
        if nightVision {
            switch tier {
            case .active, .likely: return AstroTheme.redPrimary
            case .possible: return AstroTheme.redSecondary
            case .low, .unlikely: return AstroTheme.redTertiary
            }
        }
        switch tier {
        case .active: return AstroTheme.tierExcellent
        case .likely: return AstroTheme.tierGood
        case .possible: return AstroTheme.instrumentCyan
        case .low: return AstroTheme.secondaryText(nightVision: false)
        case .unlikely: return AstroTheme.mutedSlate
        }
    }

    private func segmentFill(isFilled: Bool, tier: LocalAuroraTier, blocked: Bool) -> Color {
        if !isFilled {
            return nightVision ? AstroTheme.redGridline.opacity(0.6) : Color.white.opacity(0.08)
        }
        if blocked {
            return nightVision ? AstroTheme.redTertiary.opacity(0.45) : AstroTheme.mutedSlate.opacity(0.45)
        }
        return tierColor(for: tier, blocked: false)
    }

    private func kpTrendColor(for trend: KpTrend) -> Color {
        if nightVision {
            switch trend {
            case .rising, .sustained: return AstroTheme.redPrimary
            case .falling: return AstroTheme.redSecondary
            case .steady: return AstroTheme.redTertiary
            }
        }
        switch trend {
        case .rising: return AstroTheme.instrumentCyan
        case .sustained: return AstroTheme.tierGood
        case .falling: return AstroTheme.secondaryText(nightVision: false)
        case .steady: return AstroTheme.mutedSlate
        }
    }

    private var globalStatusColor: Color {
        if nightVision {
            switch visibility.globalStatus {
            case .g1Minor, .g2Moderate, .g3Strong, .g4Severe, .g5Extreme:
                return AstroTheme.redPrimary
            default:
                return AstroTheme.redSecondary
            }
        }
        switch visibility.globalStatus {
        case .quiet: return AstroTheme.mutedSlate
        case .unsettled: return AstroTheme.secondaryText(nightVision: false)
        case .active: return AstroTheme.instrumentCyan
        case .g1Minor, .g2Moderate: return AstroTheme.tierGood
        case .g3Strong, .g4Severe, .g5Extreme: return AstroTheme.tierExcellent
        }
    }
}
