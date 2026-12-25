import CoreGraphics
import CoreLocation
import MapKit
import SwiftUI
import UIKit

/// Tab 3 — Bortle / Light-Pollution Satellite Map View with:
/// 1. Parent-tile overzooming NASA GIBS VIIRS Black Marble nighttime lights tiles (0.50 default opacity)
///    with an adjustable opacity slider down to street level.
/// 2. Tap-anywhere interactive site inspection pin reporting coordinates, estimated SQM, and estimated Bortle class ("est.").
/// 3. "Aurora" button opening the NOAA SWPC live hemisphere Polar Oval forecast sheet (AM/PM timestamps & lead time).
struct AstroMapView: View {
    @Bindable var viewModel: DashboardViewModel
    var isActiveTab: Bool = true

    @State private var lightPollutionSource: LightPollutionLayerSource = .blackMarble
    @State private var lightPollutionOpacity: Double = LightPollutionLayerSource.blackMarble.defaultOpacity
    @State private var showPolarOvalSheet = false
    @State private var activeSiteSample: LightPollutionSample?
    @State private var inspectedSample: LightPollutionSample?
    @State private var cameraRequest: MapCameraRequest?
    @State private var pendingLocationForMap: ObservingLocation?
    @State private var lastCenteredLocationKey: String = ""
    @State private var lastSampledLocationKey: String = ""

    struct MapCameraRequest: Equatable {
        let id = UUID()
        let region: MKCoordinateRegion
        let animated: Bool

        static func == (lhs: MapCameraRequest, rhs: MapCameraRequest) -> Bool {
            lhs.id == rhs.id
        }
    }

