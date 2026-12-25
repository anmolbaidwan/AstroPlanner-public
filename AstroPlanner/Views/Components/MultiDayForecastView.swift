import SwiftUI

/// Unified, column-synced `7-DAY FORECAST` / `14-DAY FORECAST` card merging the 0–100
/// Astrophotography Rating bar chart with expandable nightly telemetry (`CLOUD`, `MOON`,
/// `SEEING`, `WIND`, `DEW Δ`, `WINDOW`) in exact 1:1 vertical column alignment above and
/// below each `DATE` label. Shares the `@AppStorage` expand/collapse toggle with Hourly.
struct MultiDayForecastView: View {
    let nights: [DailyNightForecast]
    let daysToShow: Int
    let unitSystem: UnitSystem
    let nightVision: Bool
    var timeZone: TimeZone = .current

    @AppStorage("AstroPlanner.hourlyForecastExpanded") private var isExpanded = false
    @State private var selectedNightID: Date?

    private let labelColumnWidth: CGFloat = 52
    private let columnWidth: CGFloat = 54
    private let barWidth: CGFloat = 26
    private let topHeadroom: CGFloat = 30
    private let barPlotHeight: CGFloat = 120
    private let barBottomPadding: CGFloat = 8
    private let yAxisLevels: [Int] = [0, 20, 40, 60, 80, 100]

    private var visibleNights: [DailyNightForecast] {
        Array(nights.prefix(daysToShow))
    }

    private var barSectionHeight: CGFloat {
        topHeadroom + barPlotHeight + barBottomPadding
    }

    private func hasDarkData(_ night: DailyNightForecast) -> Bool {
        night.darknessWindow != nil || night.score > 0
    }

    /// Peak night strictly restricted to nights with valid imaging darkness data.
    private var peakEntry: (index: Int, night: DailyNightForecast)? {
        visibleNights
            .enumerated()
            .filter { hasDarkData($0.element) }
            .max(by: { $0.element.score < $1.element.score })
            .map { (index: $0.offset, night: $0.element) }
    }

    private var selectedEntry: (index: Int, night: DailyNightForecast)? {
        guard let selectedNightID else { return nil }
        return visibleNights
            .enumerated()
            .first(where: { $0.element.id == selectedNightID })
            .map { (index: $0.offset, night: $0.element) }
    }

    private var nonDarkBarColor: Color {
        nightVision
            ? AstroTheme.redGridline.opacity(0.42)
            : AstroTheme.subtleSteel.opacity(0.30)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerRow

            if let selected = selectedEntry {
                selectedNightBanner(selected.night, isTonight: selected.index == 0)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if visibleNights.isEmpty {
                Text("Multi-day forecast unavailable offline. Pull to refresh when connected.")
                    .font(.footnote)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 20)
            } else {
                HStack(alignment: .top, spacing: 6) {
                    pinnedLeftLabelColumn
                        .frame(width: labelColumnWidth, alignment: .leading)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 2) {
                            ForEach(Array(visibleNights.enumerated()), id: \.element.id) { index, night in
                                let isPeak = peakEntry?.night.id == night.id
                                let isSelected = selectedNightID == night.id
                                nightColumn(
                                    night,
                                    isTonight: index == 0,
                                    isPeak: isPeak,
                                    isSelected: isSelected
                                )
                            }
                        }
                        .background(alignment: .top) {
                            barGridlinesOverlay
                        }
                    }
                }
                .clipped()

                InstrumentDivider(nightVision: nightVision)

