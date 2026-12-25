import SwiftUI

// MARK: - Precomputed Static Geometry & Per-Ephemeris Cache (Zero Trig Per Frame)

private enum SkyStaticGeometry {
    static let ring60Vectors: [SkyVector3] = buildRing(altitudeDeg: 60)
    static let ring30Vectors: [SkyVector3] = buildRing(altitudeDeg: 30)
    static let ring0Vectors: [SkyVector3] = buildRing(altitudeDeg: 0)
    static let ringMinus30Vectors: [SkyVector3] = buildRing(altitudeDeg: -30)

    struct TerrainPair: Sendable {
        let base: SkyVector3
        let crest: SkyVector3
    }

    /// Distant misty mountain ridge (1.1°...4.2° altitude) for natural aerial perspective.
    static let distantMountainPairs: [TerrainPair] = stride(from: 0.0, through: 360.0, by: 1.5).map { az in
        let rad = az * .pi / 180.0
        let h = 2.15
            + 0.88 * sin(rad * 2.0 + 0.85)
            + 0.62 * cos(rad * 5.0 - 0.55)
            + 0.42 * sin(rad * 9.0 + 1.65)
            + 0.24 * cos(rad * 17.0 - 0.35)
            + 0.14 * sin(rad * 29.0 + 0.90)
        let crestAlt = max(0.85, min(4.35, h))
        return TerrainPair(
            base: SkyProjection.worldVector(altitudeDeg: -0.35, azimuthDeg: az),
            crest: SkyProjection.worldVector(altitudeDeg: crestAlt, azimuthDeg: az)
        )
    }

    /// Closer foreground hills silhouette (0.25°...2.2° altitude) anchored smoothly at 0°.
    static let foregroundTerrainPairs: [TerrainPair] = stride(from: 0.0, through: 360.0, by: 1.5).map { az in
        let rad = az * .pi / 180.0
        let h = 1.05
            + 0.52 * sin(rad * 3.0 + 2.15)
            + 0.36 * cos(rad * 7.0 - 1.10)
            + 0.22 * sin(rad * 13.0 + 0.40)
            + 0.12 * cos(rad * 23.0 + 1.25)
            + 0.07 * sin(rad * 37.0 - 0.60)
        let crestAlt = max(0.22, min(2.35, h))
        return TerrainPair(
            base: SkyProjection.worldVector(altitudeDeg: -0.35, azimuthDeg: az),
            crest: SkyProjection.worldVector(altitudeDeg: crestAlt, azimuthDeg: az)
        )
    }

    /// Subtle atmospheric ground-fog ribbon spanning -0.25° to +2.4° along the 360° horizon.
    static let groundFogPairs: [TerrainPair] = stride(from: 0.0, through: 360.0, by: 3.0).map { az in
        let rad = az * .pi / 180.0
        let topAlt = 2.1 + 0.45 * sin(rad * 4.0 + 0.5)
        return TerrainPair(
            base: SkyProjection.worldVector(altitudeDeg: -0.20, azimuthDeg: az),
            crest: SkyProjection.worldVector(altitudeDeg: topAlt, azimuthDeg: az)
        )
    }

    struct CompassMarker: Sendable {
        let label: String
        let isCardinal: Bool
        let vector: SkyVector3
    }

    static let compassMarkers: [CompassMarker] = [
        ("N", 0.0, true), ("NE", 45.0, false),
        ("E", 90.0, true), ("SE", 135.0, false),
        ("S", 180.0, true), ("SW", 225.0, false),
        ("W", 270.0, true), ("NW", 315.0, false)
    ].map { label, az, isCardinal in
        CompassMarker(
            label: label,
            isCardinal: isCardinal,
            vector: SkyProjection.worldVector(altitudeDeg: 0, azimuthDeg: az)
        )
    }

    private static func buildRing(altitudeDeg: Double) -> [SkyVector3] {
        stride(from: 0.0, through: 360.0, by: 4.0).map { az in
            SkyProjection.worldVector(altitudeDeg: altitudeDeg, azimuthDeg: az)
        }
    }
}

private struct SkyCachedPlanet: Sendable {
    let body: SolarSystemBody
    let coordinate: EquatorialCoordinate
    let diameterArcmin: Double
    let altitude: Double
    let worldVector: SkyVector3
}

private struct SkyCachedMilkyWayPuff: Sendable {
    let worldVector: SkyVector3
    let worldTangent: SkyVector3
    let tanAngularRadius: Double
    let intensity: Double
    let layer: MilkyWayCloudPuff.Layer
    let elongation: Double
    let tiltOffsetRad: Double
    let spriteVariant: Int
}

private struct SkyEphemerisFrameCache: Sendable {
    let date: Date
    let bortleClass: Int
    let eqToNWU: SkyEquatorialTransform
    let milkyWayPuffs: [SkyCachedMilkyWayPuff]
    let planets: [SkyCachedPlanet]
    let moon: MoonInfo
    let moonWorldVector: SkyVector3
    let sunWorldVector: SkyVector3

    static func build(date: Date, location: ObservingLocation) -> SkyEphemerisFrameCache {
        let eqToNWU = SkyEquatorialTransform(
            date: date,
            latitudeDegrees: location.latitude,
            longitudeDegrees: location.longitude
        )

        let mwPuffs = SkyCatalog.milkyWayCloudPuffs.map { puff in
            SkyCachedMilkyWayPuff(
                worldVector: eqToNWU.toWorldNWU(puff.equatorialVector),
                worldTangent: eqToNWU.toWorldNWU(puff.tangentEquatorial),
                tanAngularRadius: tan(puff.angularRadiusDeg * .pi / 180.0),
                intensity: puff.intensity,
                layer: puff.layer,
                elongation: puff.elongation,
                tiltOffsetRad: puff.tiltOffsetRad,
                spriteVariant: puff.spriteVariant
            )
        }

        let planets: [SkyCachedPlanet] = SkyCatalog.planets.compactMap { body in
            guard let ephem = AstronomyEngine.planetEphemeris(planetKey: body.planetKey, for: date) else {
                return nil
            }
            let horiz = AstronomyEngine.horizontalCoordinate(
                for: ephem.coordinate,
                at: date,
                latitudeDegrees: location.latitude,
                longitudeDegrees: location.longitude
            )
            return SkyCachedPlanet(
                body: body,
                coordinate: ephem.coordinate,
                diameterArcmin: ephem.diameterArcmin,
                altitude: horiz.altitude,
                worldVector: SkyProjection.worldVector(altitudeDeg: horiz.altitude, azimuthDeg: horiz.azimuth)
            )
        }

        let moon = AstronomyEngine.moonInfo(
            for: date,
            latitudeDegrees: location.latitude,
            longitudeDegrees: location.longitude
        )
        let moonVec = SkyProjection.worldVector(
            altitudeDeg: moon.currentPosition.altitude,
            azimuthDeg: moon.currentPosition.azimuth
        )

        let sunPos = AstronomyEngine.sunPosition(
            for: date,
            latitudeDegrees: location.latitude,
            longitudeDegrees: location.longitude
        )
        let sunVec = SkyProjection.worldVector(
            altitudeDeg: sunPos.altitude,
            azimuthDeg: sunPos.azimuth
        )

        return SkyEphemerisFrameCache(
            date: date,
            bortleClass: location.bortleClass,
            eqToNWU: eqToNWU,
            milkyWayPuffs: mwPuffs,
            planets: planets,
            moon: moon,
            moonWorldVector: moonVec,
            sunWorldVector: sunVec
        )
    }
}

/// Tab 2 — Realistic Stellarium-Inspired Deep-Sky Star Chart & AR Sky Map.
/// Combines 60Hz CoreMotion + touch-drag panning with a 3×3 matrix-accelerated SwiftUI `Canvas`
/// rendering a deep #03060E atmospheric dome with Bortle/moonlight horizon glow, HYG v4.4 blackbody
/// stars with extinction & diffraction flares, 47 ultra-thin constellations, procedural multi-layered
/// Milky Way dust/dark-rift clouds, soft OpenNGC DSOs, Solar System planets (with zoomed Saturn rings),
/// accurate phase-shaded Moon with earthshine, and layered mountain horizon silhouettes.
struct SkyMapView: View {
    @Bindable var viewModel: DashboardViewModel
    var isActiveTab: Bool = true

    @Environment(\.scenePhase) private var scenePhase

    @State private var motion = SkyMotionController()
    @State private var userWantsMotion = true
    @State private var arCameraEnabled = false
    @State private var arCameraAvailable = true
    @State private var showConstellations = true
    @State private var showDeepSky = true
    @State private var selectedObject: SkyObjectSelection?
    @State private var ephemerisCache: SkyEphemerisFrameCache?
    @State private var renderSprites: SkyRenderSprites? = SkyRenderSprites.cachedIfReady

    private var shouldRunLive: Bool {
        isActiveTab && scenePhase == .active
    }

    var body: some View {
        let nv = viewModel.nightVisionEnabled

        ZStack {
            // 1. Base Backdrop: Pure Black (Red Night Mode) or Deep Zenith Indigo-Navy (#03060E)
            //    (The live 3D camera-aligned atmospheric sky dome, Bortle horizon glow, and moonlight
            //     scatter render inside the 60fps Canvas so they tilt & track seamlessly.)
            if nv {
                Color.black.ignoresSafeArea()
            } else {
                AstroTheme.skyZenithNavy.ignoresSafeArea()
            }

            if arCameraEnabled && arCameraAvailable {
                ARCameraPreviewView(isRunning: shouldRunLive) { available in
                    arCameraAvailable = available
                    if !available {
                        arCameraEnabled = false
                    }
                }
                .ignoresSafeArea()
                .overlay {
                    if nv {
                        Color(red: 0.45, green: 0.0, blue: 0.0)
                            .opacity(0.65)
                            .blendMode(.multiply)
                            .ignoresSafeArea()
                    } else {
                        AstroTheme.skyZenithNavy
                            .opacity(0.36)
                            .ignoresSafeArea()
                    }
                }
            }

            // 2. Full-bleed 60fps Interactive Sky Canvas (isolated child view so 60Hz motion
            //    updates never invalidate outer HUD chrome or AR camera views)
            if let cache = ephemerisCache {
                SkyCanvasViewportView(
                    motion: motion,
                    ephemerisCache: cache,
                    renderSprites: renderSprites,
                    targetReports: viewModel.snapshot?.targetReports ?? [],
                    nightVision: nv,
                    arCameraActive: arCameraEnabled && arCameraAvailable,
                    showConstellations: showConstellations,
                    showDeepSky: showDeepSky,
                    selectedObject: $selectedObject
                )
                .ignoresSafeArea()
            }

            // 3. Safe-Area HUD Overlays
            VStack(spacing: 0) {
                topOverlayBar(nightVision: nv)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                Spacer()

                if selectedObject == nil {
                    SkyDragHintOverlay(motion: motion, nightVision: nv)
                        .padding(.bottom, 12)
                }
            }
        }
        .onAppear {
            SkyCatalogStore.shared.ensureLoaded()
            TargetCatalogStore.shared.ensureLoaded()
            rebuildEphemerisCache()
            syncMotionLifecycle()
        }
        .onDisappear {
            motion.stop()
            arCameraEnabled = false
        }
        .onChange(of: shouldRunLive) { _, active in
            if active {
                rebuildEphemerisCache()
            } else {
                motion.stop()
            }
            syncMotionLifecycle()
        }
        .onChange(of: "\(viewModel.activeLocation.id)|\(String(format: "%.4f", viewModel.activeLocation.latitude))|\(String(format: "%.4f", viewModel.activeLocation.longitude))") { _, _ in
            rebuildEphemerisCache()
        }
        .onChange(of: viewModel.activeLocation.bortleClass) { _, _ in
            rebuildEphemerisCache()
        }
        .task {
            if renderSprites == nil {
                let loaded = await SkyRenderSprites.loadAsync()
                if !Task.isCancelled {
                    renderSprites = loaded
                }
            }
        }
        .task(id: shouldRunLive) {
            // Only tick sidereal sky ephemeris while Sky tab is visible & foregrounded.
            guard shouldRunLive else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled else { break }
                rebuildEphemerisCache()
            }
        }
        .sheet(item: $selectedObject) { selection in
            SkyObjectQuickInfoSheet(
                selection: selection,
                ephemerisDate: ephemerisCache?.date ?? Date(),
                viewModel: viewModel
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private func syncMotionLifecycle() {
        if shouldRunLive && userWantsMotion && motion.motionAvailable {
            motion.start()
        } else {
            motion.stop()
        }
    }

    private func rebuildEphemerisCache() {
        ephemerisCache = SkyEphemerisFrameCache.build(date: Date(), location: viewModel.activeLocation)
    }

    // MARK: - Top Telemetry & Floating Control Pill

    private func topOverlayBar(nightVision nv: Bool) -> some View {
        HStack(alignment: .center, spacing: 10) {
            // Isolated heading telemetry pill (only re-renders on whole-degree changes)
            SkyHeadingTelemetryPill(motion: motion, nightVision: nv)

            Spacer(minLength: 4)

            // Floating control pill: AR Camera, Constellations, DSOs, Gyro, Night Vision
            HStack(spacing: 1) {
                controlPillButton(
                    systemImage: arCameraEnabled ? "camera.viewfinder" : "sparkles",
                    isActive: arCameraEnabled,
                    nightVision: nv,
                    accessibility: arCameraEnabled ? "Switch to Twilight Navy Star Chart" : "Enable AR Camera Pass-Through"
                ) {
                    withAnimation(.snappy(duration: 0.2)) {
                        arCameraAvailable = true
                        arCameraEnabled.toggle()
                    }
                }

                controlPillButton(
                    systemImage: "point.3.connected.trianglepath.dotted",
                    isActive: showConstellations,
                    nightVision: nv,
                    accessibility: showConstellations ? "Hide constellations and labels" : "Show constellations and labels"
                ) {
                    withAnimation(.snappy(duration: 0.2)) {
                        showConstellations.toggle()
                    }
                }

                controlPillButton(
                    systemImage: "hurricane",
                    isActive: showDeepSky,
                    nightVision: nv,
                    accessibility: showDeepSky ? "Hide Messier and NGC markers" : "Show Messier and NGC markers"
                ) {
                    withAnimation(.snappy(duration: 0.2)) {
                        showDeepSky.toggle()
                    }
                }

                SkyGyroControlButton(
                    motion: motion,
                    nightVision: nv,
                    onToggle: {
                        guard motion.motionAvailable else { return }
                        if motion.isTrackingMotion {
                            userWantsMotion = false
                            motion.stop()
                        } else {
                            userWantsMotion = true
                            motion.start()
                        }
                    }
                )

                controlPillButton(
                    systemImage: nv ? "eye.fill" : "eye",
                    isActive: nv,
                    nightVision: nv,
                    accessibility: nv ? "Disable Red Night Mode" : "Enable Red Night Mode"
                ) {
                    viewModel.toggleNightVision()
                }
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 4)
            .adaptiveGlass(nightVision: nv, in: Capsule(), interactive: true)
        }
    }

    private func controlPillButton(
        systemImage: String,
        isActive: Bool,
        nightVision nv: Bool,
        accessibility: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(
                    isActive
                        ? AstroTheme.accent(nightVision: nv)
                        : AstroTheme.secondaryText(nightVision: nv)
                )
                .frame(width: 32, height: 30)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibility)
    }
}

// MARK: - Narrowly Scoped Child Views (Isolate High-Frequency Motion State)

private struct SkyHeadingTelemetryPill: View {
    let motion: SkyMotionController
    let nightVision: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(motion.hudCompassDirection)
                .font(.caption.weight(.bold))
                .foregroundStyle(AstroTheme.accent(nightVision: nightVision))
                .frame(minWidth: 22, alignment: .leading)

