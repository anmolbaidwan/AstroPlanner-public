import Charts
import SwiftUI

/// Tab 1 — Flagship 16:9 Apple TV edition of the mobile Tonight dashboard.
/// Combines Hero Night Rating ring, 5 Factor Score tiles, Darkness & Moon timeline,
/// dual-encoded Hourly Imaging Forecast chart, and a focusable Live Aurora bridge card.
struct TonightTVView: View {
    let locationStore: TVLocationStore
    let viewModel: MissionControlViewModel
    let onOpenAuroraTab: () -> Void
    let onOpenSevenDayTab: () -> Void
    let onOpenSitesTab: () -> Void

    private struct HourlyChartSlot: Identifiable {
        let index: Int
        let key: String
        let sample: TVNightHourlySample
        var id: String { key }
    }

    var body: some View {
        let nv = locationStore.nightVisionEnabled

        TVScreenContainer(nightVision: nv, showHeroVignette: true) {
            if let location = locationStore.selectedLocation {
                let tz = viewModel.siteTimeZone(for: location)

                headerBar(location: location, timeZone: tz, nightVision: nv)

                if let banner = viewModel.stormBanner {
                    TVStormBannerCard(banner: banner, nightVision: nv, action: onOpenAuroraTab)
                }

                heroRatingCard(location: location, timeZone: tz, nightVision: nv)

                factorScoreRow(nightVision: nv)

                darknessAndMoonCard(timeZone: tz, nightVision: nv)

                hourlyForecastCard(timeZone: tz, nightVision: nv)

                compactAuroraCard(timeZone: tz, nightVision: nv)
            } else {
                emptyHomeHeader(nightVision: nv)

                TVEmptySitePromptView(
                    title: "Choose Your Observing Site",
                    message: "Search for any city, dark-sky park, or observatory to unlock tonight’s imaging forecast, clear windows, and local aurora visibility.",
                    nightVision: nv,
                    onOpenSites: onOpenSitesTab
                )

                if viewModel.spaceWeather != nil {
                    compactAuroraCard(timeZone: .current, nightVision: nv)
                }
            }
        }
    }

    // MARK: - Header Bar

