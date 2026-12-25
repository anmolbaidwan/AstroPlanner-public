import Charts
import SwiftUI
import UIKit

/// Tab 2 — Dedicated 16:9 Live Aurora & Space Weather Station.
/// Pairs an explicit 1:1 NOAA Polar Oval (Live North / Live South) with Live Planetary Kp,
/// L1 Solar Wind telemetry, 3-Day Kp Outlook, a fixed categorical 48-Hour Kp Swift Chart,
/// and active NOAA SWPC bulletins.
struct AuroraTVView: View {
    let locationStore: TVLocationStore
    let viewModel: MissionControlViewModel
    let onOpenSitesTab: () -> Void

    @FocusState private var focusedHemisphere: AuroraHemisphere?

    private struct KpChartSlot: Identifiable {
        let index: Int
        let key: String
        let point: KpForecastPoint
        let isObserved: Bool
        let isPeak: Bool
        let isNow: Bool
        var id: String { key }
    }

    var body: some View {
        let nv = locationStore.nightVisionEnabled
        let location = locationStore.selectedLocation
        let tz = viewModel.siteTimeZone(for: location)

        TVScreenContainer(nightVision: nv, showHeroVignette: true) {
            headerBar(location: location, timeZone: tz, nightVision: nv)

            if let banner = viewModel.stormBanner {
                TVStormBannerCard(banner: banner, nightVision: nv)
            }

            HStack(alignment: .top, spacing: 26) {
                polarOvalPanel(location: location, timeZone: tz, nightVision: nv)
                    .frame(width: 530)

                VStack(spacing: 22) {
                    liveKpHeroCard(location: location, timeZone: tz, nightVision: nv)
                    solarWindCard(nightVision: nv)
                    threeDayOutlookCard(timeZone: tz, nightVision: nv)
                }
                .frame(maxWidth: .infinity)
            }

            kpTimelinePanel(timeZone: tz, nightVision: nv)

            if !viewModel.inForceBulletins.isEmpty {
                bulletinsSection(timeZone: tz, nightVision: nv)
            }

            bottomActionRow(location: location, nightVision: nv)
        }
        .onAppear {
            if focusedHemisphere == nil {
                focusedHemisphere = viewModel.selectedHemisphere
            }
        }
    }

    // MARK: - Top Header Bar

