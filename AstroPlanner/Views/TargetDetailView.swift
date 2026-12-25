import Charts
import SwiftUI

struct TargetDetailView: View {
    let report: TargetNightReport
    let twilight: TwilightSchedule
    let moon: MoonInfo
    @Bindable var viewModel: DashboardViewModel

    @Environment(\.dismiss) private var dismiss

    @State private var showLogSessionSheet = false
    @State private var showQuickAddSheet = false
    @State private var showGoalEditor = false
    @State private var showCustomGoalRow = false
    @State private var customGoalHoursText = ""
    @State private var customGoalMinutesText = "0"
    @State private var selectedSessionDetail: ImagingSession?
    @State private var editingSession: ImagingSession?

    private var sessionStore: SessionLogStore { .shared }

    private var displayTimeZone: TimeZone {
        viewModel.snapshot?.displayTimeZone ?? viewModel.activeLocation.localTimeZone
    }

    private var canonicalTargetID: String {
        report.target.canonicalTargetID
    }

    private var liveFilterRecommendation: FilterRecommendation {
        FilterRecommendation.recommend(
            for: report.target,
            moonIllumination: moon.illumination,
            moonSeparationDegrees: report.moonSeparationDegrees,
            rig: viewModel.activeRig
        )
    }

    private var recommendation: IntegrationRecommendation {
        IntegrationRecommender.recommend(
            for: report.target,
            bortleClass: viewModel.activeLocation.bortleClass,
            rig: viewModel.activeRig,
            filterChoice: liveFilterRecommendation.choice
        )
    }

    /// Re-evaluates framing fit live when user switches Seestar Telephoto/Wide inside the sheet.
    private var liveFraming: (fit: FramingFit, coverageRatio: Double) {
        viewModel.activeRig.evaluateFraming(
            targetWidthArcmin: report.resolvedWidthArcmin,
            targetHeightArcmin: report.resolvedHeightArcmin
        )
    }