    var body: some View {
        let nv = viewModel.nightVisionEnabled
        let activeLoc = viewModel.activeLocation
        let currentOpacity = lightPollutionOpacity

        let locationKey = "\(activeLoc.id)|\(String(format: "%.4f", activeLoc.latitude))|\(String(format: "%.4f", activeLoc.longitude))"

        ZStack {
            // Precision MKMapView with Hybrid satellite base & parent-tile overzooming light-pollution tiles
            AstroPrecisionMapRepresentable(
                activeLocation: activeLoc,
                lightPollutionSource: lightPollutionSource,
                lightPollutionOpacity: currentOpacity,
                inspectedCoordinate: inspectedSample?.coordinate,
                nightVision: nv,
                isActiveTab: isActiveTab,
                cameraRequest: cameraRequest,
                onTapCoordinate: { coord in
                    inspectCoordinate(coord)
                }
            )
            .ignoresSafeArea()
            .overlay {
                // Dark-adaptation red filter tint when Red Night Mode is active
                if nv {
                    Color(red: 0.48, green: 0.0, blue: 0.0)
                        .opacity(0.54)
                        .blendMode(.multiply)
                        .allowsHitTesting(false)
                        .ignoresSafeArea()
                }
            }

            // Floating HUD Controls, Inspection Card & Bortle Legend
            VStack(spacing: 10) {
                topControlsRow(nightVision: nv)
                    .padding(.horizontal, 14)
                    .padding(.top, 8)

                secondaryControlsBar(nightVision: nv)
                    .padding(.horizontal, 14)

                Spacer()

                if let sample = inspectedSample {
                    inspectionCard(sample: sample, nightVision: nv)
                        .padding(.horizontal, 14)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                bottomLegendCard(location: activeLoc, nightVision: nv)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
            }
            .animation(.snappy(duration: 0.24), value: inspectedSample != nil)
        }
        .onAppear {
            if isActiveTab {
                if cameraRequest == nil || lastCenteredLocationKey != locationKey {
                    centerOnUserSite(animated: false)
                    lastCenteredLocationKey = locationKey
                    pendingLocationForMap = nil
                }
            } else {
                pendingLocationForMap = activeLoc
            }
        }
        .onChange(of: isActiveTab) { _, active in
            if active, pendingLocationForMap != nil || cameraRequest == nil || lastCenteredLocationKey != locationKey {
                centerOnUserSite(animated: false)
                lastCenteredLocationKey = locationKey
                pendingLocationForMap = nil
            }
        }
        .task(id: isActiveTab ? locationKey : "inactive") {
            guard isActiveTab, lastSampledLocationKey != locationKey else { return }
            activeSiteSample = LightPollutionSample.estimated(
                latitude: activeLoc.latitude,
                longitude: activeLoc.longitude
            )
            lastSampledLocationKey = locationKey
        }
        .onChange(of: locationKey) { _, newKey in
            if isActiveTab {
                centerOnUserSite(animated: true)
                lastCenteredLocationKey = newKey
                pendingLocationForMap = nil
            } else {
                pendingLocationForMap = activeLoc
            }
        }
        .sheet(isPresented: $showPolarOvalSheet) {
            PolarOvalSheet(viewModel: viewModel)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Top Floating Controls

    private func topControlsRow(nightVision nv: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            // Active light-pollution satellite layer pill (NASA GIBS VIIRS Black Marble)
            HStack(spacing: 6) {
                Image(systemName: "globe.americas.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AstroTheme.accent(nightVision: nv))
                Text(lightPollutionSource.rawValue)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .adaptiveGlass(nightVision: nv, in: Capsule(), interactive: false)

            Spacer(minLength: 4)

            // Quick utility pills: Re-center & Red Night Mode
            HStack(spacing: 2) {
                Button {
                    centerOnUserSite(animated: true)
                    Task { await viewModel.useCurrentLocation(fallbackSilently: true) }
                } label: {
                    if viewModel.isLocating {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(AstroTheme.accent(nightVision: nv))
                            .frame(width: 32, height: 32)
                    } else {
                        Image(systemName: "location.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(AstroTheme.accent(nightVision: nv))
                            .frame(width: 32, height: 32)
                            .contentShape(Circle())
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Re-center map on current location")

                Button {
                    viewModel.toggleNightVision()
                } label: {
                    Image(systemName: nv ? "eye.fill" : "eye")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(nv ? AstroTheme.redPrimary : AstroTheme.primaryText(nightVision: false))
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(nv ? "Disable Red Night Mode" : "Enable Red Night Mode")
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .adaptiveGlass(nightVision: nv, in: Capsule(), interactive: true)
        }
    }

    private func secondaryControlsBar(nightVision nv: Bool) -> some View {
        HStack(spacing: 8) {
            Button {
                showPolarOvalSheet = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AstroTheme.accent(nightVision: nv))
                    Text("Aurora")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
            .adaptiveGlass(nightVision: nv, in: Capsule(), interactive: true)
            .accessibilityLabel("Open NOAA SWPC Aurora forecast")

            Spacer()
        }
    }

    // MARK: - Interactive Tap-to-Inspect Card

    private func inspectionCard(sample: LightPollutionSample, nightVision nv: Bool) -> some View {
        let latHem = sample.latitude >= 0 ? "N" : "S"
        let lonHem = sample.longitude >= 0 ? "E" : "W"
        let coordText = String(format: "%.3f°%@, %.3f°%@", abs(sample.latitude), latHem, abs(sample.longitude), lonHem)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AstroTheme.accent(nightVision: nv))

                Text("INSPECTED SITE")
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))

                Text(coordText)
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))

                Spacer()

                Button {
                    inspectedSample = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss site inspection pin")
            }

            HStack(spacing: 8) {
                // Bortle est. pill (pure black + red border in Red Night Mode)
                Text("Bortle \(sample.bortleClass) est.")
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        nv
                            ? Color.black
                            : BortleEstimator.mapColor(for: sample.bortleClass, nightVision: false).opacity(0.42),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().stroke(
                            nv ? AstroTheme.redBorder : AstroTheme.hairline(nightVision: false),
                            lineWidth: nv ? 0.8 : 0.5
                        )
                    )

                // Zenith SQM est.
                Text(String(format: "SQM %.2f est.", sample.sqm))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.accent(nightVision: nv))

                Spacer()
            }

            Text("\(sample.description) · \(sample.milkyWayNote)")
                .font(.caption2)
                .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                .lineLimit(2)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .adaptiveGlass(nightVision: nv, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Floating Bottom Bortle Legend Card

    private func bottomLegendCard(location: ObservingLocation, nightVision nv: Bool) -> some View {
        let displayBortle = activeSiteSample?.bortleClass ?? location.bortleClass
        let displaySQM = activeSiteSample?.sqm ?? location.estimatedSQM
        let currentOpacity = lightPollutionOpacity

        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(lightPollutionSource.subtitle.uppercased())
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.7)
                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                    .lineLimit(1)
                Spacer()
                Text("B\(displayBortle) · SQM \(String(format: "%.1f", displaySQM)) est.")
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.accent(nightVision: nv))
            }

            // Overlay opacity slider (Black Marble default 50%)
            HStack(spacing: 8) {
                Text("OPACITY")
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))

                Slider(value: $lightPollutionOpacity, in: 0.10...0.95, step: 0.05)
                    .tint(AstroTheme.accent(nightVision: nv))
                    .controlSize(.mini)
                    .accessibilityLabel("Light pollution overlay opacity")

                Text("\(Int((currentOpacity * 100).rounded()))%")
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                    .frame(width: 32, alignment: .trailing)
            }

