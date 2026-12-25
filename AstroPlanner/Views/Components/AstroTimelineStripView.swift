import SwiftUI

/// Unified, column-synced `HOURLY FORECAST` card merging the 0–100 Astrophotography Rating bar chart
/// with the expandable Clear Sky Strip telemetry (`CLOUD`, `LOW`, `MID`, `HIGH`, `SEEING`, `TRANSP`,
/// `WIND`, `DEW Δ`) in exact 1:1 vertical column alignment above and below each `HOUR` label.
struct AstroTimelineStripView: View {
    let columns: [HourlyTimelineColumn]
    let sevenTimerAvailable: Bool
    let unitSystem: UnitSystem
    let nightVision: Bool

    @AppStorage("AstroPlanner.hourlyForecastExpanded") private var isExpanded = false
    @State private var selectedColumnID: Date?

    private let labelColumnWidth: CGFloat = 52
    private let columnWidth: CGFloat = 50
    private let barWidth: CGFloat = 24
    private let topHeadroom: CGFloat = 30
    private let barPlotHeight: CGFloat = 120
    private let barBottomPadding: CGFloat = 8
    private let yAxisLevels: [Int] = [0, 20, 40, 60, 80, 100]

    private var barSectionHeight: CGFloat {
        topHeadroom + barPlotHeight + barBottomPadding
    }

    /// Peak bar strictly restricted to imaging darkness hours (never daylight or bright twilight).
    private var peakColumn: HourlyTimelineColumn? {
        columns
            .filter(\.isImagingDark)
            .max(by: { $0.hourScore < $1.hourScore })
    }

    private var selectedColumn: HourlyTimelineColumn? {
        guard let selectedColumnID else { return nil }
        return columns.first(where: { $0.id == selectedColumnID })
    }

    private var hasCloudModelDisagreement: Bool {
        columns.contains { $0.point.hasCloudModelDisagreement }
    }