    var body: some View {
        let nv = viewModel.nightVisionEnabled

        NavigationStack {
            ZStack {
                AstroCanvasBackground(nightVision: nv)

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        headerBlock(nightVision: nv)

                        InstrumentDivider(nightVision: nv)

                        integrationProgressSection(nightVision: nv)

                        InstrumentDivider(nightVision: nv)

                        // Scaled FOV Overlay Preview
                        VStack(alignment: .leading, spacing: 10) {
                            FOVPreviewView(
                                rig: viewModel.activeRig,
                                targetWidthArcmin: report.resolvedWidthArcmin,
                                targetHeightArcmin: report.resolvedHeightArcmin,
                                positionAngleDeg: report.target.positionAngleDeg,
                                targetLabel: "\(report.target.catalogID) · \(report.formattedSize)",
                                framingFit: liveFraming.fit,
                                nightVision: nv
                            )

                            if viewModel.activeRig.supportsDualMode {
                                Picker("Optics Mode", selection: Binding(
                                    get: { viewModel.activeRig.activeOpticsMode },
                                    set: { viewModel.setActiveRigOpticsMode($0) }
                                )) {
                                    Text(viewModel.activeRig.telephotoModeLabel).tag(SeestarOpticsMode.telephoto)
                                    Text(viewModel.activeRig.wideAngleModeLabel).tag(SeestarOpticsMode.wideAngle)
                                }
                                .pickerStyle(.segmented)
                                .id("detail-optics-seg-\(nv)")
                            }
                        }

                        InstrumentDivider(nightVision: nv)

                        altitudeChart(nightVision: nv)

                        InstrumentDivider(nightVision: nv)

                        filterRecommendation(nightVision: nv)

                        InstrumentDivider(nightVision: nv)

                        specsTable(nightVision: nv)

                        InstrumentDivider(nightVision: nv)

                        VStack(alignment: .leading, spacing: 6) {
                            Text("NOTES")
                                .font(.caption2.weight(.semibold))
                                .tracking(1.0)
                                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                            Text(report.target.notes)
                                .font(.subheadline)
                                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 30)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle(report.target.catalogID)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                }
            }
            .toolbarBackground(AstroTheme.canvas(nightVision: nv), for: .navigationBar)
            .onAppear {
                SessionLogStore.shared.ensureLoaded()
            }
            .sheet(isPresented: $showLogSessionSheet) {
                SessionLogEditorSheet(
                    existingSession: nil,
                    activeRig: viewModel.activeRig,
                    activeLocation: viewModel.activeLocation,
                    defaultSeeingIndex: viewModel.snapshot?.summary.averageSeeing.map { Int($0.rounded()) },
                    prefillTarget: report.target,
                    prefillFilter: liveFilterRecommendation.displayName,
                    nightVision: nv
                ) { saved, photo, removePhoto in
                    SessionLogStore.shared.upsert(saved, photoImage: photo, removePhoto: removePhoto)
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showQuickAddSheet) {
                QuickAddIntegrationSheet(
                    target: report.target,
                    defaultFilter: liveFilterRecommendation.displayName,
                    activeRig: viewModel.activeRig,
                    bortleClass: viewModel.activeLocation.bortleClass,
                    nightVision: nv
                ) { minutes, frames, expSec, filterUsed in
                    SessionLogStore.shared.quickAddIntegration(
                        for: report.target,
                        minutes: minutes,
                        frameCount: frames,
                        exposureSeconds: expSec,
                        filterUsed: filterUsed,
                        rig: viewModel.activeRig,
                        bortleClass: viewModel.activeLocation.bortleClass
                    )
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .sheet(item: $selectedSessionDetail) { session in
                SessionLogDetailSheet(
                    session: session,
                    nightVision: nv,
                    onEdit: {
                        selectedSessionDetail = nil
                        editingSession = session
                    },
                    onDelete: {
                        SessionLogStore.shared.delete(session)
                        selectedSessionDetail = nil
                    }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
            .sheet(item: $editingSession) { session in
                SessionLogEditorSheet(
                    existingSession: session,
                    activeRig: viewModel.activeRig,
                    activeLocation: viewModel.activeLocation,
                    defaultSeeingIndex: viewModel.snapshot?.summary.averageSeeing.map { Int($0.rounded()) },
                    nightVision: nv
                ) { saved, photo, removePhoto in
                    SessionLogStore.shared.upsert(saved, photoImage: photo, removePhoto: removePhoto)
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
    }

    private func headerBlock(nightVision nv: Bool) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(report.target.name)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                let altStr = report.target.alternateIDs.map { " · \($0)" } ?? ""
                Text("\(report.target.openNGCTypeDescription)\(altStr) · \(report.target.constellation)")
                    .font(.subheadline)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text("\(report.score)")
                    .font(.title.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.scoreColor(for: report.score, nightVision: nv))
                AstroRatingBadge(score: report.score, nightVision: nv, compact: true)
            }
        }
    }

    private func altitudeChart(nightVision nv: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("ALTITUDE / AZIMUTH")
                    .font(.caption2.weight(.semibold))
                    .tracking(1.0)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                Spacer()
                Text(report.currentPosition.altitude > 0
                     ? "NOW \(report.currentPosition.altitude.safeRoundedInt())° · \(report.currentPosition.azimuth.safeRoundedInt())° \(report.currentPosition.compassDirection)"
                     : "BELOW HORIZON")
                    .font(.caption2.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
            }

            Chart {
                if let astro = twilight.astronomicalNight {
                    if !nv {
                        RectangleMark(
                            xStart: .value("Start", astro.start),
                            xEnd: .value("End", astro.end),
                            yStart: .value("Min", 0),
                            yEnd: .value("Max", 90)
                        )
                        .foregroundStyle(AstroTheme.vignetteSlateIndigo.opacity(0.28))
                    } else {
                        RuleMark(x: .value("Start", astro.start))
                            .lineStyle(StrokeStyle(lineWidth: 0.6, dash: [3, 4]))
                            .foregroundStyle(AstroTheme.redGridline)
                        RuleMark(x: .value("End", astro.end))
                            .lineStyle(StrokeStyle(lineWidth: 0.6, dash: [3, 4]))
                            .foregroundStyle(AstroTheme.redGridline)
                    }
                }

                RuleMark(y: .value("30° floor", 30))
                    .lineStyle(StrokeStyle(lineWidth: 0.7, dash: [4, 3]))
                    .foregroundStyle(AstroTheme.gridline(nightVision: nv))

                ForEach(report.altitudeSamples) { sample in
                    LineMark(
                        x: .value("Time", sample.date),
                        y: .value("Altitude", max(0, sample.altitude))
                    )
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2.2))
                    .foregroundStyle(AstroTheme.auroraGradient(nightVision: nv))
                }

                if twilight.nightWindow.contains(Date()) {
                    RuleMark(x: .value("Now", Date()))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv).opacity(0.5))
                }
            }
            .chartYScale(domain: 0...90)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 30, 60, 90]) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.4))
                        .foregroundStyle(AstroTheme.hairline(nightVision: nv).opacity(0.5))
                    AxisValueLabel {
                        if let deg = value.as(Int.self) {
                            Text("\(deg)°")
                                .font(.system(size: 9))
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .hour, count: 3)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.4))
                        .foregroundStyle(AstroTheme.hairline(nightVision: nv).opacity(0.4))
                    AxisValueLabel {
                        if let date = value.as(Date.self) {
                            Text(AstroTimeFormat.hour(date, timeZone: displayTimeZone))
                                .font(.system(size: 9.5))
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                        }
                    }
                }
            }
            .frame(height: 170)
        }
    }

    private func filterRecommendation(nightVision nv: Bool) -> some View {
        let rec = liveFilterRecommendation
        let isDual = rec.choice == .dualBand
        let badgeColor: Color = nv
            ? (isDual ? AstroTheme.redPrimary : AstroTheme.redSecondary)
            : (isDual ? AstroTheme.instrumentCyan : AstroTheme.instrumentSlate)

        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("AUTO-RECOMMENDED FILTER")
                    .font(.caption2.weight(.semibold))
                    .tracking(1.0)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                HStack(spacing: 6) {
                    Image(systemName: isDual ? "camera.filters" : "sun.min")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(badgeColor)
                    Text(rec.displayName)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(badgeColor)
                }
                Text(rec.reason)
                    .font(.caption2)
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
            }
            Spacer()
            if rec.isBuiltInOnRig {
                Label("ON RIG", systemImage: "checkmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(AstroTheme.subtleSurface(nightVision: nv), in: Capsule())
                    .overlay(Capsule().stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.5))
            }
        }
    }

    private func specsTable(nightVision nv: Bool) -> some View {
        let eq = report.resolvedCoordinate
        let rows: [(String, String)] = [
            ("RA (J2000)", eq.formattedRA),
            ("DEC (J2000)", eq.formattedDec),
            ("PEAK ALTITUDE", String(format: "%.1f°", report.peakAltitude)),
            ("TRANSIT", report.transitTime.map { AstroTimeFormat.time($0, timeZone: displayTimeZone) } ?? "—"),
            ("WINDOW > 30°", String(format: "%.1f h", report.hoursAbove30Degrees)),
            ("MOON SEPARATION", String(format: "%.0f°", report.moonSeparationDegrees)),
            ("ANGULAR SIZE", report.formattedSize),
            ("MAGNITUDE", String(format: "%.1f", report.target.magnitude))
        ]

        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack {
                    Text(row.0)
                        .font(.caption2.weight(.medium))
                        .tracking(0.5)
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                    Spacer()
                    Text(row.1)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                }
                .padding(.vertical, 9)

                if index < rows.count - 1 {
                    InstrumentDivider(nightVision: nv)
                }
            }
        }
    }

    // MARK: - Integration Progress, Custom Goal & Session Quick-Link

    private func integrationProgressSection(nightVision nv: Bool) -> some View {
        let rec = recommendation
        let progress = sessionStore.progressSummary(forCanonicalID: canonicalTargetID)
        let customGoal = sessionStore.customGoalMinutes(forCanonicalID: canonicalTargetID)
        let goalMinutes = customGoal ?? rec.recommendedMinutes
        let loggedMinutes = progress?.totalLoggedMinutes ?? 0
        let fraction = goalMinutes > 0 ? min(1.0, max(0.0, loggedMinutes / Double(goalMinutes))) : 0
        let percent = goalMinutes > 0 ? ((loggedMinutes / Double(goalMinutes)) * 100.0).safeRoundedInt() : 0
        let remaining = max(0, Double(goalMinutes) - loggedMinutes)
        let isGoalMet = goalMinutes > 0 && loggedMinutes >= Double(goalMinutes) - 0.5
        let matchingSessions = sessionStore.sessions(forCanonicalID: canonicalTargetID)

        let barFillColor: Color = {
            if nv { return AstroTheme.redPrimary }
            return isGoalMet
                ? AstroTheme.tierColor(.excellent, nightVision: false)
                : AstroTheme.accent(nightVision: false)
        }()

        let loggedText = IntegrationRecommender.formatProgressDuration(minutes: loggedMinutes)
        let goalText = IntegrationRecommender.formatProgressDuration(minutes: Double(goalMinutes))

        return VStack(alignment: .leading, spacing: 12) {
            // Section Header + Remaining / Goal Met status
            HStack(alignment: .firstTextBaseline) {
                Text("INTEGRATION PROGRESS")
                    .font(.caption2.weight(.semibold))
                    .tracking(1.0)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                Spacer()
                if isGoalMet {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption2.weight(.semibold))
                        Text("Goal reached")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(barFillColor)
                } else {
                    Text("\(IntegrationRecommender.formatDuration(minutes: remaining)) left to goal")
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                }
            }

            // Slim Progress Bar + Logged / Goal + %
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(loggedText) / \(goalText)")
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                    Spacer()
                    Text("\(percent)%")
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(barFillColor)
                }

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(AstroTheme.barTrack(nightVision: nv))
                            .frame(height: 6)
                        if fraction > 0 {
                            Capsule()
                                .fill(barFillColor)
                                .frame(width: max(6, proxy.size.width * fraction), height: 6)
                        }
                    }
                }
                .frame(height: 6)
            }

            // Side-by-side Recommended vs Goal Card
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("EST. RECOMMENDED")
                            .font(.system(size: 9, weight: .semibold))
                            .tracking(0.5)
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                        Text(rec.shortDurationLabel)
                            .font(.headline.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Rectangle()
                        .fill(AstroTheme.gridline(nightVision: nv))
                        .frame(width: 0.5, height: 34)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text("MY GOAL")
                                .font(.system(size: 9, weight: .semibold))
                                .tracking(0.5)
                                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                            Text(customGoal != nil ? "CUSTOM" : "AUTO")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(
                                    customGoal != nil
                                        ? AstroTheme.accent(nightVision: nv)
                                        : AstroTheme.tertiaryText(nightVision: nv)
                                )
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(IntegrationRecommender.formatDuration(minutes: Double(goalMinutes)))
                                .font(.headline.weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                            Button(showGoalEditor ? "Done" : "Edit") {
                                if !showGoalEditor {
                                    customGoalHoursText = String(goalMinutes / 60)
                                    customGoalMinutesText = String(goalMinutes % 60)
                                }
                                showGoalEditor.toggle()
                                if !showGoalEditor {
                                    showCustomGoalRow = false
                                }
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(AstroTheme.accent(nightVision: nv))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                // Compact one-line explanation of the auto-recommended estimate
                Text(rec.reasonLine)
                    .font(.caption2)
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                    .fixedSize(horizontal: false, vertical: true)

                // Preset Goal Picker (1h, 2h, 4h, 6h, 10h, Custom, Reset to Rec.)
                if showGoalEditor {
                    InstrumentDivider(nightVision: nv)
                    goalPresetPicker(
                        currentGoalMinutes: goalMinutes,
                        hasCustomGoal: customGoal != nil,
                        recommendedMinutes: rec.recommendedMinutes,
                        nightVision: nv
                    )
                }
            }
            .padding(12)
            .instrumentCard(nightVision: nv, cornerRadius: 12)

            // Filter Breakdown (when sessions exist)
            if let breakdown = progress?.filterBreakdown, !breakdown.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(breakdown) { item in
                            HStack(spacing: 4) {
                                Text(item.filterName)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                                Text(item.formattedDuration)
                                    .font(.caption2.weight(.bold))
                                    .monospacedDigit()
                                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                nv ? Color.black : AstroTheme.subtleSurface(nightVision: false),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.5)
                            )
                        }
                    }
                }
            }

            // Primary "Log Session" + Secondary "+ Quick Add" Actions
            HStack(spacing: 10) {
                Button {
                    showLogSessionSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle.fill")
                            .font(.subheadline.weight(.semibold))
                        Text("Log Session")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(nv ? Color.black : AstroTheme.obsidianBase)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        nv ? AstroTheme.redPrimary : AstroTheme.accent(nightVision: false),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                }
                .buttonStyle(.plain)

                Button {
                    showQuickAddSheet = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "bolt.fill")
                            .font(.caption.weight(.semibold))
                        Text("+ Quick Add")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        nv ? Color.black : AstroTheme.subtleSurface(nightVision: false),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.7)
                    )
                }
                .buttonStyle(.plain)
            }

            // Compact List of Matching Logged Sessions
            if !matchingSessions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("LOGGED SESSIONS (\(matchingSessions.count))")
                        .font(.system(size: 9.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                        .padding(.top, 2)

                    VStack(spacing: 0) {
                        ForEach(Array(matchingSessions.prefix(8).enumerated()), id: \.element.id) { idx, session in
                            Button {
                                selectedSessionDetail = session
                            } label: {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(AstroTimeFormat.shortDate(session.date))
                                            .font(.caption.weight(.semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                        let subDetail = session.subExposureSummary.map { " · \($0)" } ?? ""
                                        Text("\(session.filterUsed)\(subDetail)")
                                            .font(.caption2)
                                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text(session.formattedIntegration)
                                        .font(.caption.weight(.bold))
                                        .monospacedDigit()
                                        .foregroundStyle(AstroTheme.accent(nightVision: nv))
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                                }
                                .padding(.vertical, 9)
                                .padding(.horizontal, 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if idx < min(8, matchingSessions.count) - 1 {
                                InstrumentDivider(nightVision: nv)
                                    .padding(.horizontal, 12)
                            }
                        }
                    }
                    .instrumentCard(nightVision: nv, cornerRadius: 12)
                }
            }
        }
    }

    private func goalPresetPicker(
        currentGoalMinutes: Int,
        hasCustomGoal: Bool,
        recommendedMinutes: Int,
        nightVision nv: Bool
    ) -> some View {
        let presets: [(label: String, minutes: Int)] = [
            ("1h", 60),
            ("2h", 120),
            ("4h", 240),
            ("6h", 360),
            ("10h", 600)
        ]

        return VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(presets, id: \.minutes) { preset in
                        let isSelected = hasCustomGoal && currentGoalMinutes == preset.minutes
                        Button {
                            showCustomGoalRow = false
                            sessionStore.setGoal(minutes: preset.minutes, forCanonicalID: canonicalTargetID)
                        } label: {
                            Text(preset.label)
                                .font(.caption2.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(
                                    isSelected
                                        ? AstroTheme.primaryText(nightVision: nv)
                                        : AstroTheme.secondaryText(nightVision: nv)
                                )
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    isSelected
                                        ? (nv ? AstroTheme.redBorder : AstroTheme.graphiteElevated)
                                        : (nv ? Color.black : AstroTheme.subtleSurface(nightVision: false)),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().stroke(
                                        isSelected
                                            ? (nv ? AstroTheme.redPrimary : Color.white.opacity(0.26))
                                            : AstroTheme.hairline(nightVision: nv),
                                        lineWidth: 0.6
                                    )
                                )
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        customGoalHoursText = String(currentGoalMinutes / 60)
                        customGoalMinutesText = String(currentGoalMinutes % 60)
                        showCustomGoalRow.toggle()
                    } label: {
                        Text("Custom")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(
                                showCustomGoalRow
                                    ? AstroTheme.accent(nightVision: nv)
                                    : AstroTheme.secondaryText(nightVision: nv)
                            )
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                nv ? Color.black : AstroTheme.subtleSurface(nightVision: false),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().stroke(
                                    showCustomGoalRow
                                        ? AstroTheme.accent(nightVision: nv)
                                        : AstroTheme.hairline(nightVision: nv),
                                    lineWidth: 0.6
                                )
                            )
                    }
                    .buttonStyle(.plain)

                    if hasCustomGoal {
                        Button {
                            showCustomGoalRow = false
                            sessionStore.clearGoal(forCanonicalID: canonicalTargetID)
                        } label: {
                            Text("Reset to Rec. (\(IntegrationRecommender.formatDuration(minutes: Double(recommendedMinutes))))")
                                .font(.caption2.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.warningColor(nightVision: nv))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    nv ? Color.black : AstroTheme.subtleSurface(nightVision: false),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.6)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if showCustomGoalRow {
                HStack(spacing: 8) {
                    TextField("Hrs", text: $customGoalHoursText)
                        .keyboardType(.numberPad)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(width: 64)
                        .background(nv ? Color.black : AstroTheme.subtleSurface(nightVision: false), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.6))
                    Text("h")
                        .font(.caption)
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))

                    TextField("Min", text: $customGoalMinutesText)
                        .keyboardType(.numberPad)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(width: 64)
                        .background(nv ? Color.black : AstroTheme.subtleSurface(nightVision: false), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.6))
                    Text("m")
                        .font(.caption)
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))

                    Spacer()

                    Button("Set Goal") {
                        let hrs = max(0, Int(customGoalHoursText.trimmingCharacters(in: .whitespaces)) ?? 0)
                        let mins = max(0, Int(customGoalMinutesText.trimmingCharacters(in: .whitespaces)) ?? 0)
                        let total = max(15, hrs * 60 + mins)
                        sessionStore.setGoal(minutes: total, forCanonicalID: canonicalTargetID)
                        showCustomGoalRow = false
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AstroTheme.accent(nightVision: nv))
                }
            }
        }
    }
}