            // Compact 1–9 Bortle color legend chips
            HStack(spacing: 3) {
                ForEach(1...9, id: \.self) { bClass in
                    let isSite = displayBortle == bClass
                    VStack(spacing: 2) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(BortleEstimator.mapColor(for: bClass, nightVision: nv))
                            .frame(height: 8)
                            .overlay(
                                RoundedRectangle(cornerRadius: 3)
                                    .stroke(
                                        isSite ? AstroTheme.primaryText(nightVision: nv) : Color.clear,
                                        lineWidth: isSite ? 1.2 : 0
                                    )
                            )
                        Text("\(bClass)")
                            .font(.system(size: 8.5, weight: isSite ? .bold : .medium))
                            .monospacedDigit()
                            .foregroundStyle(
                                isSite
                                    ? AstroTheme.primaryText(nightVision: nv)
                                    : AstroTheme.tertiaryText(nightVision: nv)
                            )
                    }
                    .frame(maxWidth: .infinity)
                }
            }

            HStack {
                Text("1–2 Dark (≥21.7)")
                Spacer()
                Text("4–5 Rural/Sub")
                Spacer()
                Text("Tap map to inspect SQM")
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
            }
            .font(.system(size: 8.5, weight: .medium))
            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .adaptiveGlass(nightVision: nv, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Actions

    private func inspectCoordinate(_ coordinate: CLLocationCoordinate2D) {
        inspectedSample = LightPollutionSample.estimated(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
    }

    private func defaultRegion(for coordinate: CLLocationCoordinate2D) -> MKCoordinateRegion {
        let safeLat = coordinate.latitude.isFinite ? max(-85.0, min(85.0, coordinate.latitude)) : 0.0
        let safeLon = ObservingLocation.normalizeLongitude(coordinate.longitude)
        let safeCenter = CLLocationCoordinate2D(latitude: safeLat, longitude: safeLon)
        return MKCoordinateRegion(
            center: safeCenter,
            span: MKCoordinateSpan(latitudeDelta: 3.5, longitudeDelta: 3.5)
        )
    }

    private func centerOnUserSite(animated: Bool) {
        cameraRequest = MapCameraRequest(
            region: defaultRegion(for: viewModel.activeLocation.coordinate),
            animated: animated
        )
    }
}

// MARK: - MKMapView Precision Representable (Bortle / Light-Pollution Overlays Only)

private final class ActiveSiteAnnotation: NSObject, MKAnnotation {
    dynamic var coordinate: CLLocationCoordinate2D
    var title: String?
    var bortleClass: Int

    init(coordinate: CLLocationCoordinate2D, title: String, bortleClass: Int) {
        self.coordinate = coordinate
        self.title = title
        self.bortleClass = bortleClass
    }
}

private final class InspectedSiteAnnotation: NSObject, MKAnnotation {
    dynamic var coordinate: CLLocationCoordinate2D

    init(coordinate: CLLocationCoordinate2D) {
        self.coordinate = coordinate
    }
}

private struct AstroPrecisionMapRepresentable: UIViewRepresentable {
    let activeLocation: ObservingLocation
    let lightPollutionSource: LightPollutionLayerSource
    let lightPollutionOpacity: Double
    let inspectedCoordinate: CLLocationCoordinate2D?
    let nightVision: Bool
    let isActiveTab: Bool
    let cameraRequest: AstroMapView.MapCameraRequest?
    let onTapCoordinate: (CLLocationCoordinate2D) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onTapCoordinate: onTapCoordinate)
    }

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView(frame: .zero)
        // Hybrid satellite imagery preserves roads/terrain underneath transparent light-pollution tiles
        mapView.preferredConfiguration = MKHybridMapConfiguration(elevationStyle: .realistic)
        mapView.showsUserLocation = true
        mapView.showsCompass = false
        mapView.showsScale = false
        mapView.pointOfInterestFilter = .excludingAll
        mapView.delegate = context.coordinator

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleMapTap(_:)))
        tap.cancelsTouchesInView = false
        mapView.addGestureRecognizer(tap)
        context.coordinator.mapView = mapView

        return mapView
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        let coord = context.coordinator
        coord.onTapCoordinate = onTapCoordinate
        coord.nightVision = nightVision
        coord.lightPollutionOpacity = lightPollutionOpacity

        // 1. Apply one-shot camera request ONLY while Map tab is active (validated & fitted to prevent MapKit NSInvalidArgumentException)
        if isActiveTab, let req = cameraRequest, coord.lastCameraRequestID != req.id {
            coord.lastCameraRequestID = req.id
            let center = req.region.center
            if CLLocationCoordinate2DIsValid(center),
               center.latitude.isFinite, center.longitude.isFinite,
               req.region.span.latitudeDelta.isFinite, req.region.span.longitudeDelta.isFinite,
               req.region.span.latitudeDelta > 0, req.region.span.longitudeDelta > 0 {
                let clampedCenter = CLLocationCoordinate2D(
                    latitude: max(-85.0, min(85.0, center.latitude)),
                    longitude: ObservingLocation.normalizeLongitude(center.longitude)
                )
                let safeRegion = MKCoordinateRegion(center: clampedCenter, span: req.region.span)
                let fitted = mapView.regionThatFits(safeRegion)
                if CLLocationCoordinate2DIsValid(fitted.center),
                   fitted.span.latitudeDelta.isFinite, fitted.span.longitudeDelta.isFinite,
                   fitted.span.latitudeDelta > 0, fitted.span.longitudeDelta > 0 {
                    mapView.setRegion(fitted, animated: req.animated)
                }
            }
        }

        // 2. Sync active observing location pin
        coord.syncActiveSiteAnnotation(on: mapView, location: activeLocation, nightVision: nightVision)

        // 3. Sync tap-to-inspect pin
        coord.syncInspectedAnnotation(on: mapView, coordinate: inspectedCoordinate, nightVision: nightVision)

        // 4. Rebuild overlays only when light-pollution source changes
        if coord.lastLightPollutionSource != lightPollutionSource {
            coord.lastLightPollutionSource = lightPollutionSource
            coord.activeLightPollutionRenderer = nil
            // Cancel any in-flight tile rendering on overlays being removed
            for existing in mapView.overlays {
                if let overzoom = existing as? OverzoomingTileOverlay {
                    overzoom.cancelPendingRequests()
                }
            }
            mapView.removeOverlays(mapView.overlays)

            switch lightPollutionSource {
            case .blackMarble:
                mapView.addOverlay(NASAWorldviewBlackMarbleOverlay(), level: .aboveRoads)
            }
        } else if let renderer = coord.activeLightPollutionRenderer {
            // Live-update tile opacity directly without rebuilding overlays
            let targetAlpha = CGFloat(lightPollutionOpacity)
            if abs(renderer.alpha - targetAlpha) > 0.005 {
                renderer.alpha = targetAlpha
            }
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        weak var mapView: MKMapView?
        weak var activeLightPollutionRenderer: MKTileOverlayRenderer?
        var onTapCoordinate: (CLLocationCoordinate2D) -> Void
        var nightVision = false
        var lightPollutionOpacity = LightPollutionLayerSource.blackMarble.defaultOpacity
        var lastCameraRequestID: UUID?
        var lastLightPollutionSource: LightPollutionLayerSource?

        private var activeAnnotation: ActiveSiteAnnotation?
        private var lastActivePinNightVision: Bool?
        private var inspectedAnnotation: InspectedSiteAnnotation?
        private var lastInspectedCoordinate: CLLocationCoordinate2D?
        private var lastInspectedNightVision: Bool?

        @MainActor private static var sitePinImageCache: [String: UIImage] = [:]
        @MainActor private static var inspectedPinImageCache: [Bool: UIImage] = [:]

        init(onTapCoordinate: @escaping (CLLocationCoordinate2D) -> Void) {
            self.onTapCoordinate = onTapCoordinate
        }

        @objc func handleMapTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let mapView else { return }
            let point = gesture.location(in: mapView)
            // Ignore taps directly on an existing annotation pin
            if let hit = mapView.hitTest(point, with: nil), hit is MKAnnotationView {
                return
            }
            let coordinate = mapView.convert(point, toCoordinateFrom: mapView)
            guard CLLocationCoordinate2DIsValid(coordinate) else { return }
            onTapCoordinate(coordinate)
        }

        @MainActor
        func syncActiveSiteAnnotation(on mapView: MKMapView, location: ObservingLocation, nightVision: Bool) {
            if let existing = activeAnnotation {
                let moved = abs(existing.coordinate.latitude - location.latitude) > 0.0001
                    || abs(existing.coordinate.longitude - location.longitude) > 0.0001
                if moved || existing.bortleClass != location.bortleClass {
                    mapView.removeAnnotation(existing)
                    let updated = ActiveSiteAnnotation(
                        coordinate: location.coordinate,
                        title: location.name,
                        bortleClass: location.bortleClass
                    )
                    activeAnnotation = updated
                    lastActivePinNightVision = nightVision
                    mapView.addAnnotation(updated)
                } else if lastActivePinNightVision != nightVision, let view = mapView.view(for: existing) {
                    lastActivePinNightVision = nightVision
                    view.image = Self.cachedSitePinImage(bortle: location.bortleClass, nightVision: nightVision)
                }
            } else {
                let ann = ActiveSiteAnnotation(
                    coordinate: location.coordinate,
                    title: location.name,
                    bortleClass: location.bortleClass
                )
                activeAnnotation = ann
                lastActivePinNightVision = nightVision
                mapView.addAnnotation(ann)
            }
        }

        @MainActor
        func syncInspectedAnnotation(on mapView: MKMapView, coordinate: CLLocationCoordinate2D?, nightVision: Bool) {
            if let coordinate, let last = lastInspectedCoordinate,
               abs(last.latitude - coordinate.latitude) < 1e-6,
               abs(last.longitude - coordinate.longitude) < 1e-6 {
                // Only update pin tint if Red Night Mode toggled; avoid removing & re-adding annotation
                if lastInspectedNightVision != nightVision,
                   let existing = inspectedAnnotation,
                   let view = mapView.view(for: existing) {
                    lastInspectedNightVision = nightVision
                    view.image = Self.cachedInspectedPinImage(nightVision: nightVision)
                }
                return
            }

            if let existing = inspectedAnnotation {
                mapView.removeAnnotation(existing)
                inspectedAnnotation = nil
            }
            lastInspectedCoordinate = coordinate
            lastInspectedNightVision = nightVision

            if let coordinate {
                let ann = InspectedSiteAnnotation(coordinate: coordinate)
                inspectedAnnotation = ann
                mapView.addAnnotation(ann)
            }
        }

        // MARK: - MKMapViewDelegate

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let blackMarble = overlay as? NASAWorldviewBlackMarbleOverlay {
                let renderer = BlackMarbleTileRenderer(tileOverlay: blackMarble)
                renderer.alpha = CGFloat(lightPollutionOpacity)
                activeLightPollutionRenderer = renderer
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is MKUserLocation { return nil }

            if let site = annotation as? ActiveSiteAnnotation {
                let id = "ActiveSitePin"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: id)
                    ?? MKAnnotationView(annotation: site, reuseIdentifier: id)
                view.annotation = site
                view.canShowCallout = false
                view.image = Self.cachedSitePinImage(bortle: site.bortleClass, nightVision: nightVision)
                view.centerOffset = CGPoint(x: 0, y: -4)
                return view
            }

            if let inspected = annotation as? InspectedSiteAnnotation {
                let id = "InspectedSitePin"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: id)
                    ?? MKAnnotationView(annotation: inspected, reuseIdentifier: id)
                view.annotation = inspected
                view.canShowCallout = false
                view.image = Self.cachedInspectedPinImage(nightVision: nightVision)
                return view
            }

            return nil
        }

        @MainActor
        private static func cachedSitePinImage(bortle: Int, nightVision: Bool) -> UIImage {
            let key = "\(bortle)-\(nightVision)"
            if let cached = sitePinImageCache[key] {
                return cached
            }
            let image = makeSitePinImage(bortle: bortle, nightVision: nightVision)
            sitePinImageCache[key] = image
            return image
        }

        @MainActor
        private static func cachedInspectedPinImage(nightVision: Bool) -> UIImage {
            if let cached = inspectedPinImageCache[nightVision] {
                return cached
            }
            let image = makeInspectedPinImage(nightVision: nightVision)
            inspectedPinImageCache[nightVision] = image
            return image
        }

        private static func makeSitePinImage(bortle: Int, nightVision: Bool) -> UIImage {
            let size = CGSize(width: 38, height: 42)
            let renderer = UIGraphicsImageRenderer(size: size)
            return renderer.image { ctx in
                let cg = ctx.cgContext
                let accent = nightVision
                    ? UIColor(red: 1.0, green: 0.23, blue: 0.19, alpha: 1.0)
                    : UIColor(red: 0.49, green: 0.83, blue: 0.99, alpha: 1.0)
                let coreBg = nightVision
                    ? UIColor.black
                    : UIColor(red: 0.05, green: 0.07, blue: 0.11, alpha: 0.96)

                // Outer restrained halo
                cg.setFillColor(accent.withAlphaComponent(0.22).cgColor)
                cg.fillEllipse(in: CGRect(x: 7, y: 2, width: 24, height: 24))

                // Inner obsidian ring
                cg.setFillColor(coreBg.cgColor)
                cg.fillEllipse(in: CGRect(x: 12, y: 7, width: 14, height: 14))

                // Precision center dot
                cg.setFillColor(accent.cgColor)
                cg.fillEllipse(in: CGRect(x: 15, y: 10, width: 8, height: 8))

                // Bortle badge pill
                let badgeRect = CGRect(x: 6, y: 26, width: 26, height: 14)
                let path = UIBezierPath(roundedRect: badgeRect, cornerRadius: 7)
                coreBg.setFill()
                path.fill()
                let borderColor = nightVision
                    ? accent.withAlphaComponent(0.85)
                    : UIColor.white.withAlphaComponent(0.24)
                borderColor.setStroke()
                path.lineWidth = 0.7
                path.stroke()

                let label = "B\(bortle)" as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .bold),
                    .foregroundColor: nightVision ? accent : UIColor(red: 0.96, green: 0.97, blue: 0.98, alpha: 1.0)
                ]
                let textSize = label.size(withAttributes: attrs)
                label.draw(
                    at: CGPoint(
                        x: badgeRect.midX - textSize.width / 2,
                        y: badgeRect.midY - textSize.height / 2
                    ),
                    withAttributes: attrs
                )
            }
        }

        private static func makeInspectedPinImage(nightVision: Bool) -> UIImage {
            let size = CGSize(width: 28, height: 28)
            let renderer = UIGraphicsImageRenderer(size: size)
            return renderer.image { ctx in
                let cg = ctx.cgContext
                let ringColor = nightVision
                    ? UIColor(red: 1.0, green: 0.23, blue: 0.19, alpha: 1.0)
                    : UIColor(red: 0.96, green: 0.97, blue: 0.98, alpha: 0.95)

                cg.setFillColor(ringColor.withAlphaComponent(0.20).cgColor)
                cg.fillEllipse(in: CGRect(x: 2, y: 2, width: 24, height: 24))

                cg.setStrokeColor(ringColor.cgColor)
                cg.setLineWidth(1.6)
                cg.strokeEllipse(in: CGRect(x: 6, y: 6, width: 16, height: 16))

                cg.setFillColor(ringColor.cgColor)
                cg.fillEllipse(in: CGRect(x: 11.5, y: 11.5, width: 5, height: 5))
            }
        }
    }
}

#Preview {
    AstroMapView(viewModel: .preview(profile: .clearNight))
        .preferredColorScheme(.dark)
}
