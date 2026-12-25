import SwiftUI
import UIKit

/// Tab 4 — Offline Imaging Session Logger + CSV/Share Card,
/// Equipment FOV Profiles, Saved Dark-Sky Locations, Smart Darkness/Bz/Cloud Alerts, and Attributions.
struct RigAndLogView: View {
    @Bindable var viewModel: DashboardViewModel

    @State private var sessionStore = SessionLogStore.shared
    @State private var showRigEditor = false
    @State private var editingRig: RigProfile?
    @State private var showLocationPicker = false
    @State private var showMeteorCalendar = false

    @State private var showSessionEditor = false
    @State private var editingSession: ImagingSession?
    @State private var selectedSession: ImagingSession?
    @State private var cachedGeomagLat: Double = 45.0
    @State private var cachedHorizonRequiredKp: Double = 5.0
    @State private var cachedShowerPreviews: [CachedShowerPreview] = []

    private struct CachedShowerPreview: Identifiable {
        let id: String
        let shower: MeteorShower
        let activeRangeLabel: String
        let bestTime: String
        let peakLabel: String
        let isTonight: Bool
    }

    private var alertsDerivedKey: String {
        let loc = viewModel.activeLocation
        let gen = viewModel.snapshot?.generatedAt.timeIntervalSince1970 ?? 0
        let tzID = (viewModel.snapshot?.displayTimeZone ?? loc.localTimeZone).identifier
        let showerIDs = viewModel.upcomingShowers.prefix(3).map(\.id).joined(separator: ",")
        return "\(loc.id)|\(String(format: "%.3f", loc.latitude))|\(String(format: "%.3f", loc.longitude))|\(gen)|\(tzID)|\(showerIDs)"
    }

    private func refreshAlertsDerivedState() {
        let loc = viewModel.activeLocation
        let geomagLat = GeomagneticLocationModel.geomagneticLatitude(
            latitude: loc.latitude,
            longitude: loc.longitude
        )
        cachedGeomagLat = geomagLat
        cachedHorizonRequiredKp = GeomagneticLocationModel.horizonRequiredKp(geomagneticLatitude: geomagLat)

        let displayTZ = viewModel.snapshot?.displayTimeZone ?? loc.localTimeZone
        let refDate = viewModel.snapshot?.generatedAt ?? Date()
        var siteCal = Calendar(identifier: .gregorian)
        siteCal.timeZone = displayTZ

        let nextShowers = Array(viewModel.upcomingShowers.prefix(3))
        cachedShowerPreviews = nextShowers.map { shower in
            let occ = viewModel.showerOccurrences[shower.id]
                ?? shower.relevantOccurrence(
                    at: refDate,
                    latitudeDegrees: loc.latitude,
                    longitudeDegrees: loc.longitude,
                    calendar: siteCal
                )
            let peakStatus = occ.peakStatus(at: refDate, calendar: siteCal)
            let isTonight: Bool = {
                if case .tonight = peakStatus { return true }
                return false
            }()
            return CachedShowerPreview(
                id: shower.id,
                shower: shower,
                activeRangeLabel: occ.activeRangeLabel(timeZone: displayTZ),
                bestTime: viewModel.showerBestViewingTimes[shower.id] ?? "—",
                peakLabel: peakStatus.label(timeZone: displayTZ),
                isTonight: isTonight
            )
        }
    }