            Text(String(format: "AZ %03d°", motion.hudAzimuthDeg))
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(AstroTheme.primaryText(nightVision: nightVision))

            Text("·")
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))

            Text(String(format: "ALT %+d°", motion.hudAltitudeDeg))
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .adaptiveGlass(nightVision: nightVision, in: Capsule())
    }
}

private struct SkyGyroControlButton: View {
    let motion: SkyMotionController
    let nightVision: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            Image(systemName: motion.isTrackingMotion ? "gyroscope" : "hand.draw")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(
                    motion.isTrackingMotion
                        ? AstroTheme.accent(nightVision: nightVision)
                        : AstroTheme.secondaryText(nightVision: nightVision)
                )
                .frame(width: 32, height: 30)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            motion.motionAvailable
                ? (motion.isTrackingMotion ? "Switch to touch-drag mode" : "Enable live gyro tracking")
                : "Touch-drag sky navigation active"
        )
    }
}

private struct SkyDragHintOverlay: View {
    let motion: SkyMotionController
    let nightVision: Bool

    var body: some View {
        if !motion.isTrackingMotion {
            HStack(spacing: 6) {
                Image(systemName: "hand.point.up.left")
                    .font(.system(size: 10))
                    .foregroundStyle(AstroTheme.accent(nightVision: nightVision))
                Text("Drag to pan · Pinch to zoom · Tap any star, planet, or DSO")
                    .font(.caption2)
            }
            .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .adaptiveGlass(nightVision: nightVision, in: Capsule())
        }
    }
}

// MARK: - Isolated 60fps Canvas & Gesture Viewport

private struct SkyCanvasViewportView: View {
    let motion: SkyMotionController
    let ephemerisCache: SkyEphemerisFrameCache
    let renderSprites: SkyRenderSprites?
    let targetReports: [TargetNightReport]
    let nightVision: Bool
    let arCameraActive: Bool
    let showConstellations: Bool
    let showDeepSky: Bool
    @Binding var selectedObject: SkyObjectSelection?

    @State private var lastDragTranslation: CGSize = .zero
    @State private var pinchBaseFov: Double?

    private var skyStore: SkyCatalogStore { .shared }
    private var targetStore: TargetCatalogStore { .shared }

    private struct HitTarget {
        let point: CGPoint
        let selection: SkyObjectSelection
        let priority: Int
    }