// MARK: - Quick Add Integration Sheet (Creates a Real ImagingSession)

private struct QuickAddIntegrationSheet: View {
    let target: CelestialTarget
    let defaultFilter: String
    let activeRig: RigProfile
    let bortleClass: Int
    let nightVision: Bool
    let onAdd: (_ minutes: Double, _ frames: Int?, _ exposureSec: Double?, _ filterUsed: String) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var mode: QuickMode = .preset
    @State private var selectedPresetMinutes: Int = 30
    @State private var framesText = "60"
    @State private var exposureSecText = "30"
    @State private var selectedFilter: String

    private enum QuickMode: String, CaseIterable, Identifiable {
        case preset = "Quick Time"
        case frames = "Frames × Exp"
        var id: String { rawValue }
    }

    init(
        target: CelestialTarget,
        defaultFilter: String,
        activeRig: RigProfile,
        bortleClass: Int,
        nightVision: Bool,
        onAdd: @escaping (_ minutes: Double, _ frames: Int?, _ exposureSec: Double?, _ filterUsed: String) -> Void
    ) {
        self.target = target
        self.defaultFilter = defaultFilter
        self.activeRig = activeRig
        self.bortleClass = bortleClass
        self.nightVision = nightVision
        self.onAdd = onAdd
        self._selectedFilter = State(initialValue: defaultFilter)
    }