    var body: some View {
        let nv = viewModel.nightVisionEnabled

        NavigationStack {
            ZStack {
                AstroCanvasBackground(nightVision: nv)

                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        imagingSessionLogSection(nightVision: nv)

                        InstrumentDivider(nightVision: nv)

                        activeRigSection(nightVision: nv)

                        InstrumentDivider(nightVision: nv)

                        allRigsSection(nightVision: nv)

                        InstrumentDivider(nightVision: nv)

                        savedLocationsSection(nightVision: nv)

                        InstrumentDivider(nightVision: nv)

                        alertsAndShowersSection(nightVision: nv)

                        InstrumentDivider(nightVision: nv)

                        settingsSection(nightVision: nv)

                        InstrumentDivider(nightVision: nv)

                        attributionsSection(nightVision: nv)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Rig & Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        viewModel.toggleNightVision()
                    } label: {
                        Image(systemName: nv ? "eye.fill" : "eye")
                            .foregroundStyle(nv ? AstroTheme.redPrimary : AstroTheme.primaryText(nightVision: false))
                    }
                    .accessibilityLabel(nv ? "Disable Red Night Mode" : "Enable Red Night Mode")
                }
            }
            .toolbarBackground(AstroTheme.canvas(nightVision: nv), for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
            .onChange(of: alertsDerivedKey, initial: true) { _, _ in
                refreshAlertsDerivedState()
            }
            .sheet(isPresented: $showRigEditor) {
                RigEditorView(
                    existingRig: editingRig,
                    nightVision: nv,
                    onSave: { rig in
                        viewModel.saveRig(rig)
                    }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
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
            .sheet(isPresented: $showSessionEditor) {
                SessionLogEditorSheet(
                    existingSession: editingSession,
                    activeRig: viewModel.activeRig,
                    activeLocation: viewModel.activeLocation,
                    defaultSeeingIndex: viewModel.snapshot?.summary.averageSeeing.map { Int($0.rounded()) },
                    nightVision: nv,
                    onSave: { session, image, removedPhoto in
                        sessionStore.upsert(session, photoImage: image, removePhoto: removedPhoto)
                    }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
            .sheet(item: $selectedSession) { session in
                SessionLogDetailSheet(
                    session: session,
                    nightVision: nv,
                    onEdit: {
                        editingSession = session
                        showSessionEditor = true
                    },
                    onDelete: {
                        sessionStore.delete(session)
                    }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
            .onAppear {
                sessionStore.ensureLoaded()
            }
        }
    }

    // MARK: - Offline Imaging Session Logger

    private func imagingSessionLogSection(nightVision nv: Bool) -> some View {
        let sessions = sessionStore.sessions
        let csvURL = sessions.isEmpty ? nil : sessionStore.csvExportURL

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("IMAGING SESSION LOG")
                    .font(.caption2.weight(.semibold))
                    .tracking(1.0)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))

                if !sessions.isEmpty {
                    Text(String(format: "%.1fh total", sessionStore.totalLoggedHours))
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                }

                Spacer()

                if let csvURL {
                    ShareLink(item: csvURL) {
                        Label("CSV", systemImage: "square.and.arrow.up")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(AstroTheme.secondaryAccent(nightVision: nv))
                    }
                }

                Button {
                    editingSession = nil
                    showSessionEditor = true
                } label: {
                    Label("Log", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AstroTheme.accent(nightVision: nv))
                }
            }

            if sessions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("No imaging sessions logged yet.")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                    Text("Record targets from the 12,500+ OpenNGC catalog, compute sub-exposure integration totals, attach stacked photos, export CSV logs, and generate dark Share Cards.")
                        .font(.caption2)
                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                        .fixedSize(horizontal: false, vertical: true)

                    Button {
                        editingSession = nil
                        showSessionEditor = true
                    } label: {
                        Label("Log Your First Session", systemImage: "plus.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AstroTheme.accent(nightVision: nv))
                            .padding(.top, 2)
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .instrumentCard(nightVision: nv, cornerRadius: 14)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(sessions.enumerated()), id: \.element.id) { idx, session in
                        Button {
                            selectedSession = session
                        } label: {
                            HStack(spacing: 12) {
                                SessionThumbnailView(
                                    session: session,
                                    photoRevision: sessionStore.photoRevision,
                                    nightVision: nv
                                )

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(session.targetName)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                            .lineLimit(1)
                                        Spacer()
                                        Text(session.formattedIntegration)
                                            .font(.caption.weight(.bold))
                                            .monospacedDigit()
                                            .foregroundStyle(AstroTheme.accent(nightVision: nv))
                                    }

                                    Text("\(AstroTimeFormat.shortDate(session.date)) · \(session.filterUsed) · B\(session.bortleClass)")
                                        .font(.caption2)
                                        .monospacedDigit()
                                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                                        .lineLimit(1)

                                    if let subs = session.subExposureSummary {
                                        Text("\(subs) · \(session.rigName)")
                                            .font(.system(size: 10))
                                            .monospacedDigit()
                                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                                            .lineLimit(1)
                                    }
                                }

                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                            }
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Edit") {
                                editingSession = session
                                showSessionEditor = true
                            }
                            Button("Delete", role: .destructive) {
                                sessionStore.delete(session)
                            }
                        }

                        if idx < sessions.count - 1 {
                            InstrumentDivider(nightVision: nv)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .instrumentCard(nightVision: nv, cornerRadius: 14)
            }
        }
    }