    var body: some View {
        GeometryReader { proxy in
            let viewport = proxy.size

            Canvas { context, size in
                renderSky(into: &context, size: size)
            }
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture()
                    .onEnded { value in
                        handleTap(at: value.location, viewport: viewport)
                    }
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        motion.setInteracting(true)
                        let dx = value.translation.width - lastDragTranslation.width
                        let dy = value.translation.height - lastDragTranslation.height
                        lastDragTranslation = value.translation
                        let degPerPt = motion.verticalFovDeg / max(320.0, Double(viewport.height))
                        motion.applyDragDelta(
                            deltaAzimuth: -Double(dx) * degPerPt,
                            deltaAltitude: Double(dy) * degPerPt
                        )
                    }
                    .onEnded { _ in
                        lastDragTranslation = .zero
                        motion.setInteracting(false)
                    }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        motion.setInteracting(true)
                        if pinchBaseFov == nil {
                            pinchBaseFov = motion.verticalFovDeg
                        }
                        if let base = pinchBaseFov {
                            motion.applyZoomScale(Double(value.magnification), baseFov: base)
                        }
                    }
                    .onEnded { _ in
                        pinchBaseFov = nil
                        motion.setInteracting(false)
                    }
            )
        }
    }

    // MARK: - 60fps Stellarium-Inspired Canvas Rendering

    private func renderSky(into context: inout GraphicsContext, size: CGSize) {
        let nv = nightVision
        let camera = motion.cameraBasis
        let fov = motion.verticalFovDeg
        let isMoving = motion.isActivelyMoving
        let focal = SkyProjection.focalLength(viewportHeight: size.height, verticalFovDeg: fov)
        let eqToNWU = ephemerisCache.eqToNWU
        let bortle = ephemerisCache.bortleClass
        let sprites = renderSprites

        // 0. Camera-Aligned 3D Atmospheric Sky Gradient + Bortle Horizon Glow + Moonlight Scatter
        if !nv && !arCameraActive, let sprites {
            drawAtmosphericSkyDome(
                camera: camera,
                size: size,
                focal: focal,
                bortleClass: bortle,
                sprites: sprites,
                into: &context
            )
        }

        // 1. Procedural Multi-Layered Milky Way Band + Great Rift Dark Dust Lanes
        if !nv && !arCameraActive, let sprites {
            drawProceduralMilkyWay(
                camera: camera,
                size: size,
                focal: focal,
                bortleClass: bortle,
                isMoving: isMoving,
                sprites: sprites,
                into: &context
            )
        }

        // 2. Whisper-Subtle Altitude Guides (30°, 60°) + Minimal Zenith Mark
        drawPrecomputedRing(
            vectors: SkyStaticGeometry.ring60Vectors,
            dashed: true,
            color: nv ? AstroTheme.redGridline.opacity(0.35) : Color.white.opacity(0.042),
            lineWidth: 0.45,
            camera: camera,
            size: size,
            focal: focal,
            into: &context
        )
        drawPrecomputedRing(
            vectors: SkyStaticGeometry.ring30Vectors,
            dashed: true,
            color: nv ? AstroTheme.redGridline.opacity(0.45) : Color.white.opacity(0.058),
            lineWidth: 0.5,
            camera: camera,
            size: size,
            focal: focal,
            into: &context
        )

        // Subtle zenith crosshair
        if let zenithPt = SkyProjection.project(
            worldVector: SkyVector3(x: 0, y: 0, z: 1),
            camera: camera,
            viewportSize: size,
            focalLength: focal
        ) {
            var cross = Path()
            cross.move(to: CGPoint(x: zenithPt.x - 4.5, y: zenithPt.y))
            cross.addLine(to: CGPoint(x: zenithPt.x + 4.5, y: zenithPt.y))
            cross.move(to: CGPoint(x: zenithPt.x, y: zenithPt.y - 4.5))
            cross.addLine(to: CGPoint(x: zenithPt.x, y: zenithPt.y + 4.5))
            context.stroke(
                cross,
                with: .color(AstroTheme.tertiaryText(nightVision: nv).opacity(0.45)),
                lineWidth: 0.6
            )
        }

        // 3. Ultra-Thin, Low-Opacity, Anti-Aliased Constellation Stick-Figures & Labels
        if showConstellations {
            drawConstellations(
                eqToNWU: eqToNWU,
                camera: camera,
                size: size,
                focal: focal,
                nightVision: nv,
                into: &context
            )
        }

        // 4. Realistic HYG v4.4 Starfield (B-V Blackbody Palette, Extinction, Feathered Halos & Mag < 1.2 Flares)
        var labelRects: [CGRect] = []
        labelRects.reserveCapacity(80)

        if let sprites {
            drawStars(
                eqToNWU: eqToNWU,
                camera: camera,
                size: size,
                focal: focal,
                fov: fov,
                bortleClass: bortle,
                isMoving: isMoving,
                nightVision: nv,
                sprites: sprites,
                occupiedLabels: &labelRects,
                into: &context
            )

            // 5. Realistic OpenNGC Deep-Sky Objects (Fuzzy Galaxies, Ha/OIII Nebulae, Stippled Clusters)
            if showDeepSky {
                drawDeepSkyTargets(
                    eqToNWU: eqToNWU,
                    camera: camera,
                    size: size,
                    focal: focal,
                    fov: fov,
                    bortleClass: bortle,
                    isMoving: isMoving,
                    nightVision: nv,
                    sprites: sprites,
                    occupiedLabels: &labelRects,
                    into: &context
                )
            }

            // 6. Solar System Planets (Soft Bright Halos + Zoomed Saturn Ring Silhouette)
            drawPlanets(
                camera: camera,
                size: size,
                focal: focal,
                fov: fov,
                bortleClass: bortle,
                nightVision: nv,
                sprites: sprites,
                into: &context
            )

            // 7. Realistic Moon (Accurate 3D-Oriented Phase Crescent/Gibbous + Faint Earthshine)
            drawMoon(
                camera: camera,
                size: size,
                focal: focal,
                fov: fov,
                nightVision: nv,
                sprites: sprites,
                into: &context
            )
        }

        // 8. Natural Layered Mountain Horizon Silhouette, Atmospheric Ground Fog & Opaque Ground
        drawGroundHorizon(
            camera: camera,
            size: size,
            focal: focal,
            bortleClass: bortle,
            nightVision: nv,
            isAR: arCameraActive,
            into: &context
        )

        // 9. Crisp Minimal N/NE/E/SE/S/SW/W/NW Horizon Compass Markers
        drawCompassMarkers(camera: camera, size: size, focal: focal, nightVision: nv, into: &context)

        // 10. Selected Object Reticle
        if let selection = selectedObject {
            let eq = selection.equatorialCoordinate
            let eqVec = SkyProjection.equatorialUnitVector(
                raHours: eq.rightAscensionHours,
                decDeg: eq.declinationDegrees
            )
            let worldVec = eqToNWU.toWorldNWU(eqVec)
            if let pt = SkyProjection.project(
                worldVector: worldVec,
                camera: camera,
                viewportSize: size,
                focalLength: focal
            ) {
                let r: CGFloat = 17
                let outer = Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2))
                context.stroke(
                    outer,
                    with: .color(AstroTheme.accent(nightVision: nv).opacity(0.90)),
                    style: StrokeStyle(lineWidth: 1.0, dash: [4, 3])
                )
            }
        }
    }

    // MARK: - Realistic 3D Atmospheric Sky Dome & Moonlight Skyglow

    private func drawAtmosphericSkyDome(
        camera: SkyCameraBasis,
        size: CGSize,
        focal: CGFloat,
        bortleClass: Int,
        sprites: SkyRenderSprites,
        into context: inout GraphicsContext
    ) {
        let bt = SkyAtmosphere.bortleFactor(for: bortleClass) // 0.0 (B1) ... 1.0 (B9)
        let moon = ephemerisCache.moon
        let moonAboveFactor = max(0.0, min(1.0, (moon.currentPosition.altitude + 6.0) / 18.0))
        let moonAmbientLift = moon.illumination * moon.illumination * moonAboveFactor * 0.22

        // Deep zenith indigo-navy (#03060E at dark sites, subtly lifted under urban Bortle / bright Moon)
        let zenithColor = Color(
            red: 0.012 + bt * 0.022 + moonAmbientLift * 0.030,
            green: 0.024 + bt * 0.028 + moonAmbientLift * 0.044,
            blue: 0.055 + bt * 0.042 + moonAmbientLift * 0.075
        )
        let upperSkyColor = Color(
            red: 0.022 + bt * 0.036 + moonAmbientLift * 0.040,
            green: 0.042 + bt * 0.044 + moonAmbientLift * 0.058,
            blue: 0.092 + bt * 0.060 + moonAmbientLift * 0.095
        )
        let midSkyColor = Color(
            red: 0.042 + bt * 0.062 + moonAmbientLift * 0.048,
            green: 0.070 + bt * 0.064 + moonAmbientLift * 0.068,
            blue: 0.132 + bt * 0.070 + moonAmbientLift * 0.105
        )
        // Dusty slate-blue atmospheric horizon glow with cool Rayleigh airglow at dark sites
        // and subtle warm sodium/LED light-pollution dome tint at higher Bortle classes
        let horizonGlowColor = Color(
            red: 0.088 + bt * 0.140 + moonAmbientLift * 0.065,
            green: 0.130 + bt * 0.118 + moonAmbientLift * 0.088,
            blue: 0.208 + bt * 0.065 + moonAmbientLift * 0.125
        )
        let horizonHazeEdge = Color(
            red: 0.115 + bt * 0.165 + moonAmbientLift * 0.072,
            green: 0.158 + bt * 0.136 + moonAmbientLift * 0.096,
            blue: 0.236 + bt * 0.062 + moonAmbientLift * 0.130
        )

        let fullRect = CGRect(origin: .zero, size: size)
        let rz = camera.right.z
        let uz = camera.up.z
        let fz = camera.forward.z
        let downLen = hypot(-rz, uz)

        if downLen > 0.04 {
            let downX = CGFloat(-rz / downLen)
            let downY = CGFloat(uz / downLen)
            let distToHorizon = CGFloat(Double(focal) * fz / downLen)
            let horizonAnchor = CGPoint(
                x: size.width * 0.5 + downX * distToHorizon,
                y: size.height * 0.5 + downY * distToHorizon
            )
            // ~58° altitude gradient span above the 0° horizon
            let skySpan = max(size.height * 0.72, focal * 1.18)
            let zenithAnchor = CGPoint(
                x: horizonAnchor.x - downX * skySpan,
                y: horizonAnchor.y - downY * skySpan
            )

            context.fill(
                Path(fullRect),
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: zenithColor, location: 0.00),
                        .init(color: upperSkyColor, location: 0.44),
                        .init(color: midSkyColor, location: 0.76),
                        .init(color: horizonGlowColor, location: 0.92),
                        .init(color: horizonHazeEdge, location: 1.00)
                    ]),
                    startPoint: zenithAnchor,
                    endPoint: horizonAnchor
                )
            )
        } else {
            // Looking almost straight up at zenith
            context.fill(Path(fullRect), with: .color(zenithColor))
        }

        // Localized atmospheric moonlight scatter halo around the Moon's actual 3D position
        if moon.illumination > 0.05 && moonAboveFactor > 0.01 {
            let scatterMargin = max(size.width, size.height) * 0.85
            if let moonPt = SkyProjection.project(
                worldVector: ephemerisCache.moonWorldVector,
                camera: camera,
                viewportSize: size,
                focalLength: focal,
                margin: scatterMargin
            ) {
                let resolvedGlow = context.resolve(sprites.moonGlowSprite)
                let scatterStrength = pow(moon.illumination, 1.35) * moonAboveFactor
                let outerRadius = max(size.width * 0.34, min(size.height * 0.95, focal * CGFloat(0.42 + 0.32 * moon.illumination)))
                let glowRect = CGRect(
                    x: moonPt.x - outerRadius,
                    y: moonPt.y - outerRadius,
                    width: outerRadius * 2,
                    height: outerRadius * 2
                )
                var glowCtx = context
                glowCtx.blendMode = .plusLighter
                glowCtx.opacity = min(0.42, 0.06 + scatterStrength * 0.34)
                glowCtx.draw(resolvedGlow, in: glowRect)
            }
        }
    }

    // MARK: - Procedural Multi-Layered Milky Way Band & Dark Rift Shading

    private func drawProceduralMilkyWay(
        camera: SkyCameraBasis,
        size: CGSize,
        focal: CGFloat,
        bortleClass: Int,
        isMoving: Bool,
        sprites: SkyRenderSprites,
        into context: inout GraphicsContext
    ) {
        let bt = SkyAtmosphere.bortleFactor(for: bortleClass)
        // Milky Way is richest at Bortle 1–3, tastefully subtle in suburban/urban skies
        let bortleVisibility = max(0.24, 1.0 - bt * 0.72)
        // Bright Moon washes out galactic dust contrast slightly
        let moon = ephemerisCache.moon
        let moonWash = (moon.currentPosition.altitude > 0) ? (1.0 - moon.illumination * 0.30) : 1.0
        let globalStrength = bortleVisibility * moonWash

        let resolvedOuter = sprites.milkyWayOuterPuffs.map { context.resolve($0) }
        let resolvedCloud = sprites.milkyWayCloudPuffs.map { context.resolve($0) }
        let resolvedCore  = sprites.milkyWayCorePuffs.map { context.resolve($0) }
        let resolvedRift  = sprites.milkyWayDarkRiftPuffs.map { context.resolve($0) }

        let minDot = max(-0.08, SkyProjection.frustumMinDot(viewportSize: size, focalLength: focal) - 0.24)
        let margin = max(size.width, size.height) * 0.55

        for (index, puff) in ephemerisCache.milkyWayPuffs.enumerated() {
            // Lightweight motion LOD: keep structure smooth at 60fps during rapid drag/gyro pan
            if isMoving && puff.layer == .starCloud && (index & 1) == 1 {
                continue
            }

            let nwu = puff.worldVector
            if nwu.z < -0.18 { continue }

            let zCam = nwu.x * camera.forward.x + nwu.y * camera.forward.y + nwu.z * camera.forward.z
            if zCam < minDot || zCam <= 0.08 { continue }

            guard let pt = SkyProjection.project(
                worldVector: nwu,
                camera: camera,
                viewportSize: size,
                focalLength: focal,
                margin: margin
            ) else {
                continue
            }

            // Compute smooth screen-space galactic plane angle from pre-transformed world tangent
            let tx = SkyVector3.dot(puff.worldTangent, camera.right)
            let ty = -SkyVector3.dot(puff.worldTangent, camera.up)
            let bandAngle = (hypot(tx, ty) > 1e-5) ? atan2(ty, tx) : 0.0
            let drawAngle = bandAngle + puff.tiltOffsetRad

            // Perspective-scaled angular puff size (clamped cleanly at high zoom)
            let invZ = focal / CGFloat(max(0.25, zCam))
            let baseRadius = max(24.0, min(size.height * 0.58, CGFloat(puff.tanAngularRadius) * invZ))
            let rx = baseRadius * CGFloat(puff.elongation)
            let ry = baseRadius / CGFloat(max(1.0, sqrt(puff.elongation)))

            let extinction = SkyAtmosphere.extinctionFactor(sinAltitude: max(0.0, nwu.z), bortleClass: bortleClass)
            let horizonFade = nwu.z < 0 ? max(0.0, 1.0 + nwu.z / 0.14) * 0.35 : extinction

            let variant = puff.spriteVariant % 3
            var puffCtx = context
            puffCtx.translateBy(x: pt.x, y: pt.y)
            puffCtx.rotate(by: .radians(drawAngle))
            let drawRect = CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2)

            switch puff.layer {
            case .outerHalo:
                puffCtx.blendMode = .plusLighter
                puffCtx.opacity = min(0.18, puff.intensity * 0.135 * globalStrength * horizonFade)
                puffCtx.draw(resolvedOuter[variant], in: drawRect)

            case .starCloud:
                puffCtx.blendMode = .plusLighter
                puffCtx.opacity = min(0.22, puff.intensity * 0.155 * globalStrength * horizonFade)
                puffCtx.draw(resolvedCloud[variant], in: drawRect)

            case .coreKnot:
                puffCtx.blendMode = .plusLighter
                puffCtx.opacity = min(0.20, puff.intensity * 0.145 * globalStrength * horizonFade)
                puffCtx.draw(resolvedCore[variant], in: drawRect)

            case .darkRift:
                // Soft dark absorption lane carving the Great Rift & Coalsack into the luminous band.
                // Fades smoothly below ~14° altitude so dark rifts never appear darker than the horizon glow.
                let riftAltFade = max(0.0, min(1.0, (nwu.z - 0.07) / 0.18))
                if riftAltFade > 0.02 {
                    puffCtx.blendMode = .normal
                    puffCtx.opacity = min(0.42, puff.intensity * 0.36 * globalStrength * riftAltFade)
                    puffCtx.draw(resolvedRift[variant], in: drawRect)
                }
            }
        }
    }

    // MARK: - Altitude Rings & Compass (Precomputed Vectors)

    private func drawPrecomputedRing(
        vectors: [SkyVector3],
        dashed: Bool,
        color: Color,
        lineWidth: CGFloat,
        camera: SkyCameraBasis,
        size: CGSize,
        focal: CGFloat,
        into context: inout GraphicsContext
    ) {
        var path = Path()
        var previous: CGPoint?

        for vec in vectors {
            if let pt = SkyProjection.project(worldVector: vec, camera: camera, viewportSize: size, focalLength: focal) {
                if let prev = previous, hypot(pt.x - prev.x, pt.y - prev.y) < size.width * 0.6 {
                    path.addLine(to: pt)
                } else {
                    path.move(to: pt)
                }
                previous = pt
            } else {
                previous = nil
            }
        }

        let style = dashed
            ? StrokeStyle(lineWidth: lineWidth, dash: [3, 6])
            : StrokeStyle(lineWidth: lineWidth)
        context.stroke(path, with: .color(color), style: style)
    }

    // MARK: - Natural Layered Mountain Horizon, Atmospheric Ground Fog & Minimal Compass

    private func drawGroundHorizon(
        camera: SkyCameraBasis,
        size: CGSize,
        focal: CGFloat,
        bortleClass: Int,
        nightVision nv: Bool,
        isAR: Bool,
        into context: inout GraphicsContext
    ) {
        let halfW = Double(size.width) * 0.5
        let halfH = Double(size.height) * 0.5
        let f = Double(focal)
        let rz = camera.right.z
        let uz = camera.up.z
        let fz = camera.forward.z

        func signedHorizon(_ p: CGPoint) -> Double {
            (Double(p.x) - halfW) * rz + (halfH - Double(p.y)) * uz + f * fz
        }

        let pad: CGFloat = 4
        let viewportPoly: [CGPoint] = [
            CGPoint(x: -pad, y: -pad),
            CGPoint(x: size.width + pad, y: -pad),
            CGPoint(x: size.width + pad, y: size.height + pad),
            CGPoint(x: -pad, y: size.height + pad)
        ]

        var clipped: [CGPoint] = []
        clipped.reserveCapacity(6)
        for i in 0..<viewportPoly.count {
            let curr = viewportPoly[i]
            let next = viewportPoly[(i + 1) % viewportPoly.count]
            let hCurr = signedHorizon(curr)
            let hNext = signedHorizon(next)
            let currIn = hCurr <= 0
            let nextIn = hNext <= 0

            if currIn {
                clipped.append(curr)
            }
            if currIn != nextIn {
                let denom = hCurr - hNext
                if abs(denom) > 1e-9 {
                    let t = hCurr / denom
                    let ix = curr.x + CGFloat(t) * (next.x - curr.x)
                    let iy = curr.y + CGFloat(t) * (next.y - curr.y)
                    clipped.append(CGPoint(x: ix, y: iy))
                }
            }
        }

        let bt = SkyAtmosphere.bortleFactor(for: bortleClass)

        // 1. Distant misty mountain range silhouette (visible even when horizon is just below viewport bottom)
        if !isAR {
            let distantFill: Color = nv
                ? Color(red: 0.045, green: 0.005, blue: 0.005)
                : Color(
                    red: 0.028 + bt * 0.030,
                    green: 0.044 + bt * 0.030,
                    blue: 0.082 + bt * 0.024
                )
            let distantRim: Color = nv
                ? AstroTheme.redBorder.opacity(0.45)
                : Color(red: 0.24 + bt * 0.14, green: 0.34 + bt * 0.12, blue: 0.50).opacity(0.20)

            drawTerrainSilhouette(
                pairs: SkyStaticGeometry.distantMountainPairs,
                fillColor: distantFill,
                ridgeRimColor: distantRim,
                ridgeLineWidth: 0.55,
                camera: camera,
                size: size,
                focal: focal,
                into: &context
            )

            // 2. Subtle atmospheric ground fog ribbon hovering between distant mountains & foreground hills
            if !nv {
                drawAtmosphericGroundFog(
                    camera: camera,
                    size: size,
                    focal: focal,
                    bortleFactor: bt,
                    into: &context
                )
            }

            // 3. Closer dark foreground foothills silhouette
            let foregroundFill: Color = nv
                ? Color(red: 0.022, green: 0.002, blue: 0.002)
                : Color(red: 0.011, green: 0.018, blue: 0.036)
            let foregroundRim: Color = nv
                ? AstroTheme.redBorder.opacity(0.55)
                : Color(red: 0.18, green: 0.26, blue: 0.40).opacity(0.16)

            drawTerrainSilhouette(
                pairs: SkyStaticGeometry.foregroundTerrainPairs,
                fillColor: foregroundFill,
                ridgeRimColor: foregroundRim,
                ridgeLineWidth: 0.5,
                camera: camera,
                size: size,
                focal: focal,
                into: &context
            )
        }

        guard clipped.count >= 3 else { return }

        var groundPath = Path()
        groundPath.move(to: clipped[0])
        for pt in clipped.dropFirst() {
            groundPath.addLine(to: pt)
        }
        groundPath.closeSubpath()

        let downLen = max(1e-6, hypot(-rz, uz))
        let downX = CGFloat(-rz / downLen)
        let downY = CGFloat(uz / downLen)

        let hCenter = f * fz
        let distToHorizon = CGFloat(hCenter / downLen)
        let horizonAnchor = CGPoint(
            x: size.width * 0.5 + downX * distToHorizon,
            y: size.height * 0.5 + downY * distToHorizon
        )
        let deepAnchor = CGPoint(
            x: horizonAnchor.x + downX * max(260, size.height * 0.55),
            y: horizonAnchor.y + downY * max(260, size.height * 0.55)
        )

        if nv {
            if isAR {
                context.fill(groundPath, with: .color(Color.black.opacity(0.32)))
            } else {
                context.fill(
                    groundPath,
                    with: .linearGradient(
                        Gradient(colors: [
                            Color(red: 0.035, green: 0.004, blue: 0.004),
                            Color.black
                        ]),
                        startPoint: horizonAnchor,
                        endPoint: deepAnchor
                    )
                )
            }
        } else if isAR {
            context.fill(
                groundPath,
                with: .linearGradient(
                    Gradient(colors: [
                        AstroTheme.obsidianBase.opacity(0.30),
                        Color.black.opacity(0.14)
                    ]),
                    startPoint: horizonAnchor,
                    endPoint: deepAnchor
                )
            )
        } else {
            context.fill(
                groundPath,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 0.011, green: 0.018, blue: 0.036),
                        Color(red: 0.006, green: 0.010, blue: 0.022),
                        Color(red: 0.003, green: 0.005, blue: 0.012)
                    ]),
                    startPoint: horizonAnchor,
                    endPoint: deepAnchor
                )
            )
        }

        if !isAR {
            drawPrecomputedRing(
                vectors: SkyStaticGeometry.ringMinus30Vectors,
                dashed: true,
                color: nv ? AstroTheme.redBorder.opacity(0.55) : Color.white.opacity(0.035),
                lineWidth: 0.45,
                camera: camera,
                size: size,
                focal: focal,
                into: &context
            )
        }

        // Ultra-subtle hairline 0° horizon reference (minimal & natural, never a thick neon bar)
        drawPrecomputedRing(
            vectors: SkyStaticGeometry.ring0Vectors,
            dashed: false,
            color: nv ? AstroTheme.redGridline.opacity(0.65) : Color(red: 0.48, green: 0.62, blue: 0.80).opacity(0.22),
            lineWidth: 0.65,
            camera: camera,
            size: size,
            focal: focal,
            into: &context
        )
    }

    private func drawAtmosphericGroundFog(
        camera: SkyCameraBasis,
        size: CGSize,
        focal: CGFloat,
        bortleFactor bt: Double,
        into context: inout GraphicsContext
    ) {
        let downLen = hypot(-camera.right.z, camera.up.z)
        guard downLen > 0.05 else { return }
        let downX = CGFloat(-camera.right.z / downLen)
        let downY = CGFloat(camera.up.z / downLen)
        let distToHorizon = CGFloat(Double(focal) * camera.forward.z / downLen)
        let horizonAnchor = CGPoint(
            x: size.width * 0.5 + downX * distToHorizon,
            y: size.height * 0.5 + downY * distToHorizon
        )
        let fogHeight = max(18.0, focal * 0.052)
        let fogTopAnchor = CGPoint(
            x: horizonAnchor.x - downX * fogHeight,
            y: horizonAnchor.y - downY * fogHeight
        )

        var baseSegment: [CGPoint] = []
        var topSegment: [CGPoint] = []
        baseSegment.reserveCapacity(48)
        topSegment.reserveCapacity(48)

        let fogColor = Color(
            red: 0.24 + bt * 0.22,
            green: 0.34 + bt * 0.16,
            blue: 0.50 + bt * 0.06
        )

        func flushFog() {
            guard baseSegment.count >= 2 else {
                baseSegment.removeAll(keepingCapacity: true)
                topSegment.removeAll(keepingCapacity: true)
                return
            }
            var poly = Path()
            poly.move(to: topSegment[0])
            for pt in topSegment.dropFirst() {
                poly.addLine(to: pt)
            }
            for pt in baseSegment.reversed() {
                poly.addLine(to: pt)
            }
            poly.closeSubpath()

            context.fill(
                poly,
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: fogColor.opacity(0.0), location: 0.0),
                        .init(color: fogColor.opacity(0.11 + bt * 0.08), location: 0.58),
                        .init(color: fogColor.opacity(0.20 + bt * 0.12), location: 1.0)
                    ]),
                    startPoint: fogTopAnchor,
                    endPoint: horizonAnchor
                )
            )
            baseSegment.removeAll(keepingCapacity: true)
            topSegment.removeAll(keepingCapacity: true)
        }

        for pair in SkyStaticGeometry.groundFogPairs {
            if let bPt = SkyProjection.project(worldVector: pair.base, camera: camera, viewportSize: size, focalLength: focal, margin: 160),
               let tPt = SkyProjection.project(worldVector: pair.crest, camera: camera, viewportSize: size, focalLength: focal, margin: 160) {
                if let last = baseSegment.last, hypot(bPt.x - last.x, bPt.y - last.y) > size.width * 0.45 {
                    flushFog()
                }
                baseSegment.append(bPt)
                topSegment.append(tPt)
            } else {
                flushFog()
            }
        }
        flushFog()
    }

    private func drawTerrainSilhouette(
        pairs: [SkyStaticGeometry.TerrainPair],
        fillColor: Color,
        ridgeRimColor: Color,
        ridgeLineWidth: CGFloat,
        camera: SkyCameraBasis,
        size: CGSize,
        focal: CGFloat,
        into context: inout GraphicsContext
    ) {
        var baseSegment: [CGPoint] = []
        var crestSegment: [CGPoint] = []
        baseSegment.reserveCapacity(80)
        crestSegment.reserveCapacity(80)

        func flushSegment() {
            guard baseSegment.count >= 2 else {
                baseSegment.removeAll(keepingCapacity: true)
                crestSegment.removeAll(keepingCapacity: true)
                return
            }
            var poly = Path()
            poly.move(to: crestSegment[0])
            for pt in crestSegment.dropFirst() {
                poly.addLine(to: pt)
            }
            for pt in baseSegment.reversed() {
                poly.addLine(to: pt)
            }
            poly.closeSubpath()

            context.fill(poly, with: .color(fillColor))

            var ridgeLine = Path()
            ridgeLine.move(to: crestSegment[0])
            for pt in crestSegment.dropFirst() {
                ridgeLine.addLine(to: pt)
            }
            context.stroke(
                ridgeLine,
                with: .color(ridgeRimColor),
                style: StrokeStyle(lineWidth: ridgeLineWidth, lineCap: .round, lineJoin: .round)
            )

            baseSegment.removeAll(keepingCapacity: true)
            crestSegment.removeAll(keepingCapacity: true)
        }

        for pair in pairs {
            if let bPt = SkyProjection.project(worldVector: pair.base, camera: camera, viewportSize: size, focalLength: focal, margin: 180),
               let cPt = SkyProjection.project(worldVector: pair.crest, camera: camera, viewportSize: size, focalLength: focal, margin: 180) {
                if let lastBase = baseSegment.last, hypot(bPt.x - lastBase.x, bPt.y - lastBase.y) > size.width * 0.45 {
                    flushSegment()
                }
                baseSegment.append(bPt)
                crestSegment.append(cPt)
            } else {
                flushSegment()
            }
        }
        flushSegment()
    }

    private func drawCompassMarkers(
        camera: SkyCameraBasis,
        size: CGSize,
        focal: CGFloat,
        nightVision nv: Bool,
        into context: inout GraphicsContext
    ) {
        let downLen = max(1e-6, hypot(-camera.right.z, camera.up.z))
        let downX = CGFloat(-camera.right.z / downLen)
        let downY = CGFloat(camera.up.z / downLen)

        for marker in SkyStaticGeometry.compassMarkers {
            guard let pt = SkyProjection.project(worldVector: marker.vector, camera: camera, viewportSize: size, focalLength: focal),
                  pt.x >= -20 && pt.x <= size.width + 20 && pt.y >= -20 && pt.y <= size.height + 20 else {
                continue
            }

            let halfTick: CGFloat = marker.isCardinal ? 4.5 : 2.8
            var tick = Path()
            tick.move(to: CGPoint(x: pt.x - downX * halfTick, y: pt.y - downY * halfTick))
            tick.addLine(to: CGPoint(x: pt.x + downX * halfTick, y: pt.y + downY * halfTick))
            let tickColor: Color = marker.isCardinal
                ? (marker.label == "N" ? AstroTheme.accent(nightVision: nv).opacity(0.85) : AstroTheme.secondaryText(nightVision: nv).opacity(0.65))
                : AstroTheme.tertiaryText(nightVision: nv).opacity(0.45)
            context.stroke(
                tick,
                with: .color(tickColor),
                lineWidth: marker.isCardinal ? 1.0 : 0.7
            )

            let labelColor: Color = marker.isCardinal
                ? (marker.label == "N" ? AstroTheme.accent(nightVision: nv).opacity(0.95) : AstroTheme.primaryText(nightVision: nv).opacity(0.76))
                : AstroTheme.secondaryText(nightVision: nv).opacity(0.52)
            let text = Text(marker.label)
                .font(.system(size: marker.isCardinal ? 11.0 : 9.0, weight: marker.isCardinal ? .semibold : .medium))
                .tracking(marker.isCardinal ? 0.6 : 0.4)
                .foregroundStyle(labelColor)
            let labelOffset: CGFloat = marker.isCardinal ? 16.5 : 13.5
            context.draw(
                text,
                at: CGPoint(x: pt.x + downX * labelOffset, y: pt.y + downY * labelOffset),
                anchor: .center
            )
        }
    }

    // MARK: - Ultra-Thin, Low-Opacity Anti-Aliased Constellations

    private func drawConstellations(
        eqToNWU: SkyEquatorialTransform,
        camera: SkyCameraBasis,
        size: CGSize,
        focal: CGFloat,
        nightVision nv: Bool,
        into context: inout GraphicsContext
    ) {
        let segments = skyStore.constellationSegments
        let labels = skyStore.constellationLabels
        guard !segments.isEmpty else { return }

        var linePath = Path()
        let maxSpan = max(size.width, size.height) * 1.05

        for seg in segments {
            let nwuA = eqToNWU.toWorldNWU(seg.a)
            let nwuB = eqToNWU.toWorldNWU(seg.b)
            if nwuA.z < -0.04 && nwuB.z < -0.04 { continue }
            guard let ptA = SkyProjection.project(worldVector: nwuA, camera: camera, viewportSize: size, focalLength: focal),
                  let ptB = SkyProjection.project(worldVector: nwuB, camera: camera, viewportSize: size, focalLength: focal),
                  hypot(ptA.x - ptB.x, ptA.y - ptB.y) < maxSpan else {
                continue
            }
            linePath.move(to: ptA)
            linePath.addLine(to: ptB)
        }

        context.stroke(
            linePath,
            with: .color(
                nv
                    ? AstroTheme.redGridline.opacity(0.62)
                    : Color(red: 0.64, green: 0.78, blue: 0.98).opacity(0.18)
            ),
            style: StrokeStyle(lineWidth: 0.55, lineCap: .round, lineJoin: .round)
        )

        for label in labels {
            let nwu = eqToNWU.toWorldNWU(label.equatorialVector)
            guard nwu.z > -0.06,
                  let pt = SkyProjection.project(worldVector: nwu, camera: camera, viewportSize: size, focalLength: focal),
                  pt.x >= 24 && pt.x <= size.width - 24 && pt.y >= 46 && pt.y <= size.height - 46 else {
                continue
            }
            let text = Text(label.name)
                .font(.system(size: 8.5, weight: .medium))
                .tracking(1.6)
                .foregroundStyle(
                    nv
                        ? AstroTheme.redSecondary.opacity(0.58)
                        : Color(red: 0.68, green: 0.78, blue: 0.94).opacity(0.36)
                )
            context.draw(text, at: pt, anchor: .center)
        }
    }

    // MARK: - Realistic HYG v4.4 Starfield (Blackbody B-V, Extinction, Cached Halos & Diffraction Flares)

    private func starMagnitudeCutoff(forFov fov: Double, isMoving: Bool) -> Double {
        let base: Double
        if fov > 56 { base = 5.1 }
        else if fov > 40 { base = 5.8 }
        else if fov > 26 { base = 6.45 }
        else { base = 7.0 }
        // Tighten faint-star depth slightly during active pan/zoom/rotation for locked 60fps.
        return isMoving ? max(4.3, base - 0.75) : base
    }

    private func dsoMagnitudeCutoff(forFov fov: Double, isMoving: Bool) -> Double {
        let base: Double
        if fov > 54 { base = 8.6 }
        else if fov > 38 { base = 10.4 }
        else if fov > 24 { base = 12.2 }
        else { base = 13.8 }
        return isMoving ? min(base, 9.4) : base
    }

    private func tryPlaceLabel(_ rect: CGRect, in occupied: inout [CGRect]) -> Bool {
        for existing in occupied {
            if existing.intersects(rect) {
                return false
            }
        }
        occupied.append(rect)
        return true
    }

    private func drawStars(
        eqToNWU: SkyEquatorialTransform,
        camera: SkyCameraBasis,
        size: CGSize,
        focal: CGFloat,
        fov: Double,
        bortleClass: Int,
        isMoving: Bool,
        nightVision nv: Bool,
        sprites: SkyRenderSprites,
        occupiedLabels: inout [CGRect],
        into context: inout GraphicsContext
    ) {
        let stars = skyStore.stars
        guard !stars.isEmpty else { return }

        let magLimit = starMagnitudeCutoff(forFov: fov, isMoving: isMoving)
        let labelMagCutoff = fov < 24 ? 3.5 : (fov < 38 ? 2.6 : 1.75)
        let limitCount = skyStore.starCount(brighterThan: magLimit)

        let camForwardEq = eqToNWU.toEquatorial(camera.forward)
        let minDot = SkyProjection.frustumMinDot(viewportSize: size, focalLength: focal)

        // Resolve reusable spectral halo & diffraction flare sprites once per frame (zero per-star allocations)
        let resolvedHalos: [GraphicsContext.ResolvedImage] = nv
            ? []
            : sprites.starHalos.map { context.resolve($0) }
        let resolvedRedHalo = nv ? context.resolve(sprites.redStarHalo) : nil

        let resolvedFlares: [GraphicsContext.ResolvedImage] = nv
            ? []
            : sprites.diffractionFlares.map { context.resolve($0) }
        let resolvedRedFlare = nv ? context.resolve(sprites.redDiffractionFlare) : nil

        let haloMagLimit = isMoving ? 2.5 : 4.2
        let zoomRadiusBoost = CGFloat(max(0.92, min(1.26, 1.0 + (55.0 - fov) * 0.0055)))

        for idx in 0..<limitCount {
            let star = stars[idx]
            let eq = star.equatorialVector
            if (eq.x * camForwardEq.x + eq.y * camForwardEq.y + eq.z * camForwardEq.z) < minDot {
                continue
            }

            let nwu = eqToNWU.toWorldNWU(eq)
            let belowHorizon = nwu.z < 0
            if belowHorizon && (star.magnitude > 3.6 || !arCameraActive) { continue }

            guard let pt = SkyProjection.project(
                worldVector: nwu,
                camera: camera,
                viewportSize: size,
                focalLength: focal,
                margin: 22
            ) else {
                continue
            }

            // Atmospheric extinction near the horizon (0°–12° altitude)
            let extinction = belowHorizon
                ? 0.20
                : SkyAtmosphere.extinctionFactor(sinAltitude: nwu.z, bortleClass: bortleClass)

            // Faintest stars dissolve naturally into horizon extinction
            if !belowHorizon && extinction < 0.72 && star.magnitude > (magLimit - (1.0 - extinction) * 2.2) {
                continue
            }

            // Smooth astronomical magnitude-to-radius & luminance response
            let brightnessNorm = max(0.0, min(1.0, (6.8 - star.magnitude) / 8.2))
            let coreRadius = CGFloat(0.48 + pow(brightnessNorm, 2.05) * 2.55) * zoomRadiusBoost

            let baseAlpha = max(0.18, min(1.0, 0.20 + pow(brightnessNorm, 0.72) * 0.85))
            let effectiveAlpha = baseAlpha * extinction

            // Subtle warm atmospheric reddening right near the horizon (0°–5°)
            let horizonRedden = (!nv && !belowHorizon && nwu.z < 0.09) ? (1.0 - nwu.z / 0.09) * 0.24 : 0.0
            let sr = min(1.0, star.tintRed + horizonRedden * 0.10)
            let sg = max(0.35, star.tintGreen * (1.0 - horizonRedden * 0.14))
            let sb = max(0.22, star.tintBlue * (1.0 - horizonRedden * 0.34))
            let starColor: Color = nv
                ? AstroTheme.redPrimary
                : Color(red: sr, green: sg, blue: sb)

            let bin = star.spectralColorBin

            // 1. Soft feathered radial halo (blitted from cached spectral PSF texture)
            if star.magnitude < haloMagLimit && !belowHorizon {
                let haloStrength = max(0.0, min(1.0, (haloMagLimit - star.magnitude) / (haloMagLimit + 1.5)))
                let haloRadius = coreRadius * CGFloat(2.4 + pow(haloStrength, 1.35) * 3.8)
                let haloRect = CGRect(
                    x: pt.x - haloRadius,
                    y: pt.y - haloRadius,
                    width: haloRadius * 2,
                    height: haloRadius * 2
                )
                var haloCtx = context
                haloCtx.blendMode = nv ? .normal : .plusLighter
                haloCtx.opacity = min(0.95, (0.18 + haloStrength * 0.74) * extinction)
                if let redHalo = resolvedRedHalo {
                    haloCtx.draw(redHalo, in: haloRect)
                } else {
                    haloCtx.draw(resolvedHalos[bin], in: haloRect)
                }
            }

            // 2. Delicate 4-point optical diffraction flare strictly on the brightest mag < 1.2 stars
            if star.magnitude < 1.2 && !belowHorizon {
                let flareScale = max(0.0, min(1.0, (1.2 - star.magnitude) / 2.65))
                let flareRadius = CGFloat(10.5 + flareScale * 22.0) * zoomRadiusBoost
                let flareRect = CGRect(
                    x: pt.x - flareRadius,
                    y: pt.y - flareRadius,
                    width: flareRadius * 2,
                    height: flareRadius * 2
                )
                var flareCtx = context
                flareCtx.blendMode = nv ? .normal : .plusLighter
                flareCtx.opacity = min(0.78, (0.18 + flareScale * 0.56) * extinction) * (nv ? 0.55 : 1.0)
                if let redFlare = resolvedRedFlare {
                    flareCtx.draw(redFlare, in: flareRect)
                } else {
                    flareCtx.draw(resolvedFlares[bin], in: flareRect)
                }
            }

            // 3. Crisp star disc + incandescent pure-white inner core for bright stars
            let discRect = CGRect(x: pt.x - coreRadius, y: pt.y - coreRadius, width: coreRadius * 2, height: coreRadius * 2)
            context.fill(Path(ellipseIn: discRect), with: .color(starColor.opacity(effectiveAlpha)))

            if star.magnitude < 2.2 && !belowHorizon && !nv {
                let hotR = coreRadius * (star.magnitude < 0.8 ? 0.68 : 0.54)
                let hotRect = CGRect(x: pt.x - hotR, y: pt.y - hotR, width: hotR * 2, height: hotR * 2)
                context.fill(Path(ellipseIn: hotRect), with: .color(Color.white.opacity(0.94 * extinction)))
            }

            // 4. Clean non-overlapping star names for prominent named stars
            if showConstellations && star.isNamed && star.magnitude <= labelMagCutoff && !belowHorizon {
                let labelOrigin = CGPoint(x: pt.x + coreRadius + 5.5, y: pt.y - 1.5)
                let box = CGRect(x: labelOrigin.x - 2, y: labelOrigin.y - 7, width: CGFloat(star.name.count) * 5.4 + 6, height: 13)
                if tryPlaceLabel(box, in: &occupiedLabels) {
                    let text = Text(star.name)
                        .font(.system(size: 9.2, weight: .medium))
                        .foregroundStyle(
                            nv
                                ? AstroTheme.redSecondary.opacity(0.84)
                                : Color(red: 0.82, green: 0.87, blue: 0.96).opacity(0.74 * extinction)
                        )
                    context.draw(text, at: labelOrigin, anchor: .leading)
                }
            }
        }
    }

    // MARK: - Realistic OpenNGC Deep-Sky Objects (Soft Astronomical Renderings + Zoom-Revealed Markers)

    private func drawDeepSkyTargets(
        eqToNWU: SkyEquatorialTransform,
        camera: SkyCameraBasis,
        size: CGSize,
        focal: CGFloat,
        fov: Double,
        bortleClass: Int,
        isMoving: Bool,
        nightVision nv: Bool,
        sprites: SkyRenderSprites,
        occupiedLabels: inout [CGRect],
        into context: inout GraphicsContext
    ) {
        let deepSkyTargets = targetStore.skyMapDeepSkyTargets
        guard !deepSkyTargets.isEmpty else { return }

        let dsoMagCutoff = dsoMagnitudeCutoff(forFov: fov, isMoving: isMoving)
        let labelMagCutoff = fov < 22 ? 11.8 : (fov < 36 ? 9.8 : 7.2)
        let camForwardEq = eqToNWU.toEquatorial(camera.forward)
        let minDot = SkyProjection.frustumMinDot(viewportSize: size, focalLength: focal)
        let degToPt = Double(size.height) / max(8.0, fov)

        // Markers & borders stay whisper-subtle at wide FOV and reveal cleanly as you zoom in or tap
        let zoomDetail = max(0.0, min(1.0, (44.0 - fov) / 24.0))
        let selectedTargetID: String? = {
            if case .target(let report) = selectedObject { return report.target.id }
            return nil
        }()

        // Resolve reusable astronomical DSO textures once per frame
        let resolvedGalaxy = context.resolve(nv ? sprites.redGalaxySprite : sprites.galaxySprite)
        let resolvedEmission = nv
            ? [context.resolve(sprites.redNebulaSprite)]
            : sprites.emissionNebulaSprites.map { context.resolve($0) }
        let resolvedReflection = context.resolve(nv ? sprites.redNebulaSprite : sprites.reflectionNebulaSprite)
        let resolvedPlanetary = context.resolve(nv ? sprites.redPlanetarySprite : sprites.planetaryNebulaSprite)
        let resolvedGlobular = context.resolve(nv ? sprites.redGlobularGlowSprite : sprites.globularGlowSprite)
        let resolvedOpenGlow = context.resolve(nv ? sprites.redGlobularGlowSprite : sprites.openClusterGlowSprite)

        var drawnCount = 0
        let maxDrawnObjects = isMoving ? 85 : (fov < 22 ? 420 : (fov < 38 ? 260 : 165))

        for target in deepSkyTargets {
            let isSelected = (target.id == selectedTargetID)
            let alwaysInclude = isSelected || target.isMessier || target.isCaldwell || target.widthArcmin >= 30.0
            if !alwaysInclude && target.magnitude > dsoMagCutoff {
                continue
            }

            let eq = target.equatorialVector
            if (eq.x * camForwardEq.x + eq.y * camForwardEq.y + eq.z * camForwardEq.z) < minDot {
                continue
            }

            let nwu = eqToNWU.toWorldNWU(eq)
            if nwu.z < -0.02 && !arCameraActive && !isSelected { continue }
            guard let pt = SkyProjection.project(
                worldVector: nwu,
                camera: camera,
                viewportSize: size,
                focalLength: focal,
                margin: 48
            ) else {
                continue
            }

            drawnCount += 1
            if drawnCount > maxDrawnObjects { break }

            let below = nwu.z < 0
            let extinction = below ? 0.22 : SkyAtmosphere.extinctionFactor(sinAltitude: nwu.z, bortleClass: bortleClass)
            let magVisibility = max(0.35, min(1.0, 1.18 - max(0.0, target.magnitude - 4.0) * 0.075))
            let alpha = (below ? 0.22 : 0.94) * extinction

            let projectedMajorR = CGFloat((target.widthArcmin / 60.0) * 0.5 * degToPt)
            let projectedMinorR = CGFloat((target.heightArcmin / 60.0) * 0.5 * degToPt)
            let hash = deterministicHash(for: target.id)

            // Hairline/dashed border opacity: clean & minimal when zoomed out, crisp when zoomed in or tapped
            let borderAlpha = isSelected ? 0.85 : (zoomDetail * 0.54 * extinction)

            switch target.category {
            case .galaxy:
                let rx = max(5.5, min(68.0, projectedMajorR))
                let aspectRatio = max(0.26, min(1.0, target.heightArcmin / max(0.1, target.widthArcmin)))
                let ry = max(2.6, min(48.0, max(projectedMinorR, rx * CGFloat(aspectRatio))))
                let paDeg = target.positionAngleDeg ?? deterministicTiltDegrees(for: target.id)

                // 1. Soft tilted fuzzy galactic ellipse with brighter nucleus (cached exponential disc texture)
                var gCtx = context
                gCtx.translateBy(x: pt.x, y: pt.y)
                gCtx.rotate(by: .degrees(paDeg - 90.0))

                let spriteRx = rx * 1.48
                let spriteRy = ry * 1.56
                let spriteRect = CGRect(x: -spriteRx, y: -spriteRy, width: spriteRx * 2, height: spriteRy * 2)
                gCtx.blendMode = nv ? .normal : .plusLighter
                gCtx.opacity = min(0.88, (0.34 + magVisibility * 0.48) * alpha)
                gCtx.draw(resolvedGalaxy, in: spriteRect)

                // 2. Subtle hairline elliptical marker only as you zoom in or tap
                if borderAlpha > 0.06 {
                    gCtx.blendMode = .normal
                    gCtx.opacity = 1.0
                    let outlineColor = nv ? AstroTheme.redPrimary : AstroTheme.skyGalaxySlate
                    let ellipse = Path(ellipseIn: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2))
                    gCtx.stroke(
                        ellipse,
                        with: .color(outlineColor.opacity(borderAlpha)),
                        style: StrokeStyle(lineWidth: isSelected ? 0.9 : 0.6, dash: isSelected ? [] : [2.5, 2.5])
                    )
                }

            case .nebula:
                let r = max(6.5, min(64.0, projectedMajorR))
                let rotDeg = Double(hash % 360)

                if target.openNGCType == "DrkN" {
                    // Subtle dark dust nebula absorption patch
                    if !nv {
                        let darkR = r * 1.15
                        let darkRect = CGRect(x: pt.x - darkR, y: pt.y - darkR, width: darkR * 2, height: darkR * 2)
                        context.fill(
                            Path(ellipseIn: darkRect),
                            with: .radialGradient(
                                Gradient(colors: [Color(red: 0.008, green: 0.014, blue: 0.032).opacity(0.46 * alpha), Color.clear]),
                                center: pt,
                                startRadius: 1,
                                endRadius: darkR
                            )
                        )
                    }
                } else {
                    // Soft translucent glowing Ha/OIII emission wisps or sapphire reflection nebula
                    var nCtx = context
                    nCtx.translateBy(x: pt.x, y: pt.y)
                    nCtx.rotate(by: .degrees(rotDeg))
                    let wispRx = r * 1.55
                    let wispRy = max(r * 1.15, min(wispRx, projectedMinorR * 1.55))
                    let wispRect = CGRect(x: -wispRx, y: -wispRy, width: wispRx * 2, height: wispRy * 2)
                    nCtx.blendMode = nv ? .normal : .plusLighter
                    nCtx.opacity = min(0.76, (0.28 + magVisibility * 0.42) * alpha)
                    if target.openNGCType == "RfN" {
                        nCtx.draw(resolvedReflection, in: wispRect)
                    } else {
                        let sprite = resolvedEmission[hash % resolvedEmission.count]
                        nCtx.draw(sprite, in: wispRect)
                    }
                }

                // Subtle corner-bracket hairline marker on zoom or selection
                if borderAlpha > 0.06 {
                    let markerCol = nv
                        ? AstroTheme.redPrimary
                        : (target.isEmissionNarrowbandTarget ? AstroTheme.skyNebulaRose : AstroTheme.skyNebulaTeal)
                    drawCornerTicks(
                        center: pt,
                        radius: max(6.5, r * 0.92),
                        color: markerCol.opacity(borderAlpha),
                        lineWidth: isSelected ? 0.95 : 0.65,
                        into: &context
                    )
                }

            case .planetaryNebula:
                let r = max(4.8, min(18.0, projectedMajorR))
                let glowR = r * 1.65
                let glowRect = CGRect(x: pt.x - glowR, y: pt.y - glowR, width: glowR * 2, height: glowR * 2)

                var pCtx = context
                pCtx.blendMode = nv ? .normal : .plusLighter
                pCtx.opacity = min(0.92, (0.48 + magVisibility * 0.42) * alpha)
                pCtx.draw(resolvedPlanetary, in: glowRect)

                // Delicate OIII dashed hairline reticle revealed cleanly on zoom or tap
                if borderAlpha > 0.06 {
                    let cyan = nv ? AstroTheme.redPrimary : AstroTheme.instrumentCyan
                    let ring = Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2))
                    context.stroke(
                        ring,
                        with: .color(cyan.opacity(borderAlpha)),
                        style: StrokeStyle(lineWidth: isSelected ? 0.9 : 0.6, dash: [2.0, 2.0])
                    )
                }

            case .cluster:
                let r = max(5.2, min(36.0, projectedMajorR))
                let isGlobular = (target.openNGCType == "GCl")

                // 1. Soft unresolved starlight haze
                var cCtx = context
                cCtx.blendMode = nv ? .normal : .plusLighter
                let hazeR = r * (isGlobular ? 1.45 : 1.25)
                let hazeRect = CGRect(x: pt.x - hazeR, y: pt.y - hazeR, width: hazeR * 2, height: hazeR * 2)
                cCtx.opacity = (isGlobular ? 0.56 : 0.24) * magVisibility * alpha
                cCtx.draw(isGlobular ? resolvedGlobular : resolvedOpenGlow, in: hazeRect)

                // 2. Delicate stippled mini-star cluster dots (zero per-frame RNG)
                let stippleStars = isGlobular
                    ? sprites.globularStippleVariants[hash % sprites.globularStippleVariants.count]
                    : sprites.openClusterStippleVariants[hash % sprites.openClusterStippleVariants.count]
                let step = isMoving ? 2 : 1
                let coolStarColor = nv ? AstroTheme.redPrimary : Color(red: 0.84, green: 0.91, blue: 1.00)
                let warmStarColor = nv ? AstroTheme.redSecondary : Color(red: 1.00, green: 0.92, blue: 0.78)
                let dotBase: CGFloat = isGlobular ? max(0.55, min(1.05, r * 0.065)) : max(0.65, min(1.25, r * 0.075))

                var idx = 0
                while idx < stippleStars.count {
                    let s = stippleStars[idx]
                    let sx = pt.x + s.dx * r
                    let sy = pt.y + s.dy * r
                    let sr = dotBase * s.radiusScale
                    let dotRect = CGRect(x: sx - sr, y: sy - sr, width: sr * 2, height: sr * 2)
                    let col = s.warmTint ? warmStarColor : coolStarColor
                    context.fill(Path(ellipseIn: dotRect), with: .color(col.opacity(s.brightness * alpha * 0.88)))
                    idx += step
                }

                // 3. Subtle dashed hairline cluster marker revealed cleanly as you zoom in or tap
                if borderAlpha > 0.06 {
                    let clusterCol = nv ? AstroTheme.redSecondary : AstroTheme.skyClusterIce
                    let circle = Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2))
                    context.stroke(
                        circle,
                        with: .color(clusterCol.opacity(borderAlpha)),
                        style: StrokeStyle(lineWidth: isSelected ? 0.85 : 0.55, dash: [2.0, 2.6])
                    )
                }

            case .milkyWay, .planet:
                if borderAlpha > 0.06 {
                    let r: CGFloat = 7.0
                    let col = nv ? AstroTheme.redPrimary : AstroTheme.instrumentCyan
                    let ring = Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2))
                    context.stroke(ring, with: .color(col.opacity(borderAlpha)), style: StrokeStyle(lineWidth: 0.65, dash: [2.5, 2.5]))
                }
            }

            // Clean zoom-responsive DSO labels (minimal at wide FOV, richer catalog + name when zoomed in or tapped)
            let qualifiesForLabel = isSelected
                || (fov > 44.0 ? (target.isMessier && (target.magnitude <= 7.8 || target.widthArcmin >= 25.0)) : (target.isMessier || target.isCaldwell || target.magnitude <= labelMagCutoff || target.widthArcmin >= 30.0))

            if showConstellations && qualifiesForLabel && !below {
                let showCommonName = (isSelected || fov <= 24.0) && !target.name.isEmpty && target.name != target.catalogID
                let labelString = showCommonName ? "\(target.catalogID) · \(target.name)" : target.catalogID
                let offset = max(9.0, min(26.0, projectedMajorR + 4.5))
                let labelOrigin = CGPoint(x: pt.x + offset, y: pt.y)
                let labelBox = CGRect(
                    x: labelOrigin.x - 2,
                    y: labelOrigin.y - 6.5,
                    width: CGFloat(labelString.count) * 5.2 + 6,
                    height: 13
                )
                if isSelected || tryPlaceLabel(labelBox, in: &occupiedLabels) {
                    let baseLabelAlpha = isSelected ? 0.96 : (0.50 + zoomDetail * 0.36) * extinction
                    let labelColor = (nv ? AstroTheme.redPrimary : dsoLabelColor(target.category)).opacity(baseLabelAlpha)
                    let text = Text(labelString)
                        .font(.system(size: isSelected ? 9.5 : 8.4, weight: isSelected ? .bold : .medium))
                        .monospacedDigit()
                        .foregroundStyle(labelColor)
                    context.draw(text, at: labelOrigin, anchor: .leading)
                }
            }
        }
    }

    private func drawCornerTicks(
        center pt: CGPoint,
        radius r: CGFloat,
        color: Color,
        lineWidth: CGFloat,
        into context: inout GraphicsContext
    ) {
        let len = max(3.0, min(7.0, r * 0.34))
        var path = Path()
        // Top-left
        path.move(to: CGPoint(x: pt.x - r, y: pt.y - r + len))
        path.addLine(to: CGPoint(x: pt.x - r, y: pt.y - r))
        path.addLine(to: CGPoint(x: pt.x - r + len, y: pt.y - r))
        // Top-right
        path.move(to: CGPoint(x: pt.x + r - len, y: pt.y - r))
        path.addLine(to: CGPoint(x: pt.x + r, y: pt.y - r))
        path.addLine(to: CGPoint(x: pt.x + r, y: pt.y - r + len))
        // Bottom-right
        path.move(to: CGPoint(x: pt.x + r, y: pt.y + r - len))
        path.addLine(to: CGPoint(x: pt.x + r, y: pt.y + r))
        path.addLine(to: CGPoint(x: pt.x + r - len, y: pt.y + r))
        // Bottom-left
        path.move(to: CGPoint(x: pt.x - r + len, y: pt.y + r))
        path.addLine(to: CGPoint(x: pt.x - r, y: pt.y + r))
        path.addLine(to: CGPoint(x: pt.x - r, y: pt.y + r - len))

        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
    }

    // MARK: - Realistic Solar System Planets (Soft Halos + Zoomed Saturn Ring Silhouette)

    private func drawPlanets(
        camera: SkyCameraBasis,
        size: CGSize,
        focal: CGFloat,
        fov: Double,
        bortleClass: Int,
        nightVision nv: Bool,
        sprites: SkyRenderSprites,
        into context: inout GraphicsContext
    ) {
        let zoomFactor = CGFloat(max(0.85, min(1.85, 60.0 / max(14.0, fov))))
        // Saturn's delicate ring silhouette emerges naturally as you zoom in (< 46° FOV)
        let saturnRingReveal = max(0.0, min(1.0, (46.0 - fov) / 22.0))
        let resolvedRedHalo = nv ? context.resolve(sprites.redStarHalo) : nil

        for planet in ephemerisCache.planets {
            guard let pt = SkyProjection.project(
                worldVector: planet.worldVector,
                camera: camera,
                viewportSize: size,
                focalLength: focal,
                margin: 28
            ) else {
                continue
            }

            let below = planet.altitude < 0
            if below && !arCameraActive { continue }

            let extinction = below ? 0.28 : SkyAtmosphere.extinctionFactor(sinAltitude: planet.worldVector.z, bortleClass: bortleClass)
            let baseColor = planetColor(planet.body.planetKey, nightVision: nv)
            let color = baseColor.opacity(extinction)

            // Scale halo and apparent disc naturally by planet brightness (Venus & Jupiter glow brightest)
            let brightness = max(0.0, min(1.0, (2.2 - planet.body.approximateMagnitude) / 6.4))
            let discRadius = CGFloat(2.4 + brightness * 1.9) * min(1.45, sqrt(zoomFactor))
            let haloRadius = discRadius * CGFloat(4.2 + brightness * 3.0)

            // 1. Soft bright feathered planetary halo
            let haloRect = CGRect(x: pt.x - haloRadius, y: pt.y - haloRadius, width: haloRadius * 2, height: haloRadius * 2)
            var haloCtx = context
            haloCtx.blendMode = nv ? .normal : .plusLighter
            haloCtx.opacity = min(0.92, (0.48 + brightness * 0.40) * extinction)
            if let redHalo = resolvedRedHalo {
                haloCtx.draw(redHalo, in: haloRect)
            } else {
                let bin = planetSpectralBin(planet.body.planetKey)
                haloCtx.draw(context.resolve(sprites.starHalos[bin]), in: haloRect)
            }

            // 2. Oriented ring silhouette for Saturn when zoomed in (back arc -> globe -> front arc)
            if planet.body.hasRings && saturnRingReveal > 0.04 {
                let saturnR = discRadius * CGFloat(1.0 + saturnRingReveal * 0.42)
                let ringRx = saturnR * CGFloat(2.15 + saturnRingReveal * 0.45)
                let ringRy = ringRx * 0.34
                let ringStroke = CGFloat(1.1 + saturnRingReveal * 0.85)
                let ringColor = nv
                    ? AstroTheme.redSecondary.opacity(0.85 * extinction * saturnRingReveal)
                    : Color(red: 0.94, green: 0.86, blue: 0.68).opacity(0.82 * extinction * saturnRingReveal)

                var sCtx = context
                sCtx.translateBy(x: pt.x, y: pt.y)
                sCtx.rotate(by: .degrees(-21.0))

                // Back ring half (behind Saturn's globe)
                let backArc = ellipticalArcPath(rx: ringRx, ry: ringRy, startDeg: 180, endDeg: 360)
                sCtx.stroke(backArc, with: .color(ringColor.opacity(0.75)), lineWidth: ringStroke)

                // Saturn's softly shaded oblate globe
                let globeRect = CGRect(x: -saturnR, y: -saturnR * 0.90, width: saturnR * 2, height: saturnR * 1.80)
                sCtx.fill(
                    Path(ellipseIn: globeRect),
                    with: .radialGradient(
                        Gradient(colors: [
                            nv ? AstroTheme.redPrimary : Color(red: 1.00, green: 0.96, blue: 0.84),
                            baseColor
                        ]),
                        center: CGPoint(x: -saturnR * 0.25, y: -saturnR * 0.25),
                        startRadius: 0.5,
                        endRadius: saturnR * 1.15
                    )
                )

                // Front ring half (crossing in front of Saturn's globe)
                let frontArc = ellipticalArcPath(rx: ringRx, ry: ringRy, startDeg: 0, endDeg: 180)
                sCtx.stroke(frontArc, with: .color(ringColor), lineWidth: ringStroke)
            } else {
                // Crisp luminous planetary disc + bright center
                let discRect = CGRect(x: pt.x - discRadius, y: pt.y - discRadius, width: discRadius * 2, height: discRadius * 2)
                context.fill(Path(ellipseIn: discRect), with: .color(color))

                if !nv {
                    let coreR = discRadius * 0.60
                    let coreRect = CGRect(x: pt.x - coreR, y: pt.y - coreR, width: coreR * 2, height: coreR * 2)
                    context.fill(Path(ellipseIn: coreRect), with: .color(Color.white.opacity(0.86 * extinction)))
                }
            }

            let labelOffset = discRadius + (planet.body.hasRings && saturnRingReveal > 0.2 ? 12.0 : 8.0)
            let label = Text(planet.body.name)
                .font(.system(size: 10.0, weight: .semibold))
                .foregroundStyle(color.opacity(0.92))
            context.draw(label, at: CGPoint(x: pt.x + labelOffset, y: pt.y), anchor: .leading)
        }
    }

    private func ellipticalArcPath(rx: CGFloat, ry: CGFloat, startDeg: Double, endDeg: Double) -> Path {
        var path = Path()
        let steps = 24
        for i in 0...steps {
            let t = Double(i) / Double(steps)
            let rad = (startDeg + (endDeg - startDeg) * t) * .pi / 180.0
            let pt = CGPoint(x: rx * CGFloat(cos(rad)), y: ry * CGFloat(sin(rad)))
            if i == 0 {
                path.move(to: pt)
            } else {
                path.addLine(to: pt)
            }
        }
        return path
    }

    private func planetSpectralBin(_ key: String) -> Int {
        switch key.lowercased() {
        case "mars": return 6     // Warm rusty orange-red
        case "jupiter": return 4  // Warm champagne ivory
        case "saturn": return 5   // Soft pale amber-gold
        case "venus": return 3    // Brilliant creamy-white
        default: return 2         // Silvery white (Mercury)
        }
    }

    // MARK: - Realistic Moon (Accurate 3D-Oriented Phase Shading + Faint Earthshine + Maria)

    private func drawMoon(
        camera: SkyCameraBasis,
        size: CGSize,
        focal: CGFloat,
        fov: Double,
        nightVision nv: Bool,
        sprites: SkyRenderSprites,
        into context: inout GraphicsContext
    ) {
        let moon = ephemerisCache.moon
        guard let pt = SkyProjection.project(
            worldVector: ephemerisCache.moonWorldVector,
            camera: camera,
            viewportSize: size,
            focalLength: focal,
            margin: 34
        ) else {
            return
        }

        let below = moon.currentPosition.altitude < 0
        if below && !arCameraActive { return }

        let k = max(0.0, min(1.0, moon.illumination))
        let alpha = below ? 0.30 : 1.0

        // Enhanced visual lunar disc that grows realistically as you zoom in
        let zoomScale = CGFloat(max(0.9, min(2.3, 60.0 / max(14.0, fov))))
        let r: CGFloat = 9.5 * sqrt(zoomScale)

        // Exact 3D sky angle pointing from Moon toward Sun so the crescent/gibbous tilts authentically
        let sunAngle = SkyAtmosphere.lunarSunDirectionAngle(
            moonWorld: ephemerisCache.moonWorldVector,
            sunWorld: ephemerisCache.sunWorldVector,
            camera: camera
        )

        // 1. Soft close lunar aureole scaled smoothly by phase illumination
        if !below && k > 0.04 {
            let aureoleR = r * CGFloat(2.4 + k * 2.2)
            let aureoleRect = CGRect(x: pt.x - aureoleR, y: pt.y - aureoleR, width: aureoleR * 2, height: aureoleR * 2)
            var glowCtx = context
            glowCtx.blendMode = nv ? .normal : .plusLighter
            glowCtx.opacity = (0.14 + k * 0.44) * (nv ? 0.45 : 1.0)
            glowCtx.draw(context.resolve(nv ? sprites.redStarHalo : sprites.starHalos[3]), in: aureoleRect)
        }

        // 2. Unlit lunar hemisphere with realistic faint cool-slate earthshine
        let discRect = CGRect(x: -r, y: -r, width: r * 2, height: r * 2)
        let discPath = Path(ellipseIn: discRect)

        var moonCtx = context
        moonCtx.translateBy(x: pt.x, y: pt.y)
        moonCtx.rotate(by: .radians(sunAngle))
        moonCtx.opacity = alpha

        let earthshineCenter: Color = nv
            ? Color(red: 0.12, green: 0.015, blue: 0.015)
            : Color(red: 0.14, green: 0.19, blue: 0.29)
        let earthshineEdge: Color = nv
            ? Color(red: 0.04, green: 0.004, blue: 0.004)
            : Color(red: 0.065, green: 0.095, blue: 0.165)

        moonCtx.fill(
            discPath,
            with: .radialGradient(
                Gradient(colors: [earthshineCenter, earthshineEdge]),
                center: CGPoint(x: -r * 0.22, y: 0),
                startRadius: r * 0.08,
                endRadius: r * 1.05
            )
        )

        // 3. Accurate illuminated crescent / quarter / gibbous / full surface (sunlit limb along +X)
        if k > 0.015 {
            let litPath: Path = (k >= 0.985)
                ? discPath
                : illuminatedMoonPhasePath(radius: r, illumination: k)

            let litBright: Color = nv
                ? AstroTheme.redPrimary
                : Color(red: 0.99, green: 0.96, blue: 0.89)
            let litLimb: Color = nv
                ? AstroTheme.redSecondary
                : Color(red: 0.84, green: 0.80, blue: 0.70)

            var litCtx = moonCtx
            litCtx.clip(to: litPath)
            litCtx.fill(
                discPath,
                with: .radialGradient(
                    Gradient(colors: [litBright, litLimb]),
                    center: CGPoint(x: r * 0.32, y: -r * 0.14),
                    startRadius: r * 0.06,
                    endRadius: r * 1.25
                )
            )

            // Subtle realistic lunar maria patches clipped neatly inside the illuminated surface
            let mariaColor: Color = nv
                ? Color.black.opacity(0.32)
                : Color(red: 0.46, green: 0.45, blue: 0.42).opacity(0.24)
            let mariaSpecs: [(dx: CGFloat, dy: CGFloat, rx: CGFloat, ry: CGFloat)] = [
                (-0.18, -0.24, 0.25, 0.20), // Mare Imbrium
                (0.22, -0.15, 0.20, 0.16),  // Mare Serenitatis
                (0.34, 0.08, 0.18, 0.14),   // Mare Tranquillitatis
                (-0.34, 0.12, 0.17, 0.22),  // Oceanus Procellarum
                (0.10, 0.30, 0.15, 0.12)    // Mare Nubium / Nectaris
            ]
            for mare in mariaSpecs {
                let mRect = CGRect(
                    x: (mare.dx - mare.rx) * r,
                    y: (mare.dy - mare.ry) * r,
                    width: mare.rx * 2 * r,
                    height: mare.ry * 2 * r
                )
                litCtx.fill(Path(ellipseIn: mRect), with: .color(mariaColor))
            }
        }

        // Delicate earthshine rim highlight so thin crescents & New Moon remain subtly legible
        let rimColor: Color = nv
            ? AstroTheme.redGridline.opacity(0.75)
            : Color(red: 0.78, green: 0.84, blue: 0.95).opacity(0.22)
        moonCtx.stroke(discPath, with: .color(rimColor), lineWidth: 0.55)

        let labelColor = AstroTheme.moonColor(nightVision: nv).opacity(below ? 0.34 : 0.90)
        let label = Text("Moon \(moon.illuminationPercent)%")
            .font(.system(size: 10.0, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(labelColor)
        context.draw(label, at: CGPoint(x: pt.x + r + 7.5, y: pt.y), anchor: .leading)
    }

    /// Exact closed elliptical terminator path centered at `(0, 0)` with sunlit limb along `+X`.
    private func illuminatedMoonPhasePath(radius r: CGFloat, illumination k: Double) -> Path {
        let steps = 40
        let termFactor = CGFloat(2.0 * k - 1.0) // -1 (New) -> 0 (Quarter) -> +1 (Full)
        var path = Path()

        // Outer sunlit limb (+X semicircle from -π/2 to +π/2)
        for i in 0...steps {
            let theta = -Double.pi / 2.0 + (Double(i) / Double(steps)) * Double.pi
            let x = r * CGFloat(cos(theta))
            let y = r * CGFloat(sin(theta))
            if i == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }

        // Elliptical terminator back from +π/2 to -π/2
        for i in stride(from: steps, through: 0, by: -1) {
            let theta = -Double.pi / 2.0 + (Double(i) / Double(steps)) * Double.pi
            let x = -termFactor * r * CGFloat(cos(theta))
            let y = r * CGFloat(sin(theta))
            path.addLine(to: CGPoint(x: x, y: y))
        }

        path.closeSubpath()
        return path
    }

    // MARK: - Frustum-Culled Tap Hit Testing

    private func handleTap(at tapPoint: CGPoint, viewport: CGSize) {
        let camera = motion.cameraBasis
        let fov = motion.verticalFovDeg
        let focal = SkyProjection.focalLength(viewportHeight: viewport.height, verticalFovDeg: fov)
        let eqToNWU = ephemerisCache.eqToNWU
        let camForwardEq = eqToNWU.toEquatorial(camera.forward)
        let minDot = SkyProjection.frustumMinDot(viewportSize: viewport, focalLength: focal)
        let hitRadius: CGFloat = 34.0

        var candidates: [HitTarget] = []
        candidates.reserveCapacity(16)

        // 1. Cached Moon
        if let pt = SkyProjection.project(
            worldVector: ephemerisCache.moonWorldVector,
            camera: camera,
            viewportSize: viewport,
            focalLength: focal
        ), hypot(pt.x - tapPoint.x, pt.y - tapPoint.y) <= hitRadius {
            candidates.append(HitTarget(point: pt, selection: .moon(ephemerisCache.moon), priority: 0))
        }

        // 2. Cached Solar System Planets
        let reportsByPlanetKey: [String: TargetNightReport] = Dictionary(
            targetReports.compactMap { report in
                guard let key = report.target.planetKey?.lowercased() else { return nil }
                return (key, report)
            },
            uniquingKeysWith: { first, _ in first }
        )
        for planet in ephemerisCache.planets {
            if let pt = SkyProjection.project(
                worldVector: planet.worldVector,
                camera: camera,
                viewportSize: viewport,
                focalLength: focal
            ), hypot(pt.x - tapPoint.x, pt.y - tapPoint.y) <= hitRadius {
                let matchingReport = reportsByPlanetKey[planet.body.planetKey.lowercased()]
                candidates.append(HitTarget(
                    point: pt,
                    selection: .planet(
                        name: planet.body.name,
                        planetKey: planet.body.planetKey,
                        magnitude: matchingReport?.target.magnitude ?? planet.body.approximateMagnitude,
                        coordinate: planet.coordinate,
                        diameterArcmin: planet.diameterArcmin,
                        report: matchingReport
                    ),
                    priority: 1
                ))
            }
        }

        // 3. Showcase Deep-Sky Objects (frustum-culled using precomputed unit vectors)
        if showDeepSky {
            for report in targetReports where report.target.category != .planet {
                let eq = report.target.equatorialVector
                if (eq.x * camForwardEq.x + eq.y * camForwardEq.y + eq.z * camForwardEq.z) < minDot {
                    continue
                }
                let nwu = eqToNWU.toWorldNWU(eq)
                if nwu.z > -0.10,
                   let pt = SkyProjection.project(worldVector: nwu, camera: camera, viewportSize: viewport, focalLength: focal),
                   hypot(pt.x - tapPoint.x, pt.y - tapPoint.y) <= hitRadius {
                    candidates.append(HitTarget(point: pt, selection: .target(report), priority: 2))
                }
            }
        }

        // 4. Visible Bright Stars (magnitude-sliced + frustum-culled!)
        let visibleMagLimit = starMagnitudeCutoff(forFov: fov, isMoving: false)
        let starLimit = skyStore.starCount(brighterThan: visibleMagLimit)
        let stars = skyStore.stars
        for idx in 0..<starLimit {
            let star = stars[idx]
            let eq = star.equatorialVector
            if (eq.x * camForwardEq.x + eq.y * camForwardEq.y + eq.z * camForwardEq.z) < minDot {
                continue
            }
            let nwu = eqToNWU.toWorldNWU(eq)
            if (arCameraActive || nwu.z >= -0.02),
               let pt = SkyProjection.project(worldVector: nwu, camera: camera, viewportSize: viewport, focalLength: focal),
               hypot(pt.x - tapPoint.x, pt.y - tapPoint.y) <= hitRadius {
                candidates.append(HitTarget(
                    point: pt,
                    selection: .star(star),
                    priority: star.isNamed ? 3 : 4
                ))
            }
        }

        let best = candidates
            .map { (target: $0, dist: hypot($0.point.x - tapPoint.x, $0.point.y - tapPoint.y)) }
            .min { lhs, rhs in
                if abs(lhs.dist - rhs.dist) < 9 {
                    return lhs.target.priority < rhs.target.priority
                }
                return lhs.dist < rhs.dist
            }

        selectedObject = best?.target.selection
    }

    // MARK: - Helpers

    private func deterministicHash(for id: String) -> Int {
        let h = id.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
        return abs(h)
    }

    private func deterministicTiltDegrees(for id: String) -> Double {
        Double(deterministicHash(for: id) % 150) - 75.0
    }

    private func planetColor(_ key: String, nightVision nv: Bool) -> Color {
        if nv { return AstroTheme.redPrimary }
        switch key.lowercased() {
        case "mars": return Color(red: 0.99, green: 0.56, blue: 0.40)
        case "jupiter": return Color(red: 0.99, green: 0.87, blue: 0.68)
        case "saturn": return Color(red: 0.96, green: 0.85, blue: 0.56)
        case "venus": return Color(red: 1.00, green: 0.98, blue: 0.86)
        default: return Color(red: 0.84, green: 0.89, blue: 0.96)
        }
    }

    private func dsoLabelColor(_ category: TargetCategory) -> Color {
        switch category {
        case .galaxy: return AstroTheme.skyGalaxySlate
        case .nebula: return AstroTheme.skyNebulaTeal
        case .planetaryNebula: return AstroTheme.instrumentCyan
        case .cluster: return AstroTheme.skyClusterIce
        default: return AstroTheme.instrumentCyan
        }
    }
}

// MARK: - Tapped Sky Object Quick-Info Sheet (Alt/Az, Magnitude & Live Framing Preview)

private struct SkyObjectQuickInfoSheet: View {
    let selection: SkyObjectSelection
    let ephemerisDate: Date
    @Bindable var viewModel: DashboardViewModel

    @Environment(\.dismiss) private var dismiss
    @State private var showFullTargetDetail = false

    var body: some View {
        let nv = viewModel.nightVisionEnabled
        let loc = viewModel.activeLocation
        let horiz = AstronomyEngine.horizontalCoordinate(
            for: selection.equatorialCoordinate,
            at: ephemerisDate,
            latitudeDegrees: loc.latitude,
            longitudeDegrees: loc.longitude
        )
        let angular = selection.angularSizeArcmin
        let framing = viewModel.activeRig.evaluateFraming(
            targetWidthArcmin: angular.width,
            targetHeightArcmin: angular.height
        )

        NavigationStack {
            ZStack {
                AstroCanvasBackground(nightVision: nv)

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 8) {
                                    Text(selection.displayName)
                                        .font(.title3.weight(.bold))
                                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                    Text(selection.catalogBadge)
                                        .font(.system(size: 10, weight: .bold))
                                        .tracking(0.6)
                                        .foregroundStyle(AstroTheme.accent(nightVision: nv))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(
                                            nv ? Color.black : AstroTheme.subtleSurface(nightVision: false),
                                            in: Capsule()
                                        )
                                        .overlay(
                                            Capsule().stroke(
                                                AstroTheme.hairline(nightVision: nv),
                                                lineWidth: 0.5
                                            )
                                        )
                                }
                                Text(selection.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                            }
                            Spacer()
                        }

                        HStack(spacing: 0) {
                            telemetryCell(
                                label: "ALTITUDE",
                                value: String(format: "%+.1f°", horiz.altitude),
                                accent: horiz.altitude >= 30,
                                nightVision: nv
                            )
                            telemetryDivider(nv)
                            telemetryCell(
                                label: "AZIMUTH",
                                value: String(format: "%.0f° %@", horiz.azimuth, horiz.compassDirection),
                                accent: false,
                                nightVision: nv
                            )
                            telemetryDivider(nv)
                            telemetryCell(
                                label: "MAGNITUDE",
                                value: selection.magnitudeText,
                                accent: false,
                                nightVision: nv
                            )
                        }
                        .padding(.vertical, 10)
                        .instrumentCard(nightVision: nv, cornerRadius: 12)

                        HStack(spacing: 12) {
                            let siteTZ = viewModel.snapshot?.displayTimeZone ?? viewModel.activeLocation.localTimeZone
                            compactInfoRow(label: "RA", value: selection.equatorialCoordinate.formattedRA, nightVision: nv)
                            compactInfoRow(label: "DEC", value: selection.equatorialCoordinate.formattedDec, nightVision: nv)
                            if let report = selection.framingReport, let transitText = report.formattedTransitTime {
                                compactInfoRow(label: "TRANSIT", value: transitText, nightVision: nv)
                            } else if case .moon(let info) = selection {
                                if let setTime = info.moonset {
                                    compactInfoRow(label: "MOONSET", value: AstroTimeFormat.time(setTime, timeZone: siteTZ), nightVision: nv)
                                } else if let riseTime = info.moonrise {
                                    compactInfoRow(label: "MOONRISE", value: AstroTimeFormat.time(riseTime, timeZone: siteTZ), nightVision: nv)
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .instrumentCard(nightVision: nv, cornerRadius: 12)

                        if let report = selection.framingReport {
                            let rec = FilterRecommendation.recommend(
                                for: report.target,
                                moonIllumination: viewModel.snapshot?.moon.illumination ?? 0.5,
                                moonSeparationDegrees: report.moonSeparationDegrees,
                                rig: viewModel.activeRig
                            )
                            let isDual = rec.choice == .dualBand
                            let tint = nv
                                ? (isDual ? AstroTheme.redPrimary : AstroTheme.redSecondary)
                                : (isDual ? AstroTheme.instrumentCyan : AstroTheme.instrumentSlate)
                            HStack(spacing: 8) {
                                Image(systemName: isDual ? "camera.filters" : "sun.min")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(tint)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("RECOMMENDED: \(rec.displayName)")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(tint)
                                    Text(rec.reason)
                                        .font(.system(size: 10))
                                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .instrumentCard(nightVision: nv, cornerRadius: 12)
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            FOVPreviewView(
                                rig: viewModel.activeRig,
                                targetWidthArcmin: angular.width,
                                targetHeightArcmin: angular.height,
                                positionAngleDeg: selection.positionAngleDeg,
                                targetLabel: "\(selection.catalogBadge) · \(selection.sizeLabel)",
                                framingFit: framing.fit,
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
                                .id("sky-sheet-optics-\(nv)")
                            }
                        }
                        .padding(14)
                        .instrumentCard(nightVision: nv, cornerRadius: 14)

                        if let notes = selection.notes {
                            Text(notes)
                                .font(.caption)
                                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        if let report = selection.framingReport {
                            Button {
                                showFullTargetDetail = true
                            } label: {
                                HStack {
                                    Image(systemName: "viewfinder")
                                        .font(.caption.weight(.semibold))
                                    Text("Open Full Target Details & Altitude Curve")
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.bold))
                                }
                                .foregroundStyle(nv ? AstroTheme.redPrimary : AstroTheme.primaryText(nightVision: false))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 11)
                                .background(
                                    nv ? Color.black : AstroTheme.graphiteElevated.opacity(0.92),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(
                                            nv ? AstroTheme.redPrimary.opacity(0.75) : Color.white.opacity(0.16),
                                            lineWidth: nv ? 0.85 : 0.5
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                            .sheet(isPresented: $showFullTargetDetail) {
                                if let snapshot = viewModel.snapshot {
                                    TargetDetailView(
                                        report: report,
                                        twilight: snapshot.twilight,
                                        moon: snapshot.moon,
                                        viewModel: viewModel
                                    )
                                    .presentationDetents([.large])
                                    .presentationDragIndicator(.visible)
                                }
                            }
                        }
                    }
                    .padding(16)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Sky Inspector")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(AstroTheme.accent(nightVision: nv))
                }
            }
            .toolbarBackground(AstroTheme.canvas(nightVision: nv), for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        }
    }

    private func telemetryCell(label: String, value: String, accent: Bool, nightVision nv: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 8.5, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
            Text(value)
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(
                    accent
                        ? AstroTheme.accent(nightVision: nv)
                        : AstroTheme.primaryText(nightVision: nv)
                )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
    }

    private func telemetryDivider(_ nv: Bool) -> some View {
        Rectangle()
            .fill(AstroTheme.gridline(nightVision: nv))
            .frame(width: 0.5, height: 28)
    }

    private func compactInfoRow(label: String, value: String, nightVision nv: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 8.5, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
            Text(value)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview {
    SkyMapView(viewModel: .preview())
        .preferredColorScheme(.dark)
}