    private var computedMinutes: Double {
        switch mode {
        case .preset:
            return Double(selectedPresetMinutes)
        case .frames:
            let f = Int(framesText.trimmingCharacters(in: .whitespaces)) ?? 0
            let s = Double(exposureSecText.trimmingCharacters(in: .whitespaces)) ?? 0
            return ImagingSession.computeIntegrationMinutes(frameCount: f, exposureSeconds: s)
        }
    }

    private var filterOptions: [String] {
        var options = activeRig.builtInFilters
        for fallback in [defaultFilter, "Dual-Band Ha/OIII", "UV/IR-Cut"] where !options.contains(fallback) {
            options.append(fallback)
        }
        return options
    }

    var body: some View {
        let nv = nightVision
        let quickChoices: [(label: String, minutes: Int)] = [
            ("+15m", 15),
            ("+30m", 30),
            ("+1h", 60),
            ("+2h", 120)
        ]

        NavigationStack {
            ZStack {
                AstroCanvasBackground(nightVision: nv)

                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(target.name)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                        Text("\(target.catalogID) · \(activeRig.name) · Bortle \(bortleClass)")
                            .font(.caption2)
                            .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                    }

                    Picker("Quick Add Mode", selection: $mode) {
                        ForEach(QuickMode.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .id("quick-add-seg-\(nv)")

                    if mode == .preset {
                        HStack(spacing: 8) {
                            ForEach(quickChoices, id: \.minutes) { item in
                                let picked = selectedPresetMinutes == item.minutes
                                Button {
                                    selectedPresetMinutes = item.minutes
                                } label: {
                                    Text(item.label)
                                        .font(.subheadline.weight(.bold))
                                        .monospacedDigit()
                                        .foregroundStyle(
                                            picked
                                                ? (nv ? Color.black : AstroTheme.obsidianBase)
                                                : AstroTheme.primaryText(nightVision: nv)
                                        )
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .background(
                                            picked
                                                ? (nv ? AstroTheme.redPrimary : AstroTheme.accent(nightVision: false))
                                                : (nv ? Color.black : AstroTheme.subtleSurface(nightVision: false)),
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.6)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("FRAMES")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                                TextField("60", text: $framesText)
                                    .keyboardType(.numberPad)
                                    .font(.subheadline.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                    .padding(10)
                                    .background(nv ? Color.black : AstroTheme.subtleSurface(nightVision: false), in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.6))
                            }

                            Text("×")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                                .padding(.top, 14)

                            VStack(alignment: .leading, spacing: 4) {
                                Text("EXPOSURE (SEC)")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                                TextField("30", text: $exposureSecText)
                                    .keyboardType(.decimalPad)
                                    .font(.subheadline.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                    .padding(10)
                                    .background(nv ? Color.black : AstroTheme.subtleSurface(nightVision: false), in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.6))
                            }
                        }
                    }

                    // Filter selection
                    VStack(alignment: .leading, spacing: 6) {
                        Text("FILTER")
                            .font(.system(size: 9.5, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(filterOptions, id: \.self) { option in
                                    let picked = selectedFilter == option
                                    Button {
                                        selectedFilter = option
                                    } label: {
                                        Text(option)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(
                                                picked
                                                    ? AstroTheme.primaryText(nightVision: nv)
                                                    : AstroTheme.secondaryText(nightVision: nv)
                                            )
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(
                                                picked
                                                    ? (nv ? AstroTheme.redBorder : AstroTheme.graphiteElevated)
                                                    : (nv ? Color.black : AstroTheme.subtleSurface(nightVision: false)),
                                                in: Capsule()
                                            )
                                            .overlay(
                                                Capsule().stroke(
                                                    picked
                                                        ? (nv ? AstroTheme.redPrimary : Color.white.opacity(0.26))
                                                        : AstroTheme.hairline(nightVision: nv),
                                                    lineWidth: 0.6
                                                )
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    // Live summary
                    HStack {
                        Text("ADDING TO SESSION LOG")
                            .font(.system(size: 9.5, weight: .semibold))
                            .tracking(0.5)
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                        Spacer()
                        Text(IntegrationRecommender.formatDuration(minutes: max(0, computedMinutes)))
                            .font(.subheadline.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.accent(nightVision: nv))
                    }
                    .padding(12)
                    .instrumentCard(nightVision: nv, cornerRadius: 10)

                    Spacer()
                }
                .padding(18)
            }
            .navigationTitle("Quick Add Integration")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let mins = max(1, computedMinutes)
                        let frames = (mode == .frames) ? Int(framesText.trimmingCharacters(in: .whitespaces)) : nil
                        let expSec = (mode == .frames) ? Double(exposureSecText.trimmingCharacters(in: .whitespaces)) : nil
                        onAdd(mins, frames, expSec, selectedFilter)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(AstroTheme.accent(nightVision: nv))
                    .disabled(computedMinutes <= 0)
                }
            }
            .toolbarBackground(AstroTheme.canvas(nightVision: nv), for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        }
    }
}
