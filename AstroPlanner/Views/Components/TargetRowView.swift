import SwiftUI

struct TargetRowView: View {
    let report: TargetNightReport
    let nightVision: Bool
    /// Pre-aggregated O(1) progress summary from `SessionLogStore` (never computed inside `body`).
    var progress: TargetProgressSummary? = nil
    /// Optional user-saved custom goal in minutes (overrides recommended minutes when set).
    var customGoalMinutes: Int? = nil
    /// Optional auto-estimated recommended integration for this target, site Bortle, and active rig.
    var recommendation: IntegrationRecommendation? = nil

    var body: some View {
        let loggedMinutes = progress?.totalLoggedMinutes ?? 0
        let hasStartedOrGoal = loggedMinutes > 0 || customGoalMinutes != nil
        let effectiveGoalMinutes = customGoalMinutes ?? recommendation?.recommendedMinutes ?? 120

        HStack(spacing: 12) {
            // Left: identity, telemetry, filter badge & integration progress
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(report.target.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nightVision))
                        .lineLimit(1)

                    Text(report.target.catalogID)
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                        .lineLimit(1)
                }

                HStack(spacing: 5) {
                    Text(report.target.category.shortLabel)
                        .font(.system(size: 9, weight: .semibold))
                        .tracking(0.4)
                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))

                    Text("·")
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))

                    if report.currentPosition.altitude > 0 {
                        Text("\(report.currentPosition.altitude.safeRoundedInt())° \(report.currentPosition.compassDirection)")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
                    } else {
                        Text("BELOW")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                    }

                    if let transitLabel = report.formattedTransitTime {
                        Text("· PK \(transitLabel)")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                    }

                    if report.moonSeparationDegrees < 35 {
                        Image(systemName: "moon.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(AstroTheme.warningColor(nightVision: nightVision))
                    }
                }
                .lineLimit(1)

                // Auto-recommended filter pill + subtle Est. rec. hint for unstarted targets
                HStack(spacing: 6) {
                    filterBadge

                    if !hasStartedOrGoal, let rec = recommendation {
                        Text("Rec. \(rec.shortDurationLabel)")
                            .font(.system(size: 9.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                            .lineLimit(1)
                    }
                }

                // Slim integration progress bar & telemetry for started or goal-set targets
                if hasStartedOrGoal {
                    progressRow(
                        loggedMinutes: loggedMinutes,
                        goalMinutes: effectiveGoalMinutes
                    )
                    .padding(.top, 2)
                }
            }

            Spacer(minLength: 4)

            // Right: miniature altitude arc + framing badge + peak altitude
            VStack(alignment: .trailing, spacing: 4) {
                MiniAltitudeArcView(samples: report.altitudeSamples, nightVision: nightVision)

                HStack(spacing: 6) {
                    Text(report.framingFit.shortCode)
                        .font(.system(size: 9, weight: .semibold))
                        .tracking(0.4)
                        .foregroundStyle(framingTextColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            AstroTheme.subtleSurface(nightVision: nightVision),
                            in: RoundedRectangle(cornerRadius: 4)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(AstroTheme.hairline(nightVision: nightVision), lineWidth: 0.5)
                        )

                    Text("\(report.peakAltitude.safeRoundedInt())°")
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nightVision))
                        .frame(width: 24, alignment: .trailing)
                }
            }
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func progressRow(loggedMinutes: Double, goalMinutes: Int) -> some View {
        let clampedGoal = max(15, goalMinutes)
        let fraction = min(1.0, max(0.0, loggedMinutes / Double(clampedGoal)))
        let pct = ((loggedMinutes / Double(clampedGoal)) * 100.0).safeRoundedInt()
        let isGoalMet = loggedMinutes >= Double(clampedGoal) - 0.5
        let loggedText = IntegrationRecommender.formatProgressDuration(minutes: loggedMinutes)
        let goalText = IntegrationRecommender.formatProgressDuration(minutes: Double(clampedGoal))
        let fillColor: Color = {
            if nightVision {
                return AstroTheme.redPrimary
            }
            return isGoalMet ? AstroTheme.tierColor(.excellent, nightVision: false) : AstroTheme.accent(nightVision: false)
        }()

        return VStack(alignment: .leading, spacing: 3) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(AstroTheme.barTrack(nightVision: nightVision))
                        .frame(height: 3.5)
                    if fraction > 0 {
                        Capsule()
                            .fill(fillColor)
                            .frame(width: max(4, proxy.size.width * fraction), height: 3.5)
                    }
                }
            }
            .frame(height: 4)

            HStack(spacing: 4) {
                if isGoalMet {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(fillColor)
                }
                Text("\(loggedText) / \(goalText) · \(pct)%")
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(
                        isGoalMet
                            ? fillColor
                            : AstroTheme.secondaryText(nightVision: nightVision)
                    )
                    .lineLimit(1)
            }
        }
    }

    private var filterBadge: some View {
        let rec = report.filterRecommendation
        let isDual = rec.choice == .dualBand
        let tintColor: Color = {
            if nightVision {
                return isDual ? AstroTheme.redPrimary : AstroTheme.redSecondary
            }
            return isDual ? AstroTheme.instrumentCyan : AstroTheme.instrumentSlate
        }()

        return HStack(spacing: 4) {
            Image(systemName: isDual ? "camera.filters" : "sun.min")
                .font(.system(size: 8.5, weight: .semibold))
            Text(rec.displayName)
                .font(.system(size: 8.5, weight: .bold))
                .tracking(0.2)
            if rec.isMoonDriven {
                Image(systemName: "moon.stars.fill")
                    .font(.system(size: 7.5))
            }
        }
        .foregroundStyle(tintColor)
        .padding(.horizontal, 6.5)
        .padding(.vertical, 2)
        .background(
            nightVision ? Color.black : AstroTheme.subtleSurface(nightVision: false),
            in: Capsule()
        )
        .overlay(
            Capsule()
                .stroke(
                    AstroTheme.hairline(nightVision: nightVision),
                    lineWidth: 0.5
                )
        )
    }

    private var framingTextColor: Color {
        if nightVision { return AstroTheme.redPrimary }
        switch report.framingFit {
        case .fitsFrame, .wideField: return AstroTheme.primaryText(nightVision: false)
        case .mosaic: return AstroTheme.warningColor(nightVision: false)
        case .tooSmall: return AstroTheme.tertiaryText(nightVision: false)
        }
    }
}