    // MARK: - Active Rig Controls

    private func activeRigSection(nightVision nv: Bool) -> some View {
        let rig = viewModel.activeRig

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("ACTIVE RIG")
                    .font(.caption2.weight(.semibold))
                    .tracking(1.0)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                Spacer()
                Button("Edit") {
                    editingRig = rig
                    showRigEditor = true
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(AstroTheme.accent(nightVision: nv))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(rig.name)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                Text(String(format: "%.0f mm aperture  ·  %.0f mm FL  ·  f/%.1f  ·  FOV %@",
                            rig.apertureMm, rig.focalLengthMm, rig.focalRatio, rig.formattedFOV))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
            }

            // Dual-mode toggle for Seestar S50 Pro
            if rig.supportsDualMode {
                VStack(alignment: .leading, spacing: 6) {
                    Text("OPTICS MODE")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                    Picker("Optics Mode", selection: Binding(
                        get: { viewModel.activeRig.activeOpticsMode },
                        set: { viewModel.setActiveRigOpticsMode($0) }
                    )) {
                        Text(rig.telephotoModeLabel).tag(SeestarOpticsMode.telephoto)
                        Text(rig.wideAngleModeLabel).tag(SeestarOpticsMode.wideAngle)
                    }
                    .pickerStyle(.segmented)
                    .id("optics-seg-\(nv)")
                }
            }

            // Mount mode toggle & field rotation note
            VStack(alignment: .leading, spacing: 6) {
                Text("MOUNT MODE")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                Picker("Mount Mode", selection: Binding(
                    get: { viewModel.activeRig.mountMode },
                    set: { viewModel.setActiveRigMountMode($0) }
                )) {
                    ForEach(MountMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .id("mount-seg-\(nv)")

                Text(rig.mountMode.fieldRotationNote)
                    .font(.caption2)
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                    .padding(.top, 2)
            }

            // Built-in Filters
            if !rig.builtInFilters.isEmpty {
                HStack(spacing: 8) {
                    Text("FILTERS")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                    ForEach(rig.builtInFilters, id: \.self) { filter in
                        Text(filter)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(AstroTheme.subtleSurface(nightVision: nv), in: Capsule())
                            .overlay(Capsule().stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.6))
                    }
                }
            }
        }
    }

    // MARK: - Rig Profile List