    private func headerBar(
        location: ObservingLocation?,
        timeZone: TimeZone,
        nightVision nv: Bool
    ) -> some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 3) {
                Text("AURORA & SPACE WEATHER")
                    .font(.system(size: 15, weight: .bold))
                    .tracking(2.0)
                    .foregroundStyle(AstroTheme.accent(nightVision: nv))

                HStack(spacing: 14) {
                    Text(location?.name ?? "Global Space Weather")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                        .lineLimit(1)

                    if let location {
                        TVBortleBadge(bortleClass: location.bortleClass, nightVision: nv, compact: true)
                    }
                }
            }

            Spacer(minLength: 16)

            if viewModel.isRefreshing {
                ProgressView()
                    .tint(AstroTheme.accent(nightVision: nv))
            }

            if let updated = viewModel.lastSpaceWeatherUpdatedAt ?? viewModel.lastWeatherUpdatedAt {
                Text("Updated \(AstroTimeFormat.time(updated, timeZone: timeZone))")
                    .font(.system(size: 17, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Left Column: Live NOAA Polar Oval (1:1 Aspect Ratio)

    private func polarOvalPanel(
        location: ObservingLocation?,
        timeZone: TimeZone,
        nightVision nv: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            // Header & Clean Hemisphere Pill Toggles (Zero .buttonStyle(.card) Blur Artifacts)
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("LIVE POLAR OVAL")
                            .font(.system(size: 16, weight: .bold))
                            .tracking(1.4)
                            .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                        Text(viewModel.selectedHemisphere.subtitle)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                    }

                    Spacer()

                    if viewModel.isSwitchingHemisphere {
                        ProgressView()
                            .tint(AstroTheme.accent(nightVision: nv))
                    }
                }

                HStack(spacing: 12) {
                    ForEach(AuroraHemisphere.allCases) { hemisphere in
                        let isSelected = viewModel.selectedHemisphere == hemisphere
                        Button {
                            Task {
                                await viewModel.switchHemisphere(hemisphere, for: location)
                            }
                        } label: {
                            Text(hemisphere.buttonTitle)
                                .font(.system(size: 17, weight: isSelected ? .bold : .semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(
                            TVPillButtonStyle(
                                nightVision: nv,
                                isSelected: isSelected,
                                horizontalPadding: 18,
                                verticalPadding: 10
                            )
                        )
                        .focused($focusedHemisphere, equals: hemisphere)
                    }
                }
                .focusSection()
            }

            // Explicit 1:1 Square Edge-to-Edge Polar Oval Frame
            ZStack {
                Color.black

                if let image = viewModel.ovalImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .overlay {
                            if nv {
                                Rectangle()
                                    .fill(AstroTheme.redPrimary.opacity(0.85))
                                    .blendMode(.multiply)
                                    .allowsHitTesting(false)
                            }
                        }
                        .brightness(nv ? -0.15 : 0.0)
                        .contrast(nv ? 1.15 : 1.0)
                } else {
                    VStack(spacing: 14) {
                        if viewModel.isRefreshing || viewModel.isSwitchingHemisphere {
                            ProgressView()
                                .tint(AstroTheme.accent(nightVision: nv))
                        } else {
                            Image(systemName: "globe.americas.fill")
                                .font(.system(size: 48))
                                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                        }
                        Text("Loading NOAA Polar Oval…")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 1)
            )

            // Clean 2-Row Metadata Readout
            VStack(spacing: 12) {
                HStack(spacing: 16) {
                    metadataCell(
                        label: "OBSERVED",
                        value: viewModel.ovalMetadata?.observationTime.map { AstroTimeFormat.time($0, timeZone: timeZone) } ?? "—",
                        nightVision: nv
                    )
                    metadataCell(
                        label: "VALID",
                        value: viewModel.ovalMetadata?.forecastTime.map { AstroTimeFormat.time($0, timeZone: timeZone) } ?? "—",
                        nightVision: nv
                    )
                    metadataCell(
                        label: "STATUS",
                        value: viewModel.ovalMetadata?.relativeValidityLabel() ?? "Live feed",
                        nightVision: nv
                    )
                }

                if let ov = viewModel.localAurora,
                   ov.ovationOverheadPercent != nil || ov.ovationHorizonPercent != nil {
                    InstrumentDivider(nightVision: nv)

                    HStack(spacing: 16) {
                        metadataCell(
                            label: "OVERHEAD PROB",
                            value: ov.ovationOverheadPercent.map { "\($0)%" } ?? "—",
                            highlight: (ov.ovationOverheadPercent ?? 0) >= 10,
                            nightVision: nv
                        )
                        metadataCell(
                            label: "HORIZON PROB",
                            value: ov.ovationHorizonPercent.map { "\($0)%" } ?? "—",
                            highlight: (ov.ovationHorizonPercent ?? 0) >= 18,
                            nightVision: nv
                        )
                        metadataCell(
                            label: "LOOK TOWARD",
                            value: GeomagneticLocationModel.shortCompassPoleward(
                                geomagneticLatitude: ov.geomagneticLatitude
                            ),
                            nightVision: nv
                        )
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(
                nv ? Color.black : AstroTheme.graphiteElevated.opacity(0.60),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.8)
            )
        }
        .padding(24)
        .instrumentCard(nightVision: nv, cornerRadius: 22)
    }

    private func metadataCell(
        label: String,
        value: String,
        highlight: Bool = false,
        nightVision nv: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 12, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                .lineLimit(1)
            Text(value)
                .font(.system(size: 17, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(highlight ? AstroTheme.accent(nightVision: nv) : AstroTheme.primaryText(nightVision: nv))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Right Column: Live Planetary Kp, Solar Wind & 3-Day Outlook

    private func liveKpHeroCard(
        location: ObservingLocation?,
        timeZone: TimeZone,
        nightVision nv: Bool
    ) -> some View {
        let sw = viewModel.spaceWeather
        let kp = sw?.kpIndex ?? 0.0
        let status = GeomagneticActivityStatus.from(kp: kp)
        let statusColor = TVSpaceWeatherPalette.statusColor(for: status, nightVision: nv)
        let gScale = GeomagneticActivityStatus.gScale(forKp: kp)
        let local = viewModel.localAurora
        let localColor = local.map { TVSpaceWeatherPalette.localAuroraColor(for: $0, nightVision: nv) } ?? statusColor

        return HStack(alignment: .center, spacing: 26) {
            VStack(alignment: .leading, spacing: 8) {
                Text("LIVE PLANETARY KP")
                    .font(.system(size: 15, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))

                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(sw.map { SpaceWeatherSnapshot.formattedKpValue($0.kpIndex) } ?? "—")
                        .font(.system(size: 72, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(statusColor)

                    if gScale >= 1 {
                        Text("G\(gScale)")
                            .font(.system(size: 28, weight: .heavy))
                            .foregroundStyle(nv ? AstroTheme.redPrimary : Color.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(
                                nv ? Color.black : statusColor,
                                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .stroke(statusColor, lineWidth: nv ? 1.5 : 0)
                            )
                    }
                }

                HStack(spacing: 10) {
                    Text(status.rawValue)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(statusColor)
                        .lineLimit(1)

                    if let sw {
                        Text("· \(sw.kpSourceCaption)")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                    }
                }

                if let obsLabel = sw?.kpLocalTimeLabel(timeZone: timeZone) {
                    Text("Observed \(obsLabel)")
                        .font(.system(size: 15, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                }
            }

            Spacer(minLength: 16)

            Rectangle()
                .fill(AstroTheme.gridline(nightVision: nv))
                .frame(width: 1, height: 120)

            VStack(alignment: .leading, spacing: 10) {
                Text("LOCAL VISIBILITY")
                    .font(.system(size: 14, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))

                if let local {
                    Text(local.displayBadgeLabel)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(localColor)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        ForEach(1...5, id: \.self) { step in
                            let filled = !local.isBlocked && step <= local.potentialTier.rawValue
                            Capsule()
                                .fill(filled ? localColor : AstroTheme.barTrack(nightVision: nv))
                                .frame(width: 34, height: 8)
                        }
                    }

                    Text(String(format: "Horizon threshold ~Kp %.1f · Look %@", local.horizonRequiredKp, local.viewingDirection))
                        .font(.system(size: 16, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                        .lineLimit(2)
                } else {
                    Text("No observing site selected")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))

                    Text("Add a site in Sites for local horizon thresholds and sky gating.")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: 370, alignment: .leading)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .background {
            if !nv, gScale >= 1 {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(
                        RadialGradient(
                            colors: [statusColor.opacity(0.18), Color.clear],
                            center: UnitPoint(x: 0.16, y: 0.5),
                            startRadius: 15,
                            endRadius: 340
                        )
                    )
            }
        }
        .instrumentCard(nightVision: nv, cornerRadius: 22)
    }

    private func solarWindCard(nightVision nv: Bool) -> some View {
        let wind = viewModel.solarWind

        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                Text("L1 SOLAR WIND")
                    .font(.system(size: 15, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))

                if let craft = wind?.spacecraftDisplayName {
                    Text(craft)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(AstroTheme.accent(nightVision: nv))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4)
                        .background(
                            nv ? Color.black : AstroTheme.accent(nightVision: false).opacity(0.16),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().stroke(AstroTheme.accent(nightVision: nv).opacity(0.4), lineWidth: 0.8)
                        )
                }

                Spacer()

                if let mins = wind?.estimatedArrivalMinutes {
                    Text("~\(mins) min L1 → Earth")
                        .font(.system(size: 16, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                }
            }

            HStack(spacing: 14) {
                solarWindTile(
                    label: "BZ (GSM)",
                    value: wind?.bzFormatted ?? "—",
                    status: wind?.bzStatusLabel ?? "Waiting",
                    progress: wind?.bzProgress ?? 0,
                    color: TVSpaceWeatherPalette.bzToneColor(wind?.bzTone ?? .quiet, nightVision: nv),
                    nightVision: nv
                )
                solarWindTile(
                    label: "BT (IMF)",
                    value: wind?.btFormatted ?? "—",
                    status: wind?.btStatusLabel ?? "Waiting",
                    progress: wind?.btProgress ?? 0,
                    color: TVSpaceWeatherPalette.solarWindToneColor(wind?.btTone ?? .quiet, nightVision: nv),
                    nightVision: nv
                )
                solarWindTile(
                    label: "SPEED",
                    value: wind?.speedFormatted ?? "—",
                    status: wind?.speedStatusLabel ?? "Waiting",
                    progress: wind?.speedProgress ?? 0,
                    color: TVSpaceWeatherPalette.solarWindToneColor(wind?.speedTone ?? .quiet, nightVision: nv),
                    nightVision: nv
                )
                solarWindTile(
                    label: "DENSITY",
                    value: wind?.densityFormatted ?? "—",
                    status: wind?.densityStatusLabel ?? "Waiting",
                    progress: wind?.densityProgress ?? 0,
                    color: TVSpaceWeatherPalette.solarWindToneColor(wind?.densityTone ?? .quiet, nightVision: nv),
                    nightVision: nv
                )
            }

            if let summaryLine = wind?.summaryLine {
                Text(summaryLine)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 22)
        .instrumentCard(nightVision: nv, cornerRadius: 22)
    }

    private func solarWindTile(
        label: String,
        value: String,
        status: String,
        progress: Double,
        color: Color,
        nightVision nv: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(.system(size: 12, weight: .bold))
                .tracking(0.9)
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))

            Text(value)
                .font(.system(size: 25, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(AstroTheme.barTrack(nightVision: nv))
                    Capsule()
                        .fill(color)
                        .frame(width: geo.size.width * max(0.05, min(1.0, progress)))
                }
            }
            .frame(height: 5)

            Text(status)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            nv ? Color.black : AstroTheme.graphiteElevated.opacity(0.65),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.8)
        )
    }

    private func threeDayOutlookCard(timeZone: TimeZone, nightVision nv: Bool) -> some View {
        let rows = viewModel.threeDayKpOutlook
        let horizonKp = viewModel.localAurora?.horizonRequiredKp

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("3-DAY KP OUTLOOK")
                    .font(.system(size: 15, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))

                Spacer()

                if let horizonKp {
                    Text(String(format: "Local horizon ~Kp %.1f", horizonKp))
                        .font(.system(size: 15, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                }
            }

            if rows.isEmpty {
                Text("3-day geomagnetic outlook will appear once NOAA forecast loads.")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
            } else {
                VStack(spacing: 12) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { idx, row in
                        let statusColor = TVSpaceWeatherPalette.statusColor(for: row.peakStatus, nightVision: nv)
                        let dayLabel = idx == 0 ? "Today" : AstroTimeFormat.weekdayDay(row.dayStart, timeZone: timeZone)

                        HStack(spacing: 18) {
                            Text(dayLabel)
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                .frame(width: 108, alignment: .leading)

                            GeometryReader { geo in
                                let minFrac = max(0, min(1, row.minKp / 9.0))
                                let maxFrac = max(minFrac + 0.05, min(1, row.maxKp / 9.0))
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(AstroTheme.barTrack(nightVision: nv))

                                    if let horizonKp {
                                        let hX = geo.size.width * max(0, min(1, horizonKp / 9.0))
                                        Rectangle()
                                            .fill(nv ? AstroTheme.redSecondary : Color.white.opacity(0.45))
                                            .frame(width: 2, height: 14)
                                            .offset(x: hX)
                                    }

                                    Capsule()
                                        .fill(statusColor)
                                        .frame(width: max(14, geo.size.width * (maxFrac - minFrac)))
                                        .offset(x: geo.size.width * minFrac)
                                }
                            }
                            .frame(height: 10)

                            Text("Kp \(SpaceWeatherSnapshot.formattedKpValue(row.minKp))–\(SpaceWeatherSnapshot.formattedKpValue(row.maxKp))")
                                .font(.system(size: 17, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                .frame(width: 124, alignment: .trailing)

                            Text(row.peakStatus.outlookLabel)
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(nv ? AstroTheme.redPrimary : statusColor)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 4)
                                .background(
                                    nv ? Color.black : statusColor.opacity(0.16),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().stroke(statusColor.opacity(nv ? 0.8 : 0.45), lineWidth: 0.9)
                                )
                                .frame(width: 112, alignment: .trailing)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 22)
        .instrumentCard(nightVision: nv, cornerRadius: 22)
    }

    // MARK: - Full-Width 48-Hour Kp Timeline (Fixed Categorical Swift Chart)

    private func kpTimelinePanel(timeZone: TimeZone, nightVision nv: Bool) -> some View {
        let points = viewModel.kpTimeline48h
        let yMax = viewModel.kpYAxisMax
        let horizonKp = viewModel.localAurora?.horizonRequiredKp
        let peakPoint = points.max(by: { $0.kp < $1.kp })
        let nowID = MissionControlViewModel.currentKpSlotID(in: points, now: Date())

        let slots: [KpChartSlot] = points.enumerated().map { idx, pt in
            KpChartSlot(
                index: idx,
                key: "kp_\(idx)",
                point: pt,
                isObserved: pt.isObservedOrEstimated,
                isPeak: peakPoint?.id == pt.id && pt.kp > 0,
                isNow: nowID == pt.id
            )
        }
        let slotLookup = Dictionary(uniqueKeysWithValues: slots.map { ($0.key, $0) })
        let nowSlot = slots.first(where: { $0.isNow })

        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 18) {
                Text("KP TIMELINE (NEXT 48H)")
                    .font(.system(size: 16, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))

                HStack(spacing: 18) {
                    kpLegendItem(label: "Observed", solid: true, nightVision: nv)
                    kpLegendItem(label: "Predicted", solid: false, nightVision: nv)
                    if let horizonKp {
                        HStack(spacing: 6) {
                            Rectangle()
                                .fill(nv ? AstroTheme.redSecondary : Color.white.opacity(0.45))
                                .frame(width: 16, height: 2)
                            Text(String(format: "Local ~Kp %.1f", horizonKp))
                                .font(.system(size: 15, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                        }
                    }
                }

                Spacer()

                if let peak = peakPoint {
                    let peakDay = AstroTimeFormat.weekday(peak.time, timeZone: timeZone)
                    let peakHour = AstroTimeFormat.hour(peak.time, timeZone: timeZone)
                    Text("PEAK Kp \(SpaceWeatherSnapshot.formattedKpValue(peak.kp)) · \(peakDay) \(peakHour)")
                        .font(.system(size: 18, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(TVSpaceWeatherPalette.kpTimelineBarColor(for: peak.kp, isPeak: true, nightVision: nv))
                }
            }

            if slots.isEmpty {
                Text("Waiting for NOAA 3-hour Kp timeline…")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                    .frame(maxWidth: .infinity, minHeight: 220)
            } else {
                Chart {
                    if let horizonKp {
                        RuleMark(y: .value("Local Threshold", min(yMax, max(0, horizonKp))))
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [8, 6]))
                            .foregroundStyle(nv ? AstroTheme.redSecondary.opacity(0.85) : Color.white.opacity(0.42))
                    }

                    // Vertical NOW guide line inside plot (badge lives cleanly in X-axis footer — zero header overlap)
                    if let nowSlot {
                        RuleMark(x: .value("Slot", nowSlot.key))
                            .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
                            .foregroundStyle(AstroTheme.accent(nightVision: nv).opacity(0.80))
                    }

                    // Categorical string X-axis guarantees full-width bars render reliably on tvOS
                    ForEach(slots) { slot in
                        let barColor = TVSpaceWeatherPalette.kpTimelineBarColor(
                            for: slot.point.kp,
                            isPeak: slot.isPeak,
                            nightVision: nv
                        )
                        let barValue = max(0.15, slot.point.kp)

                        if slot.isObserved {
                            BarMark(
                                x: .value("Slot", slot.key),
                                y: .value("Kp", barValue),
                                width: .ratio(0.62)
                            )
                            .foregroundStyle(barColor)
                            .cornerRadius(6)
                            .annotation(position: .top, spacing: 5) {
                                if slot.isPeak || slot.isNow || slot.index % 2 == 0 {
                                    kpValueAnnotation(slot: slot, color: barColor, nightVision: nv)
                                }
                            }
                        } else {
                            // Predicted: translucent body + crisp solid top cap for instant Observed vs Predicted distinction
                            BarMark(
                                x: .value("Slot", slot.key),
                                y: .value("Kp", barValue),
                                width: .ratio(0.62)
                            )
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [
                                        barColor.opacity(nv ? 0.36 : 0.42),
                                        barColor.opacity(nv ? 0.14 : 0.16)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .cornerRadius(6)
                            .annotation(position: .top, spacing: 5) {
                                if slot.isPeak || slot.isNow || slot.index % 2 == 0 {
                                    kpValueAnnotation(slot: slot, color: barColor, nightVision: nv)
                                }
                            }

                            RectangleMark(
                                x: .value("Slot", slot.key),
                                y: .value("Cap", barValue),
                                width: .ratio(0.62),
                                height: 3.5
                            )
                            .foregroundStyle(barColor)
                            .cornerRadius(2)
                        }
                    }
                }
                .chartXScale(domain: slots.map(\.key))
                .chartYScale(domain: 0...(yMax + 1.15))
                .chartPlotStyle { plot in
                    plot.padding(.leading, 14).padding(.top, 10)
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: yMax > 6 ? [0, 3, 5, 7, 9] : [0, 2, 4, 6]) { val in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.75))
                            .foregroundStyle(AstroTheme.gridline(nightVision: nv).opacity(0.65))
                        AxisValueLabel {
                            if let d = val.as(Double.self) {
                                Text("\(Int(d))")
                                    .font(.system(size: 14, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(
                        values: slots
                            .filter { $0.index % 2 == 0 || $0.isNow }
                            .map(\.key)
                    ) { val in
                        AxisValueLabel {
                            if let key = val.as(String.self), let slot = slotLookup[key] {
                                VStack(spacing: 3) {
                                    Text(AstroTimeFormat.hour(slot.point.time, timeZone: timeZone))
                                        .font(.system(size: 13, weight: slot.isNow ? .bold : .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(
                                            slot.isNow
                                                ? AstroTheme.accent(nightVision: nv)
                                                : AstroTheme.secondaryText(nightVision: nv)
                                        )

                                    if slot.isNow {
                                        Text("NOW")
                                            .font(.system(size: 10, weight: .heavy))
                                            .tracking(0.8)
                                            .foregroundStyle(nv ? AstroTheme.redPrimary : Color.white)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(
                                                nv ? Color.black : AstroTheme.accent(nightVision: false),
                                                in: Capsule()
                                            )
                                            .overlay(
                                                Capsule().stroke(
                                                    AstroTheme.accent(nightVision: nv),
                                                    lineWidth: nv ? 1.0 : 0
                                                )
                                            )
                                    } else {
                                        Text(AstroTimeFormat.weekday(slot.point.time, timeZone: timeZone))
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(height: 250)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .instrumentCard(nightVision: nv, cornerRadius: 22)
    }

    private func kpValueAnnotation(slot: KpChartSlot, color: Color, nightVision nv: Bool) -> some View {
        Text(SpaceWeatherSnapshot.formattedKpValue(slot.point.kp))
            .font(.system(size: 14, weight: (slot.isPeak || slot.isNow) ? .heavy : .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(
                (slot.isPeak || slot.isNow)
                    ? color
                    : AstroTheme.secondaryText(nightVision: nv)
            )
    }

    private func kpLegendItem(label: String, solid: Bool, nightVision nv: Bool) -> some View {
        let color = AstroTheme.accent(nightVision: nv)
        return HStack(spacing: 8) {
            if solid {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(color)
                    .frame(width: 14, height: 14)
            } else {
                VStack(spacing: 0) {
                    Rectangle().fill(color).frame(height: 3)
                    Rectangle().fill(color.opacity(0.32))
                }
                .frame(width: 14, height: 14)
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            }
            Text(label)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
        }
    }

    // MARK: - Active NOAA SWPC Bulletins

    private func bulletinsSection(timeZone: TimeZone, nightVision nv: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("ACTIVE NOAA SWPC BULLETINS")
                .font(.system(size: 15, weight: .bold))
                .tracking(1.4)
                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))

            LazyVGrid(
                columns: [
                    GridItem(.flexible(minimum: 420), spacing: 18),
                    GridItem(.flexible(minimum: 420), spacing: 18)
                ],
                spacing: 16
            ) {
                ForEach(viewModel.inForceBulletins.prefix(4)) { bulletin in
                    let scale = bulletin.displayScale()
                    let accent = TVSpaceWeatherPalette.gScaleColor(scale, nightVision: nv)

                    HStack(spacing: 16) {
                        Text(bulletin.badgeCode())
                            .font(.system(size: 18, weight: .heavy))
                            .monospacedDigit()
                            .foregroundStyle(nv ? AstroTheme.redPrimary : Color.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                nv ? Color.black : accent,
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .stroke(accent, lineWidth: nv ? 1.4 : 0)
                            )

                        VStack(alignment: .leading, spacing: 3) {
                            Text(bulletin.shortTitle())
                                .font(.system(size: 19, weight: .bold))
                                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                .lineLimit(1)

                            Text(bulletin.validWindowLabel(timeZone: timeZone))
                                .font(.system(size: 16, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .instrumentCard(nightVision: nv, cornerRadius: 18)
                }
            }
        }
    }

    // MARK: - Bottom Focusable Action Row (Enables Smooth Remote Scrolling to Bottom)

    private func bottomActionRow(location: ObservingLocation?, nightVision nv: Bool) -> some View {
        HStack(spacing: 16) {
            Button {
                Task {
                    if let location {
                        await viewModel.refresh(for: location, force: true)
                    } else {
                        await viewModel.refreshGlobalSpaceWeather(force: true)
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 17, weight: .bold))
                    Text(viewModel.isRefreshing ? "Refreshing…" : "Refresh Live Aurora")
                        .font(.system(size: 18, weight: .bold))
                }
            }
            .buttonStyle(TVPillButtonStyle(nightVision: nv, isSelected: false, horizontalPadding: 24, verticalPadding: 12))

            if location == nil {
                Button(action: onOpenSitesTab) {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 17, weight: .bold))
                        Text("Search Observing Sites")
                            .font(.system(size: 18, weight: .bold))
                    }
                }
                .buttonStyle(TVPillButtonStyle(nightVision: nv, isSelected: true, horizontalPadding: 24, verticalPadding: 12))
            }

            Spacer()
        }
        .focusSection()
    }
}

#Preview("Aurora Station") {
    let defaults = UserDefaults(suiteName: "Preview.AuroraTVView") ?? .standard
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
    let now = Date(timeIntervalSince1970: 1_766_600_000)
    let kpVals: [(Double, String)] = [
        (3.7, "observed"), (4.0, "observed"), (3.3, "estimated"), (4.7, "predicted"),
        (5.3, "predicted"), (4.3, "predicted"), (3.7, "predicted"), (3.0, "predicted"),
        (2.7, "predicted"), (3.3, "predicted"), (4.0, "predicted"), (3.7, "predicted"),
        (2.7, "predicted"), (2.3, "predicted"), (3.0, "predicted"), (3.3, "predicted")
    ]
    let points = kpVals.enumerated().map { idx, item in
        KpForecastPoint(time: now.addingTimeInterval(Double(idx - 2) * 3 * 3600), kp: item.0, status: item.1)
    }
    let bulletin = NoaaGeomagneticBulletin(
        productId: "WARK05",
        messageCode: "WARK05",
        serialNumber: 42,
        kind: .warning,
        gScale: 1,
        issueTime: now.addingTimeInterval(-1200),
        validFrom: now.addingTimeInterval(-600),
        validUntil: now.addingTimeInterval(4 * 3600)
    )
    let sw = SpaceWeatherSnapshot(
        fetchedAt: now,
        kpIndex: 3.7,
        sourceName: "NOAA",
        forecast: points,
        kpObservedAt: now,
        isObservedKp: true,
        kpSourceKind: .liveEstimated,
        noaaGScale: 1,
        bulletins: [bulletin]
    )
    vm.applySnapshotForTesting(location: site, forecast: nil, spaceWeather: sw, now: now)
    return AuroraTVView(
        locationStore: store,
        viewModel: vm,
        onOpenSitesTab: {}
    )
}