    private var nonDarkBarColor: Color {
        nightVision
            ? AstroTheme.redGridline.opacity(0.42)
            : AstroTheme.subtleSteel.opacity(0.30)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerRow

            if let selected = selectedColumn {
                selectedColumnBanner(selected)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if columns.isEmpty {
                Text("No hourly forecast data available.")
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
                            ForEach(columns) { column in
                                let isPeak = peakColumn?.id == column.id
                                let isSelected = selectedColumnID == column.id
                                hourColumn(column, isPeak: isPeak, isSelected: isSelected)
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

                    if hasCloudModelDisagreement {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.circle")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(AstroTheme.warningColor(nightVision: nightVision))
                            Text("Models disagree on upcoming cloud cover")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                            Spacer()
                        }
                    }

                    if isExpanded {
                        HStack(spacing: 4) {
                            Image(systemName: "drop.fill")
                                .font(.system(size: 8))
                                .foregroundStyle(AstroTheme.warningColor(nightVision: nightVision))
                            Text("Dew warning ≤\(unitSystem == .metric ? "2°C" : "3.6°F") · Wind in \(unitSystem.windUnit)")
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
        .onChange(of: columns) { _, newColumns in
            if let id = selectedColumnID, !newColumns.contains(where: { $0.id == id }) {
                selectedColumnID = nil
            }
        }
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1.5) {
                Text("HOURLY FORECAST")
                    .font(.caption2.weight(.semibold))
                    .tracking(1.0)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
                    .lineLimit(1)

                Text(sevenTimerAvailable ? "Open-Meteo · 7Timer!" : "Open-Meteo")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if let peak = peakColumn {
                peakTrailingBadge(peak)
            } else if !columns.isEmpty {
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
            .accessibilityLabel(isExpanded ? "Hide detailed hourly metrics" : "Show detailed hourly metrics")
        }
    }

    private func peakTrailingBadge(_ peak: HourlyTimelineColumn) -> some View {
        let tier = SkyConditionTier.from(score: peak.hourScore)
        let fillColor = AstroTheme.tierColor(tier, nightVision: nightVision)
        let fgColor = AstroTheme.tierBadgeForeground(tier, nightVision: nightVision)

        return Text("Peak \(peak.hourLabel) · \(peak.hourScore) \(tier.rawValue)")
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

    private func selectedColumnBanner(_ column: HourlyTimelineColumn) -> some View {
        let pt = column.point
        let tier = SkyConditionTier.from(score: column.hourScore)
        let cloudPct = Int(pt.cloudCoverTotal.rounded())
        let windStr = "\(unitSystem.formatWind(pt.windSpeedKph)) \(unitSystem.windUnit)"
        let dewStr = unitSystem.formatTempDelta(pt.dewSpreadC)

        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Text(column.dayMarker == "NOW" ? "Now · \(column.hourLabel)" : column.hourLabel)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nightVision))
                    if column.isImagingDark {
                        Text("· \(column.hourScore)/100 \(tier.rawValue)")
                            .font(.system(size: 10, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.tierColor(tier, nightVision: nightVision))
                    } else {
                        Text("· \(column.solarPhase.rawValue)")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                    }
                }

                let disagreementSuffix = pt.hasCloudModelDisagreement ? " · Models disagree" : ""
                Text("Cloud \(cloudPct)% · Wind \(windStr) · Dew Δ \(dewStr)\(disagreementSuffix)")
                    .font(.system(size: 9.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }

            Spacer(minLength: 4)

            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    selectedColumnID = nil
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Clear selected hour")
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

            rowLabel("HOUR", height: 34)

            if isExpanded {
                VStack(alignment: .leading, spacing: 0) {
                    InstrumentDivider(nightVision: nightVision)
                    rowLabel("CLOUD", height: 32)
                    rowLabel("LOW", height: 22)
                    rowLabel("MID", height: 22)
                    rowLabel("HIGH", height: 22)
                    InstrumentDivider(nightVision: nightVision)
                    rowLabel("SEEING", height: 28)
                    rowLabel("TRANSP", height: 28)
                    InstrumentDivider(nightVision: nightVision)
                    rowLabel("WIND", height: 30)
                    rowLabel("DEW Δ", height: 26)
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

    // MARK: - Single Synchronized Hourly Column

    private func hourColumn(
        _ column: HourlyTimelineColumn,
        isPeak: Bool,
        isSelected: Bool
    ) -> some View {
        let point = column.point
        let solarPhase = column.solarPhase
        let isImagingDark = column.isImagingDark
        let hourScore = column.hourScore
        let hasSelection = selectedColumnID != nil

        return VStack(spacing: 0) {
            // 1. Astro Rating Bar aligned directly above its HOUR label
            barCell(
                score: hourScore,
                isImagingDark: isImagingDark,
                solarPhase: solarPhase,
                isPeak: isPeak,
                isSelected: isSelected,
                hasSelection: hasSelection
            )
            .frame(width: columnWidth, height: barSectionHeight)

            InstrumentDivider(nightVision: nightVision)

            // 2. HOUR label row (NOW / weekday tag + 12h time + astro-darkness underline)
            VStack(spacing: 2) {
                Text(column.dayMarker ?? " ")
                    .font(.system(size: 7.5, weight: .bold))
                    .tracking(0.4)
                    .foregroundStyle(
                        column.dayMarker == "NOW"
                            ? AstroTheme.accent(nightVision: nightVision)
                            : AstroTheme.tertiaryText(nightVision: nightVision)
                    )
                    .lineLimit(1)
                    .frame(height: 9)
                Text(column.hourLabel)
                    .font(.system(size: 10, weight: (isImagingDark || isSelected) ? .bold : .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .foregroundStyle(
                        (isImagingDark || isSelected)
                            ? AstroTheme.primaryText(nightVision: nightVision)
                            : AstroTheme.tertiaryText(nightVision: nightVision)
                    )
                Capsule()
                    .fill(isImagingDark ? AnyShapeStyle(AstroTheme.auroraGradient(nightVision: nightVision)) : AnyShapeStyle(Color.clear))
                    .frame(width: 22, height: 2.0)
            }
            .frame(width: columnWidth, height: 34)

            // 3. Expandable Detailed Telemetry (aligned 1:1 beneath each bar & HOUR)
            if isExpanded {
                VStack(spacing: 0) {
                    InstrumentDivider(nightVision: nightVision)

                    totalCloudMetric(point.cloudCoverTotal)
                        .frame(width: columnWidth, height: 32)

                    cloudLayerMetric(point.cloudCoverLow)
                        .frame(width: columnWidth, height: 22)
                    cloudLayerMetric(point.cloudCoverMid)
                        .frame(width: columnWidth, height: 22)
                    cloudLayerMetric(point.cloudCoverHigh)
                        .frame(width: columnWidth, height: 22)

                    InstrumentDivider(nightVision: nightVision)

                    indexMetric(point.seeingIndex)
                        .frame(width: columnWidth, height: 28)
                    indexMetric(point.transparencyIndex)
                        .frame(width: columnWidth, height: 28)

                    InstrumentDivider(nightVision: nightVision)

                    windMetric(point)
                        .frame(width: columnWidth, height: 30)

                    dewMetric(point)
                        .frame(width: columnWidth, height: 26)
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
                selectedColumnID = (selectedColumnID == column.id) ? nil : column.id
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(
            isImagingDark
                ? "\(column.hourLabel), score \(hourScore), \(SkyConditionTier.from(score: hourScore).rawValue)"
                : "\(column.hourLabel), \(solarPhase.rawValue)"
        )
    }

    // MARK: - Rating Bar Cell

    private func barCell(
        score: Int,
        isImagingDark: Bool,
        solarPhase: SolarDarknessPhase,
        isPeak: Bool,
        isSelected: Bool,
        hasSelection: Bool
    ) -> some View {
        let clampedScore = max(0, min(100, score))
        let tier = SkyConditionTier.from(score: clampedScore)
        let barColor = isImagingDark
            ? AstroTheme.tierColor(tier, nightVision: nightVision)
            : nonDarkBarColor
        let barOpacity: Double = {
            if hasSelection {
                if isSelected { return isImagingDark ? 1.0 : 0.78 }
                return isImagingDark ? 0.40 : 0.22
            }
            return isImagingDark ? 1.0 : 0.55
        }()
        let computedBarHeight: CGFloat = isImagingDark
            ? max(6, barPlotHeight * CGFloat(clampedScore) / 100.0)
            : 12

        return VStack(spacing: 0) {
            Spacer(minLength: 0)

            if isImagingDark {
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
                Text(solarPhase == .daylight ? "Day" : "Twil")
                    .font(.system(size: 8, weight: .medium))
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

    // MARK: - Expanded Telemetry Cells

    private func totalCloudMetric(_ percent: Double) -> some View {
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
                    .frame(width: 32, height: 4)
                Capsule()
                    .fill(color)
                    .frame(width: 32 * fillFraction, height: 4)
            }
        }
    }

    private func cloudLayerMetric(_ percent: Double) -> some View {
        let clamped = max(0, min(100, percent))
        let color = AstroTheme.cloudIndicatorColor(clamped, nightVision: nightVision)

        return HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
            Text("\(Int(clamped.rounded()))")
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(
                    clamped >= 50
                        ? AstroTheme.primaryText(nightVision: nightVision)
                        : AstroTheme.secondaryText(nightVision: nightVision)
                )
        }
    }

    private func indexMetric(_ index: Int?) -> some View {
        let color = AstroTheme.indexIndicatorColor(index, nightVision: nightVision)

        return VStack(spacing: 3) {
            Text(index.map { "\($0)/5" } ?? "—")
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(
                    index == nil
                        ? AstroTheme.tertiaryText(nightVision: nightVision)
                        : (nightVision ? color : AstroTheme.primaryText(nightVision: false))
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

    private func windMetric(_ point: HourlyWeatherPoint) -> some View {
        let speed = unitSystem.formatWind(point.windSpeedKph)
        let gust = unitSystem.formatWind(point.windGustsKph)
        let dotColor = AstroTheme.windIndicatorColor(point.windSpeedKph, nightVision: nightVision)

        return VStack(spacing: 1) {
            HStack(spacing: 3) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 4.5, height: 4.5)
                Text(speed)
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.primaryText(nightVision: nightVision))
            }
            Text("g\(gust)")
                .font(.system(size: 8.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
        }
    }

    private func dewMetric(_ point: HourlyWeatherPoint) -> some View {
        let spreadText = unitSystem.formatTempDelta(point.dewSpreadC)
        let valueColor = AstroTheme.dewIndicatorColor(point.dewSpreadC, nightVision: nightVision)

        return HStack(spacing: 2.5) {
            if point.hasDewWarning {
                Image(systemName: "drop.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(AstroTheme.warningColor(nightVision: nightVision))
            }
            Text(spreadText)
                .font(.system(size: 10, weight: point.hasDewWarning ? .semibold : .medium))
                .monospacedDigit()
                .foregroundStyle(valueColor)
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