    private func allRigsSection(nightVision nv: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("EQUIPMENT PROFILES")
                    .font(.caption2.weight(.semibold))
                    .tracking(1.0)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                Spacer()
                Button {
                    editingRig = nil
                    showRigEditor = true
                } label: {
                    Label("Add Rig", systemImage: "plus")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AstroTheme.accent(nightVision: nv))
                }
            }
            .padding(.bottom, 4)

            ForEach(Array(viewModel.rigProfiles.enumerated()), id: \.element.id) { index, rig in
                Button {
                    viewModel.selectRig(rig)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rig.name)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                            Text(rig.formattedSummary)
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                        }
                        Spacer()
                        if rig.id == viewModel.activeRigId {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(AstroTheme.accent(nightVision: nv))
                        }
                    }
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Edit") {
                        editingRig = rig
                        showRigEditor = true
                    }
                    if viewModel.rigProfiles.count > 1 {
                        Button("Delete", role: .destructive) {
                            viewModel.deleteRig(rig)
                        }
                    }
                }

                if index < viewModel.rigProfiles.count - 1 {
                    InstrumentDivider(nightVision: nv)
                }
            }
        }
    }

    // MARK: - Saved Dark-Sky Locations & Bortle Manual Override

    private func savedLocationsSection(nightVision nv: Bool) -> some View {
        let loc = viewModel.activeLocation

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("DARK-SKY LOCATIONS")
                    .font(.caption2.weight(.semibold))
                    .tracking(1.0)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                Spacer()
                Button {
                    showLocationPicker = true
                } label: {
                    Label("Add / GPS", systemImage: "plus")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AstroTheme.accent(nightVision: nv))
                }
            }

            // Bortle Class & SQM Manual Override Card
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("SITE SKY QUALITY (BORTLE)")
                        .font(.system(size: 9.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                    Spacer()
                    if loc.isBortleManualOverride {
                        Button("Reset to GPS Est.") {
                            viewModel.resetBortleToEstimate()
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AstroTheme.accent(nightVision: nv))
                    } else {
                        Text("AUTO GPS ESTIMATE")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                    }
                }

                Stepper(value: Binding(
                    get: { viewModel.activeLocation.bortleClass },
                    set: { viewModel.updateBortleClass($0) }
                ), in: 1...9) {
                    HStack(spacing: 8) {
                        Text("Bortle \(loc.bortleClass)")
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                        Text(String(format: "SQM %.1f est.", loc.estimatedSQM))
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(AstroTheme.subtleSurface(nightVision: nv), in: Capsule())
                            .overlay(Capsule().stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.6))
                    }
                }
                .tint(AstroTheme.accent(nightVision: nv))

                Text("\(loc.bortleDescription) · \(loc.milkyWayVisibilityNote)")
                    .font(.caption2)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
            }
            .padding(12)
            .instrumentCard(nightVision: nv, cornerRadius: 12)

            // Offline Cache Status Row
            HStack {
                Text("OFFLINE CACHE")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                Spacer()
                Text(viewModel.formattedFullLastUpdated.map { "Updated \($0)" } ?? "Not cached yet")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
            }
            .padding(.top, 2)

            // Pinned Current GPS row (separate from starred Saved Sites)
            Button {
                Task { await viewModel.useCurrentLocation() }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Image(systemName: "location.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(AstroTheme.accent(nightVision: nv))
                            Text(viewModel.currentGPSLocation?.name ?? "Current GPS")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                        }
                        if let gps = viewModel.currentGPSLocation {
                            Text("\(gps.coordinateSummary)  ·  Bortle \(gps.bortleClass)")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                        } else {
                            Text("Tap to locate via GPS")
                                .font(.caption2)
                                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                        }
                    }
                    Spacer()
                    if viewModel.activeLocation.isCurrentLocation {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(AstroTheme.accent(nightVision: nv))
                    }
                }
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !viewModel.savedLocations.isEmpty {
                InstrumentDivider(nightVision: nv)
            }

            ForEach(Array(viewModel.savedLocations.enumerated()), id: \.element.id) { index, site in
                HStack(spacing: 10) {
                    Button {
                        viewModel.selectLocation(site)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(site.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                Text("\(site.coordinateSummary)  ·  Bortle \(site.bortleClass)")
                                    .font(.caption2)
                                    .monospacedDigit()
                                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                            }
                            Spacer()
                            if site.representsSameSite(as: viewModel.activeLocation) {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(AstroTheme.accent(nightVision: nv))
                            }
                        }
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        viewModel.unstarLocation(site)
                    } label: {
                        Image(systemName: "star.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(nv ? AstroTheme.redPrimary : AstroTheme.amberMarginal)
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(site.name) from Saved Sites")
                }
                .contextMenu {
                    Button("Remove", role: .destructive) {
                        viewModel.unstarLocation(site)
                    }
                }

                if index < viewModel.savedLocations.count - 1 {
                    InstrumentDivider(nightVision: nv)
                }
            }
        }
    }

    // MARK: - Alerts & Notifications (Aurora + Solar Wind Bz + Cloud Gating + Showers)

    private func alertsAndShowersSection(nightVision nv: Bool) -> some View {
        let loc = viewModel.activeLocation
        let geomagLat = cachedGeomagLat
        let horizonRequiredKp = cachedHorizonRequiredKp
        let shortSiteName = loc.name.split(separator: ",").first.map(String.init) ?? loc.name

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("ALERTS & NOTIFICATIONS")
                    .font(.caption2.weight(.semibold))
                    .tracking(1.0)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                Spacer()
                Button("Full Calendar") {
                    showMeteorCalendar = true
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(AstroTheme.accent(nightVision: nv))
            }

            // Glass Alerts Card: Automatic Location-Aware Aurora + Meteor + Clear Sky + Test
            VStack(alignment: .leading, spacing: 14) {
                // 1. Aurora Visibility Alert (fully automatic, location-aware)
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: Binding(
                        get: { viewModel.alertPreferences.auroraAlerts },
                        set: { enabled in
                            Task {
                                await viewModel.updateAlertPreference { $0.auroraAlerts = enabled }
                            }
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Image(systemName: "sparkles")
                                    .font(.caption)
                                    .foregroundStyle(AstroTheme.accent(nightVision: nv))
                                Text("Aurora Visibility Alert")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                            }
                            Text(String(format: "Auto-tuned for %@ (~Kp %.1f+ horizon · %.0f° mag): notifies only when dark, local visibility reaches 3/5 Possible+ (NOAA OVATION + sustained southward Bz ≤ −5 nT), and clouds stay clear.", shortSiteName, horizonRequiredKp, abs(geomagLat)))
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(AstroTheme.accent(nightVision: nv))
                }

                InstrumentDivider(nightVision: nv)

                // 2. Meteor Shower Peak Alerts
                Toggle(isOn: Binding(
                    get: { viewModel.alertPreferences.meteorShowerAlerts },
                    set: { enabled in
                        Task {
                            await viewModel.updateAlertPreference { $0.meteorShowerAlerts = enabled }
                        }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Image(systemName: "star.leadinghalf.filled")
                                .font(.caption)
                                .foregroundStyle(AstroTheme.secondaryAccent(nightVision: nv))
                            Text("Meteor Shower Peak Alerts")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                        }
                        Text("24h prior & peak evening at 6:00 PM with ZHR & best AM/PM viewing time")
                            .font(.caption2)
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(AstroTheme.accent(nightVision: nv))

                InstrumentDivider(nightVision: nv)

                // 3. Send Test Notification Button + Permission Feedback
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        Task { await viewModel.sendTestNotification() }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "bell.badge.fill")
                                .font(.caption.weight(.semibold))
                            Text("Send Test Notification")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text("2s preview")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                        }
                        .foregroundStyle(nv ? AstroTheme.redPrimary : AstroTheme.primaryText(nightVision: false))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            nv ? Color.black : AstroTheme.graphiteElevated.opacity(0.92),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(
                                    nv ? AstroTheme.redPrimary.opacity(0.75) : Color.white.opacity(0.16),
                                    lineWidth: nv ? 0.85 : 0.5
                                )
                        )
                    }
                    .buttonStyle(.plain)

                    if let feedback = viewModel.testNotificationStatus {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(AstroTheme.accent(nightVision: nv))
                            Text(feedback)
                                .font(.caption2)
                                .foregroundStyle(AstroTheme.accent(nightVision: nv))
                        }
                    }

                    if let notice = viewModel.alertNotice {
                        HStack(spacing: 8) {
                            Text(notice)
                                .font(.caption2)
                                .foregroundStyle(AstroTheme.warningColor(nightVision: nv))
                            Spacer()
                            if viewModel.notificationAuthState == .denied,
                               let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                                Link("Settings", destination: settingsURL)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(AstroTheme.accent(nightVision: nv))
                            }
                        }
                    } else if viewModel.pendingAlertsCount > 0 {
                        Text("\(viewModel.pendingAlertsCount) local alerts scheduled")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                    }
                }
            }
            .padding(14)
            .instrumentCard(nightVision: nv, cornerRadius: 14)

            // Compact preview of next 3 annual showers with active range, local peak status & AM/PM best time
            VStack(spacing: 0) {
                ForEach(Array(cachedShowerPreviews.enumerated()), id: \.element.id) { idx, preview in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(preview.shower.name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                            Text("\(preview.activeRangeLabel) · Best ~\(preview.bestTime)")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(preview.peakLabel)
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(
                                    preview.isTonight
                                        ? AstroTheme.accent(nightVision: nv)
                                        : AstroTheme.primaryText(nightVision: nv)
                                )
                            Text("ZHR \(preview.shower.zhr)")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.secondaryAccent(nightVision: nv))
                        }
                    }
                    .padding(.vertical, 9)

                    if idx < cachedShowerPreviews.count - 1 {
                        InstrumentDivider(nightVision: nv)
                    }
                }
            }
            .padding(.horizontal, 12)
            .instrumentCard(nightVision: nv, cornerRadius: 12)
        }
    }

    // MARK: - Settings

    private func settingsSection(nightVision nv: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("SETTINGS")
                .font(.caption2.weight(.semibold))
                .tracking(1.0)
                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))

            Toggle(isOn: Binding(
                get: { viewModel.nightVisionEnabled },
                set: { viewModel.setNightVision($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Red Night Mode")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                    Text("Pure #000000 canvas with #FF3B30 high-contrast red telemetry")
                        .font(.caption2)
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                }
            }
            .tint(AstroTheme.redPrimary)

            InstrumentDivider(nightVision: nv)

            VStack(alignment: .leading, spacing: 6) {
                Text("UNITS")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                Picker("Units", selection: Binding(
                    get: { viewModel.unitSystem },
                    set: { viewModel.setUnitSystem($0) }
                )) {
                    ForEach(UnitSystem.allCases) { unit in
                        Text(unit.rawValue).tag(unit)
                    }
                }
                .pickerStyle(.segmented)
                .id("units-seg-\(nv)")
            }

            InstrumentDivider(nightVision: nv)

            Button {
                Task { await viewModel.clearCache() }
            } label: {
                HStack {
                    Text("Clear Offline Forecast Cache")
                        .font(.subheadline)
                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                    Spacer()
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                }
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Catalog & Data Attributions (Req 10)

    private func attributionsSection(nightVision nv: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("CATALOG & DATA ATTRIBUTIONS")
                .font(.caption2.weight(.semibold))
                .tracking(1.0)
                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))

            VStack(alignment: .leading, spacing: 10) {
                attributionRow(
                    title: "HYG Star Database v4.4 (Astronexus)",
                    detail: "15,597 offline stars ≤ mag 7.0 with B-V color indices. Licensed under CC BY-SA-4.0.",
                    nightVision: nv
                )
                InstrumentDivider(nightVision: nv)
                attributionRow(
                    title: "OpenNGC Deep-Sky Catalog (Mattia Verga)",
                    detail: "12,588 offline Messier, Caldwell, NGC & IC objects with dimensions & position angles. Licensed under CC BY-SA-4.0.",
                    nightVision: nv
                )
                InstrumentDivider(nightVision: nv)
                attributionRow(
                    title: "NOAA Space Weather Prediction Center (SWPC)",
                    detail: "OVATION Prime 30-Minute Aurora Forecast grid & polar imagery, Planetary Kp Index, and DSCOVR Real-Time Solar Wind IMF Bz.",
                    nightVision: nv
                )
                InstrumentDivider(nightVision: nv)
                attributionRow(
                    title: "NASA GIBS (VIIRS Black Marble)",
                    detail: "NASA Earthdata GIBS VIIRS Black Marble nighttime lights tile overlay (public domain) paired with offline Bortle estimation.",
                    nightVision: nv
                )
                InstrumentDivider(nightVision: nv)
                attributionRow(
                    title: "Open-Meteo & 7Timer! ASTRO",
                    detail: "Multi-layer cloud cover, dew point, wind, atmospheric seeing, and transparency forecasts.",
                    nightVision: nv
                )
            }
            .padding(12)
            .instrumentCard(nightVision: nv, cornerRadius: 12)
        }
    }

    private func attributionRow(title: String, detail: String, nightVision nv: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
            Text(detail)
                .font(.caption2)
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Asynchronously loads and displays a pre-downsampled (~240 px) session thumbnail without blocking scrolling.
private struct SessionThumbnailView: View {
    let session: ImagingSession
    let photoRevision: Int
    let nightVision: Bool

    @State private var thumbnail: UIImage?

    var body: some View {
        let displayImage = thumbnail ?? SessionLogStore.shared.cachedThumbnail(for: session)

        Group {
            if let displayImage {
                Image(uiImage: displayImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(AstroTheme.hairline(nightVision: nightVision), lineWidth: 0.6)
                    )
            } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(AstroTheme.subtleSurface(nightVision: nightVision))
                    .frame(width: 48, height: 48)
                    .overlay {
                        Image(systemName: "sparkles")
                            .font(.subheadline)
                            .foregroundStyle(AstroTheme.secondaryAccent(nightVision: nightVision))
                    }
            }
        }
        .task(id: "\(session.photoFilename ?? "none")-\(photoRevision)") {
            guard session.photoFilename != nil else {
                thumbnail = nil
                return
            }
            if let cached = SessionLogStore.shared.cachedThumbnail(for: session) {
                thumbnail = cached
                return
            }
            let loaded = await SessionLogStore.shared.loadThumbnailAsync(for: session)
            if !Task.isCancelled {
                thumbnail = loaded
            }
        }
    }
}

#Preview {
    RigAndLogView(viewModel: .preview())
        .preferredColorScheme(.dark)
}