    private func emptyHomeHeader(nightVision nv: Bool) -> some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("TONIGHT")
                    .font(.system(size: 16, weight: .bold))
                    .tracking(2.0)
                    .foregroundStyle(AstroTheme.accent(nightVision: nv))
                Text("AstroPlanner")
                    .font(.system(size: 38, weight: .bold))
                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
            }

            Spacer()

            Button(action: onOpenAuroraTab) {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 18, weight: .bold))
                    Text("Live Aurora")
                        .font(.system(size: 18, weight: .bold))
                }
            }
            .buttonStyle(TVPillButtonStyle(nightVision: nv, isSelected: false, horizontalPadding: 22, verticalPadding: 11))
        }
    }

    private func headerBar(
        location: ObservingLocation,
        timeZone: TimeZone,
        nightVision nv: Bool
    ) -> some View {
        HStack(alignment: .center, spacing: 18) {
            Button(action: onOpenSitesTab) {
                HStack(spacing: 14) {
                    Image(systemName: "mappin.circle.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(AstroTheme.accent(nightVision: nv))

                    Text(location.name)
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                        .lineLimit(1)

                    TVBortleBadge(
                        bortleClass: location.bortleClass,
                        sqm: BortleEstimator.sqmEstimate(for: location.bortleClass),
                        nightVision: nv
                    )

                    Image(systemName: "chevron.down")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
            }
            .buttonStyle(TVFocusCardButtonStyle(nightVision: nv, cornerRadius: 16, focusScale: 1.02))

            Spacer(minLength: 16)

            if let night = viewModel.activeNight {
                Text(night.statusLabel(timeZone: timeZone))
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                    .lineLimit(1)
            }

            if viewModel.isRefreshing {
                ProgressView()
                    .tint(AstroTheme.accent(nightVision: nv))
            }

            if let updated = viewModel.lastWeatherUpdatedAt ?? viewModel.lastSpaceWeatherUpdatedAt {
                Text("Updated \(AstroTimeFormat.time(updated, timeZone: timeZone))")
                    .font(.system(size: 17, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                    .lineLimit(1)
            }
        }
        .focusSection()
    }

    // MARK: - Hero Night Rating Glass Card

    private func heroRatingCard(
        location: ObservingLocation,
        timeZone: TimeZone,
        nightVision nv: Bool
    ) -> some View {
        let summary = viewModel.nightSummary
        let tier = summary?.ratingTier ?? .average
        let tierColor = AstroTheme.tierColor(tier, nightVision: nv)
        let canonicalMoon = viewModel.tonightMoonIllumination ?? viewModel.moon?.illumination ?? 0
        let canonicalMoonPct = viewModel.tonightMoonIlluminationPercent ?? 0

        return HStack(alignment: .center, spacing: 36) {
            // Circular 0-100 Rating Ring
            TVScoreRingView(
                score: summary?.score,
                nightVision: nv,
                diameter: 184,
                lineWidth: 15
            )

            // Rating Tier, Rationale & Clear Windows
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Text("TONIGHT’S IMAGING FORECAST")
                        .font(.system(size: 15, weight: .bold))
                        .tracking(1.6)
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))

                    if let summary {
                        TVRatingBadge(score: summary.score, nightVision: nv)

                        if summary.usesNauticalFallback {
                            Text("NAUTICAL −12°")
                                .font(.system(size: 13, weight: .bold))
                                .tracking(0.6)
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
                }

                if let summary {
                    Text(summary.rationale)
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                } else if viewModel.isRefreshing {
                    Text("Fetching tonight’s cloud, seeing, and transparency forecast…")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                } else {
                    Text("Forecast currently unavailable. Open Sites to refresh.")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                }

                HStack(spacing: 20) {
                    heroTimingPill(
                        icon: "sparkles.rectangle.stack",
                        label: "BEST CLEAR WINDOW",
                        value: summary?.bestWindow.map { AstroTimeFormat.timeRange($0, timeZone: timeZone) } ?? "No sustained clear window",
                        accent: summary?.bestWindow != nil ? tierColor : AstroTheme.tertiaryText(nightVision: nv),
                        nightVision: nv
                    )

                    if let peakTime = summary?.peakTime, let peakScore = summary?.peakScore {
                        heroTimingPill(
                            icon: "clock.badge.checkmark",
                            label: "PEAK DARK HOUR",
                            value: "\(AstroTimeFormat.time(peakTime, timeZone: timeZone)) · \(peakScore)/100",
                            accent: AstroTheme.scoreColor(for: peakScore, nightVision: nv),
                            nightVision: nv
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Vertical Hairline Divider
            Rectangle()
                .fill(AstroTheme.gridline(nightVision: nv))
                .frame(width: 1, height: 150)

            // Consistent Tonight Moon Readout
            VStack(alignment: .center, spacing: 10) {
                TVMoonPhaseGraphicView(
                    illumination: canonicalMoon,
                    isWaxing: viewModel.moon?.isWaxing ?? true,
                    phaseName: viewModel.moon?.phaseName ?? "Moon",
                    nightVision: nv,
                    diameter: 96
                )

                Text("\(canonicalMoonPct)%")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))

                Text(viewModel.moon?.phaseName ?? "Lunar Phase")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                    .lineLimit(1)

                let moonlessText = viewModel.moonlessDarkHours >= 0.25
                    ? String(format: "%.1fh moonless dark", viewModel.moonlessDarkHours)
                    : "Moon above horizon"
                Text(moonlessText)
                    .font(.system(size: 14, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                    .lineLimit(1)
            }
            .frame(width: 210)
        }
        .padding(.horizontal, 34)
        .padding(.vertical, 30)
        .background {
            if !nv, summary != nil {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(
                        RadialGradient(
                            colors: [
                                tierColor.opacity(0.16),
                                tierColor.opacity(0.04),
                                Color.clear
                            ],
                            center: UnitPoint(x: 0.14, y: 0.5),
                            startRadius: 20,
                            endRadius: 420
                        )
                    )
            }
        }
        .instrumentCard(nightVision: nv, cornerRadius: 24)
    }

    private func heroTimingPill(
        icon: String,
        label: String,
        value: String,
        accent: Color,
        nightVision nv: Bool
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(accent)

            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 12, weight: .bold))
                    .tracking(0.9)
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                Text(value)
                    .font(.system(size: 19, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(
            nv ? Color.black : AstroTheme.graphiteElevated.opacity(0.70),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.85)
        )
    }

    // MARK: - 5 Factor Score Cards

    private func factorScoreRow(nightVision nv: Bool) -> some View {
        let summary = viewModel.nightSummary
        let unit = locationStore.unitSystem
        let canonicalMoonPct = viewModel.tonightMoonIlluminationPercent

        let factors = summary?.factorScores ?? [
            .init(id: "cloud", title: "CLOUD", score: 0, displayValue: "—"),
            .init(id: "seeing", title: "SEEING", score: 0, displayValue: "—"),
            .init(id: "transp", title: "TRANSP", score: 0, displayValue: "—"),
            .init(id: "wind", title: "WIND", score: 0, displayValue: "—"),
            .init(id: "moon", title: "MOON", score: 0, displayValue: canonicalMoonPct.map { "\($0)%" } ?? "—")
        ]

        return HStack(spacing: 18) {
            ForEach(factors) { factor in
                let formattedValue = factorDisplayValue(
                    for: factor,
                    summary: summary,
                    unit: unit,
                    canonicalMoonPct: canonicalMoonPct
                )
                let color: Color = summary == nil
                    ? AstroTheme.tertiaryText(nightVision: nv)
                    : AstroTheme.scoreColor(for: factor.score, nightVision: nv)

                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: factorIcon(for: factor.id))
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(color)

                        Text(factor.title)
                            .font(.system(size: 14, weight: .bold))
                            .tracking(1.1)
                            .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))

                        Spacer()

                        if summary != nil {
                            Text("\(factor.score)")
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(color)
                        }
                    }

                    Text(formattedValue)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    GeometryReader { geo in
                        let ratio = summary == nil ? 0.0 : max(0.04, min(1.0, Double(factor.score) / 100.0))
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(AstroTheme.barTrack(nightVision: nv))
                            Capsule()
                                .fill(color)
                                .frame(width: geo.size.width * ratio)
                        }
                    }
                    .frame(height: 7)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .instrumentCard(nightVision: nv, cornerRadius: 18)
            }
        }
    }

    private func factorDisplayValue(
        for factor: NightConditionsSummary.FactorScore,
        summary: NightConditionsSummary?,
        unit: UnitSystem,
        canonicalMoonPct: Int?
    ) -> String {
        switch factor.id {
        case "wind":
            guard let summary else { return "—" }
            return "\(unit.formatWind(summary.averageWindKph)) \(unit.windUnit)"
        case "transp":
            guard let summary else { return "—" }
            if let transp = summary.averageTransparency {
                return String(format: "%.1f/5", transp)
            }
            return unit.formatDistanceKm(summary.averageVisibilityKm)
        case "moon":
            return canonicalMoonPct.map { "\($0)%" } ?? factor.displayValue
        default:
            return summary == nil ? "—" : factor.displayValue
        }
    }

    private func factorIcon(for id: String) -> String {
        switch id {
        case "cloud": "cloud.fill"
        case "seeing": "aqi.medium"
        case "transp": "eye.fill"
        case "wind": "wind"
        case "moon": "moon.stars.fill"
        default: "sparkle"
        }
    }

    // MARK: - Darkness & Moon Strip

    private func darknessAndMoonCard(timeZone: TimeZone, nightVision nv: Bool) -> some View {
        let twilight = viewModel.activeNight?.twilight
        let moon = viewModel.moon
        let canonicalMoon = viewModel.tonightMoonIllumination ?? moon?.illumination ?? 0
        let canonicalMoonPct = viewModel.tonightMoonIlluminationPercent ?? 0
        let now = Date()

        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 16) {
                Text("DARKNESS & MOON")
                    .font(.system(size: 16, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))

                if let twilight {
                    Text(
                        twilight.effectiveDarknessHours > 0
                            ? String(format: "%.1fh %@", twilight.effectiveDarknessHours, twilight.darknessModeLabel)
                            : twilight.darknessModeLabel
                    )
                    .font(.system(size: 15, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.accent(nightVision: nv))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(
                        nv ? Color.black : AstroTheme.accent(nightVision: false).opacity(0.14),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().stroke(AstroTheme.accent(nightVision: nv).opacity(0.35), lineWidth: 0.8)
                    )
                }

                Spacer()

                HStack(spacing: 22) {
                    if let rise = moon?.moonrise {
                        moonEventChip(label: "MOONRISE", time: AstroTimeFormat.time(rise, timeZone: timeZone), nightVision: nv)
                    }
                    if let set = moon?.moonset {
                        moonEventChip(label: "MOONSET", time: AstroTimeFormat.time(set, timeZone: timeZone), nightVision: nv)
                    }
                    HStack(spacing: 10) {
                        TVMoonPhaseGraphicView(
                            illumination: canonicalMoon,
                            isWaxing: moon?.isWaxing ?? true,
                            phaseName: moon?.phaseName ?? "Moon",
                            nightVision: nv,
                            diameter: 34
                        )
                        Text("\(canonicalMoonPct)% · \(moon?.phaseName ?? "Moon")")
                            .font(.system(size: 17, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                    }
                }
            }

            if let twilight {
                twilightTimelineBar(twilight: twilight, now: now, timeZone: timeZone, nightVision: nv)
            } else {
                Text("Calculating sunset, twilight, and astronomical darkness…")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
        .instrumentCard(nightVision: nv, cornerRadius: 20)
    }

    private func moonEventChip(label: String, time: String, nightVision nv: Bool) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 13, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
            Text(time)
                .font(.system(size: 17, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
        }
    }

    private func twilightTimelineBar(
        twilight: TwilightSchedule,
        now: Date,
        timeZone: TimeZone,
        nightVision nv: Bool
    ) -> some View {
        let spanStart = twilight.sunset ?? twilight.nightWindow.start
        let spanEnd = max(spanStart.addingTimeInterval(3600), twilight.sunrise ?? twilight.nightWindow.end)
        let totalDuration = max(1.0, spanEnd.timeIntervalSince(spanStart))

        func fraction(for date: Date?) -> Double? {
            guard let date else { return nil }
            let raw = date.timeIntervalSince(spanStart) / totalDuration
            return max(0.0, min(1.0, raw))
        }

        let darkStartFrac = fraction(for: twilight.astronomicalDusk ?? twilight.nauticalDusk)
        let darkEndFrac = fraction(for: twilight.astronomicalDawn ?? twilight.nauticalDawn)
        let nauticalStartFrac = fraction(for: twilight.nauticalDusk)
        let nauticalEndFrac = fraction(for: twilight.nauticalDawn)
        let nowFrac: Double? = (now >= spanStart && now <= spanEnd) ? fraction(for: now) : nil

        let duskLabel = twilight.astronomicalDusk != nil ? "Astro Dark" : "Nautical Dark"
        let dawnLabel = twilight.astronomicalDawn != nil ? "Astro Dawn" : "Nautical Dawn"

        return VStack(spacing: 14) {
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    // Civil twilight / outer band
                    Capsule()
                        .fill(nv ? Color.black : Color(red: 0.20, green: 0.28, blue: 0.44).opacity(0.60))

                    // Nautical twilight band
                    if let ns = nauticalStartFrac, let ne = nauticalEndFrac, ne > ns {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(nv ? AstroTheme.redBorder.opacity(0.65) : Color(red: 0.13, green: 0.22, blue: 0.42).opacity(0.85))
                            .frame(width: max(8, width * (ne - ns)))
                            .offset(x: width * ns)
                    }

                    // Deep astronomical (or effective) darkness core band
                    if let ds = darkStartFrac, let de = darkEndFrac, de > ds {
                        let darkWidth = max(10, width * (de - ds))
                        let darkFill: LinearGradient = nv
                            ? LinearGradient(
                                colors: [AstroTheme.redPrimary.opacity(0.28), AstroTheme.redPrimary.opacity(0.28)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            : LinearGradient(
                                colors: [
                                    Color(red: 0.06, green: 0.11, blue: 0.24),
                                    AstroTheme.instrumentCyan.opacity(0.35),
                                    Color(red: 0.06, green: 0.11, blue: 0.24)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )

                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(darkFill)
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .stroke(AstroTheme.accent(nightVision: nv).opacity(0.65), lineWidth: 1.2)
                            )
                            .frame(width: darkWidth)
                            .offset(x: width * ds)
                    }

                    // Hairline frame
                    Capsule()
                        .stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 1)

                    // Live NOW pin when inside evening-to-morning window
                    if let nowFrac {
                        let pinX = max(14, min(width - 14, width * nowFrac))
                        VStack(spacing: 3) {
                            Text("NOW")
                                .font(.system(size: 11, weight: .heavy))
                                .tracking(0.8)
                                .foregroundStyle(nv ? AstroTheme.redPrimary : Color.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(
                                    nv ? Color.black : AstroTheme.accent(nightVision: false),
                                    in: Capsule()
                                )
                                .overlay(Capsule().stroke(AstroTheme.accent(nightVision: nv), lineWidth: nv ? 1.2 : 0))

                            Rectangle()
                                .fill(AstroTheme.accent(nightVision: nv))
                                .frame(width: 2.5, height: 22)
                        }
                        .position(x: pinX, y: 12)
                    }
                }
            }
            .frame(height: 24)
            .padding(.top, nowFrac != nil ? 12 : 0)

            HStack {
                twilightMilestone(
                    label: "SUNSET",
                    time: twilight.sunset.map { AstroTimeFormat.time($0, timeZone: timeZone) } ?? "—",
                    alignment: .leading,
                    nightVision: nv
                )
                Spacer()
                twilightMilestone(
                    label: duskLabel.uppercased(),
                    time: (twilight.astronomicalDusk ?? twilight.nauticalDusk).map { AstroTimeFormat.time($0, timeZone: timeZone) } ?? "—",
                    alignment: .center,
                    highlight: true,
                    nightVision: nv
                )
                Spacer()
                twilightMilestone(
                    label: dawnLabel.uppercased(),
                    time: (twilight.astronomicalDawn ?? twilight.nauticalDawn).map { AstroTimeFormat.time($0, timeZone: timeZone) } ?? "—",
                    alignment: .center,
                    highlight: true,
                    nightVision: nv
                )
                Spacer()
                twilightMilestone(
                    label: "SUNRISE",
                    time: twilight.sunrise.map { AstroTimeFormat.time($0, timeZone: timeZone) } ?? "—",
                    alignment: .trailing,
                    nightVision: nv
                )
            }
        }
    }

    private func twilightMilestone(
        label: String,
        time: String,
        alignment: HorizontalAlignment,
        highlight: Bool = false,
        nightVision nv: Bool
    ) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(label)
                .font(.system(size: 12, weight: .bold))
                .tracking(0.9)
                .foregroundStyle(highlight ? AstroTheme.accent(nightVision: nv) : AstroTheme.tertiaryText(nightVision: nv))
            Text(time)
                .font(.system(size: 19, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
        }
    }

    // MARK: - Hourly Imaging Forecast (Swift Charts)

    private func hourlyForecastCard(timeZone: TimeZone, nightVision nv: Bool) -> some View {
        let samples = viewModel.tonightHourlySamples
        let unit = locationStore.unitSystem
        let summary = viewModel.nightSummary
        let slots: [HourlyChartSlot] = samples.enumerated().map { idx, sample in
            HourlyChartSlot(index: idx, key: "h\(idx)", sample: sample)
        }
        let slotLookup = Dictionary(uniqueKeysWithValues: slots.map { ($0.key, $0) })
        let cloudColor = nv ? AstroTheme.redSecondary : AstroTheme.instrumentSlate

        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 18) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("HOURLY IMAGING FORECAST")
                        .font(.system(size: 16, weight: .bold))
                        .tracking(1.4)
                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))

                    HStack(spacing: 18) {
                        chartLegendPill(
                            color: AstroTheme.tierGood,
                            nightVisionColor: AstroTheme.redPrimary,
                            label: "Hourly Score (0–100)",
                            isLine: false,
                            nightVision: nv
                        )
                        chartLegendPill(
                            color: cloudColor,
                            nightVisionColor: AstroTheme.redSecondary,
                            label: "Cloud Cover (%)",
                            isLine: true,
                            nightVision: nv
                        )
                        if samples.contains(where: \.hasCloudModelDisagreement) {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.circle")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(AstroTheme.warningColor(nightVision: nv))
                                Text("Models disagree")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                            }
                        }
                    }
                }

                Spacer()

                if let summary {
                    HStack(spacing: 24) {
                        compactStat(
                            label: "AVG CLOUD",
                            value: "\(summary.averageCloudCover.safeRoundedInt())%",
                            color: AstroTheme.cloudIndicatorColor(summary.averageCloudCover, nightVision: nv),
                            nightVision: nv
                        )
                        compactStat(
                            label: "WIND",
                            value: "\(unit.formatWind(summary.averageWindKph)) \(unit.windUnit)",
                            color: AstroTheme.windIndicatorColor(summary.averageWindKph, nightVision: nv),
                            nightVision: nv
                        )
                        compactStat(
                            label: "DEW Δ",
                            value: unit.formatTempDelta(summary.minDewSpreadC),
                            color: AstroTheme.dewIndicatorColor(summary.minDewSpreadC, nightVision: nv),
                            nightVision: nv
                        )
                    }
                }

                Button(action: onOpenSevenDayTab) {
                    HStack(spacing: 8) {
                        Text("7-Day Outlook")
                            .font(.system(size: 16, weight: .bold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .bold))
                    }
                }
                .buttonStyle(TVPillButtonStyle(nightVision: nv, isSelected: false, horizontalPadding: 18, verticalPadding: 9))
            }

            if slots.isEmpty {
                Text(viewModel.isRefreshing ? "Loading hourly dark-window forecast…" : "Hourly forecast data will appear once loaded.")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                    .frame(maxWidth: .infinity, minHeight: 200)
            } else {
                Chart {
                    // Subtle Cloud Cover area + curve overlay for instant overcast vs clear readability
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
                                    cloudColor.opacity(nv ? 0.16 : 0.22),
                                    cloudColor.opacity(0.02)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }

                    // Hourly Score Bars (categorical X key guarantees crisp full-width bars on tvOS)
                    ForEach(slots) { slot in
                        let barColor = AstroTheme.scoreColor(for: slot.sample.score, nightVision: nv)
                        let visualHeight = max(Double(slot.sample.score), 5.0)
                        let isOvercastZero = slot.sample.score <= 5

                        BarMark(
                            x: .value("Hour", slot.key),
                            y: .value("Score", visualHeight),
                            width: .ratio(0.56)
                        )
                        .foregroundStyle(
                            isOvercastZero
                                ? barColor.opacity(nv ? 0.42 : 0.48)
                                : barColor.opacity(nv ? 0.90 : 0.92)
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

                    // Cloud cover crisp dashed line overlay
                    ForEach(slots) { slot in
                        LineMark(
                            x: .value("Hour", slot.key),
                            y: .value("Cloud", slot.sample.cloudCoverPercent)
                        )
                        .interpolationMethod(.catmullRom)
                        .lineStyle(StrokeStyle(lineWidth: 2.2, dash: [6, 4]))
                        .foregroundStyle(cloudColor.opacity(nv ? 0.78 : 0.85))
                    }
                }
                .chartXScale(domain: slots.map(\.key))
                .chartYScale(domain: 0...118)
                .chartPlotStyle { plot in
                    plot.padding(.leading, 8).padding(.top, 8)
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
                .frame(height: 235)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .instrumentCard(nightVision: nv, cornerRadius: 20)
        .focusSection()
    }

    private func chartLegendPill(
        color: Color,
        nightVisionColor: Color,
        label: String,
        isLine: Bool,
        nightVision nv: Bool
    ) -> some View {
        let resolved = nv ? nightVisionColor : color
        return HStack(spacing: 8) {
            if isLine {
                RoundedRectangle(cornerRadius: 2)
                    .fill(resolved)
                    .frame(width: 16, height: 3)
            } else {
                RoundedRectangle(cornerRadius: 3)
                    .fill(resolved)
                    .frame(width: 12, height: 12)
            }
            Text(label)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
        }
    }

    private func compactStat(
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
                .font(.system(size: 20, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(color)
        }
    }

    // MARK: - Compact Live Aurora Card (Navigates to Aurora Tab)

    private func compactAuroraCard(timeZone: TimeZone, nightVision nv: Bool) -> some View {
        let sw = viewModel.spaceWeather
        let kp = sw?.kpIndex ?? 0
        let status = GeomagneticActivityStatus.from(kp: kp)
        let statusColor = TVSpaceWeatherPalette.statusColor(for: status, nightVision: nv)
        let gScale = GeomagneticActivityStatus.gScale(forKp: kp)
        let local = viewModel.localAurora
        let localColor = local.map { TVSpaceWeatherPalette.localAuroraColor(for: $0, nightVision: nv) } ?? statusColor

        return Button(action: onOpenAuroraTab) {
            HStack(alignment: .center, spacing: 28) {
                // Live Kp + G-Scale
                VStack(alignment: .leading, spacing: 6) {
                    Text("LIVE AURORA & SPACE WEATHER")
                        .font(.system(size: 14, weight: .bold))
                        .tracking(1.4)
                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))

                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text(sw.map { "Kp \(SpaceWeatherSnapshot.formattedKpValue($0.kpIndex))" } ?? "Kp —")
                            .font(.system(size: 40, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(statusColor)

                        if gScale >= 1 {
                            Text("G\(gScale)")
                                .font(.system(size: 20, weight: .heavy))
                                .foregroundStyle(nv ? AstroTheme.redPrimary : Color.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 4)
                                .background(nv ? Color.black : statusColor, in: Capsule())
                                .overlay(Capsule().stroke(statusColor, lineWidth: nv ? 1.4 : 0))
                        }

                        Text(status.shortLabel)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(statusColor)
                    }
                }

                Rectangle()
                    .fill(AstroTheme.gridline(nightVision: nv))
                    .frame(width: 1, height: 64)

                // Local Visibility Verdict + 5-Segment Meter
                VStack(alignment: .leading, spacing: 8) {
                    if let local {
                        HStack(spacing: 12) {
                            Text(local.displayBadgeLabel)
                                .font(.system(size: 19, weight: .bold))
                                .foregroundStyle(localColor)

                            HStack(spacing: 5) {
                                ForEach(1...5, id: \.self) { step in
                                    let filled = !local.isBlocked && step <= local.potentialTier.rawValue
                                    Capsule()
                                        .fill(filled ? localColor : AstroTheme.barTrack(nightVision: nv))
                                        .frame(width: 24, height: 7)
                                }
                            }
                        }

                        Text(local.summaryCaption)
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                            .lineLimit(1)
                    } else {
                        Text("Global NOAA Polar Oval, L1 Solar Wind & 48h Kp Timeline")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                        if let wind = viewModel.solarWind {
                            Text(wind.summaryLine)
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                                .lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Open Aurora CTA
                HStack(spacing: 10) {
                    Text("Open Aurora")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(AstroTheme.accent(nightVision: nv))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(AstroTheme.accent(nightVision: nv))
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
        }
        .buttonStyle(
            TVFocusCardButtonStyle(
                nightVision: nv,
                accentColor: gScale >= 1 ? statusColor : AstroTheme.accent(nightVision: nv),
                cornerRadius: 20,
                focusScale: 1.015
            )
        )
        .focusSection()
    }
}