                VStack(alignment: .leading, spacing: 6) {
                    AstroRatingLegendView(nightVision: nightVision)

                    if isExpanded {
                        let hasEstimatedSeeing = visibleNights.contains(where: \.isSeeingEstimated)
                        HStack(spacing: 4) {
                            Image(systemName: "drop.fill")
                                .font(.system(size: 8))
                                .foregroundStyle(AstroTheme.warningColor(nightVision: nightVision))
                            Text(
                                "Dew warning ≤\(unitSystem == .metric ? "2°C" : "3.6°F") · Wind in \(unitSystem.windUnit)\(hasEstimatedSeeing ? " · ~Est. seeing" : "")"
                            )
                            .font(.system(size: 9.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                            Spacer()
                        }
                        .transition(.opacity)
                    }
                }
            }
        }
        .padding(14)
        .instrumentCard(nightVision: nightVision)
        .onChange(of: visibleNights) { _, newNights in
            if let id = selectedNightID, !newNights.contains(where: { $0.id == id }) {
                selectedNightID = nil
            }
        }
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1.5) {
                Text("\(daysToShow)-DAY FORECAST")
                    .font(.caption2.weight(.semibold))
                    .tracking(1.0)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
                    .lineLimit(1)

                Text(
                    visibleNights.contains(where: \.usesNauticalFallback)
                        ? "Astro / Nautical dark (−12°) avg"
                        : "Astro dark (−18°) avg"
                )
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            if let peak = peakEntry {
                peakTrailingBadge(peak.night, isTonight: peak.index == 0)
            } else if !visibleNights.isEmpty {
                Text("No Dark Peak")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                    .lineLimit(1)
            }

            Button {
                withAnimation(.snappy(duration: 0.25, extraBounce: 0.0)) {
                    isExpanded.toggle()
                }
            } label: {
                Image(systemName: isExpanded ? "info.circle.fill" : "info.circle")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(
                        isExpanded
                            ? AstroTheme.accent(nightVision: nightVision)
                            : AstroTheme.secondaryText(nightVision: nightVision)
                    )
                    .frame(width: 26, height: 26)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "Hide detailed nightly metrics" : "Show detailed nightly metrics")
        }
    }

    private func peakTrailingBadge(_ peak: DailyNightForecast, isTonight: Bool) -> some View {
        let tier = peak.ratingTier
        let fillColor = AstroTheme.tierColor(tier, nightVision: nightVision)
        let fgColor = AstroTheme.tierBadgeForeground(tier, nightVision: nightVision)
        let dayLabel = isTonight
            ? "Tonight"
            : AstroTimeFormat.weekdayDay(peak.nightDate, timeZone: timeZone)

        return Text("Peak \(dayLabel) · \(peak.score) \(tier.rawValue)")
            .font(.system(size: 9, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(fgColor)
            .lineLimit(1)
            .minimumScaleFactor(0.78)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                nightVision ? Color.black : fillColor,
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .stroke(
                        nightVision ? AstroTheme.redBorder : Color.white.opacity(0.14),
                        lineWidth: nightVision ? 0.75 : 0.5
                    )
            )
    }

    // MARK: - Selected Column Slice Banner

    private func selectedNightBanner(_ night: DailyNightForecast, isTonight: Bool) -> some View {
        let validDark = hasDarkData(night)
        let tier = night.ratingTier
        let dayHeading = isTonight
            ? "Tonight · \(AstroTimeFormat.shortDate(night.nightDate, timeZone: timeZone))"
            : "\(AstroTimeFormat.weekday(night.nightDate, timeZone: timeZone)) · \(AstroTimeFormat.shortDate(night.nightDate, timeZone: timeZone))"
        let cloudPct = Int(night.cloudCoverPercent.rounded())
        let windStr = "\(unitSystem.formatWind(night.avgWindKph)) \(unitSystem.windUnit)"

        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Text(dayHeading)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nightVision))
                    if validDark {
                        Text("· \(night.score)/100 \(tier.rawValue)")
                            .font(.system(size: 10, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.tierColor(tier, nightVision: nightVision))
                    } else {
                        Text("· No Dark Window")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                    }
                }

                Text("Cloud \(cloudPct)% · Moon \(night.moonIlluminationPercent)% · Wind \(windStr)")
                    .font(.system(size: 9.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
                    .lineLimit(1)

                if let window = night.darknessWindow {
                    Text(
                        "Dark window \(AstroTimeFormat.timeRange(window, timeZone: timeZone))\(night.usesNauticalFallback ? " (−12°)" : "")"
                    )
                    .font(.system(size: 9.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                    .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    selectedNightID = nil
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Clear selected night")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            nightVision ? Color.black : AstroTheme.subtleSurface(nightVision: false),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(AstroTheme.hairline(nightVision: nightVision), lineWidth: 0.5)
        )
    }

    // MARK: - Pinned Left Column (Y-Axis + Metric Row Labels)

    private var pinnedLeftLabelColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Exact Y-axis ticks (0, 20, 40, 60, 80, 100) aligned with horizontal dashed gridlines
            ZStack(alignment: .topLeading) {
                Color.clear
                    .frame(height: barSectionHeight)

                ForEach(yAxisLevels, id: \.self) { level in
                    let y = topHeadroom + barPlotHeight * (1.0 - CGFloat(level) / 100.0)
                    yAxisTickLabel("\(level)", yOffset: y)
                }
            }
            .frame(height: barSectionHeight)

            InstrumentDivider(nightVision: nightVision)

            rowLabel("DATE", height: 34)

            if isExpanded {
                VStack(alignment: .leading, spacing: 0) {
                    InstrumentDivider(nightVision: nightVision)
                    rowLabel("CLOUD", height: 32)
                    rowLabel("MOON", height: 34)
                    InstrumentDivider(nightVision: nightVision)
                    rowLabel("SEEING", height: 28)
                    InstrumentDivider(nightVision: nightVision)
                    rowLabel("WIND", height: 26)
                    rowLabel("DEW Δ", height: 26)
                    InstrumentDivider(nightVision: nightVision)
                    rowLabel("WINDOW", height: 30)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func yAxisTickLabel(_ text: String, yOffset: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 8.5, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
            .frame(height: 12, alignment: .leading)
            .offset(y: yOffset - 6)
    }

    private var barGridlinesOverlay: some View {
        ZStack(alignment: .top) {
            ForEach(yAxisLevels, id: \.self) { level in
                let y = topHeadroom + (barPlotHeight * (1.0 - CGFloat(level) / 100.0))
                Path { path in
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: 10000, y: y))
                }
                .stroke(
                    AstroTheme.gridline(nightVision: nightVision).opacity(level == 0 ? 0.9 : 0.65),
                    style: StrokeStyle(lineWidth: 0.45, dash: level == 0 ? [] : [2, 3])
                )
            }
        }
        .frame(height: barSectionHeight)
        .clipped()
        .allowsHitTesting(false)
    }

    // MARK: - Single Synchronized Nightly Column

    private func nightColumn(
        _ night: DailyNightForecast,
        isTonight: Bool,
        isPeak: Bool,
        isSelected: Bool
    ) -> some View {
        let validDark = hasDarkData(night)
        let hasSelection = selectedNightID != nil
        let dateLabel = AstroTimeFormat.weekdayDay(night.nightDate, timeZone: timeZone)

        return VStack(spacing: 0) {
            // 1. Astro Rating Bar aligned directly above its DATE label
            barCell(
                score: night.score,
                hasValidDark: validDark,
                isPeak: isPeak,
                isSelected: isSelected,
                hasSelection: hasSelection
            )
            .frame(width: columnWidth, height: barSectionHeight)

            InstrumentDivider(nightVision: nightVision)

            // 2. DATE label row (TONIGHT / −12° micro tag + compact weekday/day + darkness indicator)
            VStack(spacing: 2) {
                Text(isTonight ? "TONIGHT" : (night.usesNauticalFallback ? "−12°" : " "))
                    .font(.system(size: 7.5, weight: .bold))
                    .tracking(0.4)
                    .foregroundStyle(
                        isTonight
                            ? AstroTheme.accent(nightVision: nightVision)
                            : AstroTheme.warningColor(nightVision: nightVision)
                    )
                    .lineLimit(1)
                    .frame(height: 9)

                Text(dateLabel)
                    .font(.system(size: 10, weight: (validDark || isSelected) ? .bold : .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)
                    .foregroundStyle(
                        (validDark || isSelected)
                            ? AstroTheme.primaryText(nightVision: nightVision)
                            : AstroTheme.tertiaryText(nightVision: nightVision)
                    )

                Capsule()
                    .fill(
                        validDark
                            ? AnyShapeStyle(AstroTheme.auroraGradient(nightVision: nightVision))
                            : AnyShapeStyle(Color.clear)
                    )
                    .frame(width: 24, height: 2.0)
            }
            .frame(width: columnWidth, height: 34)

            // 3. Expandable Detailed Nightly Telemetry (aligned 1:1 beneath each bar & DATE)
            if isExpanded {
                VStack(spacing: 0) {
                    InstrumentDivider(nightVision: nightVision)

                    cloudMetric(night.cloudCoverPercent)
                        .frame(width: columnWidth, height: 32)

                    moonMetric(night)
                        .frame(width: columnWidth, height: 34)

                    InstrumentDivider(nightVision: nightVision)

                    seeingMetric(night)
                        .frame(width: columnWidth, height: 28)

                    InstrumentDivider(nightVision: nightVision)

                    windMetric(night)
                        .frame(width: columnWidth, height: 26)

                    dewMetric(night)
                        .frame(width: columnWidth, height: 26)

                    InstrumentDivider(nightVision: nightVision)

                    windowMetric(night)
                        .frame(width: columnWidth, height: 30)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        nightVision
                            ? AstroTheme.redBorder.opacity(0.45)
                            : AstroTheme.instrumentCyan.opacity(0.11)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(
                                nightVision
                                    ? AstroTheme.redPrimary.opacity(0.65)
                                    : AstroTheme.instrumentCyan.opacity(0.38),
                                lineWidth: 0.75
                            )
                    )
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeOut(duration: 0.16)) {
                selectedNightID = (selectedNightID == night.id) ? nil : night.id
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(
            validDark
                ? "\(isTonight ? "Tonight, " : "")\(dateLabel), score \(night.score), \(night.ratingTier.rawValue)"
                : "\(isTonight ? "Tonight, " : "")\(dateLabel), no dark window"
        )
    }

    // MARK: - Rating Bar Cell

    private func barCell(
        score: Int,
        hasValidDark: Bool,
        isPeak: Bool,
        isSelected: Bool,
        hasSelection: Bool
    ) -> some View {
        let clampedScore = max(0, min(100, score))
        let tier = SkyConditionTier.from(score: clampedScore)
        let barColor = hasValidDark
            ? AstroTheme.tierColor(tier, nightVision: nightVision)
            : nonDarkBarColor
        let barOpacity: Double = {
            if hasSelection {
                if isSelected { return hasValidDark ? 1.0 : 0.78 }
                return hasValidDark ? 0.40 : 0.22
            }
            return hasValidDark ? 1.0 : 0.55
        }()
        let computedBarHeight: CGFloat = hasValidDark
            ? max(6, barPlotHeight * CGFloat(clampedScore) / 100.0)
            : 12

        return VStack(spacing: 0) {
            Spacer(minLength: 0)

            if hasValidDark {
                VStack(spacing: 2) {
                    if isPeak {
                        Circle()
                            .fill(nightVision ? AstroTheme.redPrimary : AstroTheme.coolOffWhite)
                            .frame(width: 4, height: 4)
                    }
                    Text("\(clampedScore)")
                        .font(.system(size: 9, weight: (isPeak || isSelected) ? .bold : .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(
                            (isPeak || isSelected)
                                ? AstroTheme.primaryText(nightVision: nightVision)
                                : AstroTheme.secondaryText(nightVision: nightVision)
                        )
                        .lineLimit(1)
                }
                .padding(.bottom, 3)

                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(barColor)
                    .opacity(barOpacity)
                    .overlay {
                        if isPeak {
                            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                .stroke(
                                    nightVision
                                        ? AstroTheme.redPrimary
                                        : Color.white.opacity(0.65),
                                    lineWidth: 1.0
                                )
                        }
                    }
                    .frame(width: barWidth, height: computedBarHeight)
            } else {
                Text("No Dark")
                    .font(.system(size: 7.5, weight: .medium))
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                    .lineLimit(1)
                    .padding(.bottom, 3)

                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .fill(barColor)
                    .opacity(barOpacity)
                    .overlay(
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .stroke(AstroTheme.hairline(nightVision: nightVision), lineWidth: 0.5)
                    )
                    .frame(width: barWidth, height: computedBarHeight)
            }
        }
        .padding(.bottom, barBottomPadding)
    }

    // MARK: - Expanded Nightly Telemetry Cells

    private func cloudMetric(_ percent: Double) -> some View {
        let clamped = max(0, min(100, percent))
        let fillFraction = max(0.08, clamped / 100.0)
        let color = AstroTheme.cloudIndicatorColor(clamped, nightVision: nightVision)

        return VStack(spacing: 4) {
            Text("\(Int(clamped.rounded()))%")
                .font(.system(size: 10.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(
                    clamped < 25
                        ? AstroTheme.primaryText(nightVision: nightVision)
                        : AstroTheme.secondaryText(nightVision: nightVision)
                )

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(AstroTheme.barTrack(nightVision: nightVision))
                    .frame(width: 34, height: 4)
                Capsule()
                    .fill(color)
                    .frame(width: 34 * fillFraction, height: 4)
            }
        }
    }

    private func moonMetric(_ night: DailyNightForecast) -> some View {
        VStack(spacing: 2) {
            Image(systemName: night.moonSystemImage)
                .font(.system(size: 11.5))
                .foregroundStyle(AstroTheme.moonColor(nightVision: nightVision))
            Text("\(night.moonIlluminationPercent)%")
                .font(.system(size: 9.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
        }
    }

    private func seeingMetric(_ night: DailyNightForecast) -> some View {
        let index = night.peakSeeingIndex
        let color = AstroTheme.indexIndicatorColor(index, nightVision: nightVision)
        let labelText = (index != nil && night.isSeeingEstimated)
            ? "~\(night.peakSeeingLabel)"
            : night.peakSeeingLabel

        return VStack(spacing: 3) {
            Text(labelText)
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(
                    index == nil
                        ? AstroTheme.tertiaryText(nightVision: nightVision)
                        : (nightVision
                            ? color
                            : (night.isSeeingEstimated
                                ? AstroTheme.secondaryText(nightVision: false)
                                : AstroTheme.primaryText(nightVision: false)))
                )

            HStack(spacing: 2) {
                ForEach(1...5, id: \.self) { step in
                    let active = (index ?? 0) >= step
                    Circle()
                        .fill(active ? color : AstroTheme.barTrack(nightVision: nightVision))
                        .frame(width: 4, height: 4)
                }
            }
        }
    }

    private func windMetric(_ night: DailyNightForecast) -> some View {
        let speed = unitSystem.formatWind(night.avgWindKph)
        let dotColor = AstroTheme.windIndicatorColor(night.avgWindKph, nightVision: nightVision)

        return HStack(spacing: 3) {
            Circle()
                .fill(dotColor)
                .frame(width: 4.5, height: 4.5)
            Text(speed)
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(AstroTheme.primaryText(nightVision: nightVision))
        }
    }

    private func dewMetric(_ night: DailyNightForecast) -> some View {
        let spreadText = unitSystem.formatTempDelta(night.minDewSpreadC)
        let valueColor = AstroTheme.dewIndicatorColor(night.minDewSpreadC, nightVision: nightVision)

        return HStack(spacing: 2.5) {
            if night.hasDewRisk {
                Image(systemName: "drop.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(AstroTheme.warningColor(nightVision: nightVision))
            }
            Text(spreadText)
                .font(.system(size: 10, weight: night.hasDewRisk ? .semibold : .medium))
                .monospacedDigit()
                .foregroundStyle(valueColor)
        }
    }

    private func windowMetric(_ night: DailyNightForecast) -> some View {
        Group {
            if let window = night.darknessWindow {
                VStack(spacing: 1) {
                    Text(AstroTimeFormat.hour(window.start, timeZone: timeZone))
                        .font(.system(size: 9, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nightVision))
                        .lineLimit(1)
                    Text(AstroTimeFormat.hour(window.end, timeZone: timeZone))
                        .font(.system(size: 8.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                        .lineLimit(1)
                }
            } else {
                Text("—")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
            }
        }
    }

    // MARK: - Helpers

    private func rowLabel(_ text: String, height: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .tracking(0.5)
            .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
            .frame(height: height, alignment: .leading)
    }
}
