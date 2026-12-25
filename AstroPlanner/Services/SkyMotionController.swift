import CoreMotion
import Foundation
import Observation
import UIKit

/// Streams device attitude from CoreMotion using `.xMagneticNorthZVertical` and directly maps
/// `deviceMotion.attitude.rotationMatrix` rows (Rᵀ: device → world NWU) to a 3D camera basis
/// pointing out the back of the phone (-Z_device), calibrated to the active screen orientation.
/// Eliminates Euler pitch/yaw/roll gimbal lock and provides a smooth 1:1 "window into the sky"
/// feel, with an interactive touch-drag fallback when sensors are paused or unavailable.
@MainActor
@Observable
final class SkyMotionController {
    /// Smoothed camera viewing azimuth in degrees (0 = North, 90 = East, 180 = South, 270 = West).
    var viewAzimuthDeg: Double = 180.0
    /// Smoothed camera viewing altitude in degrees (-90 = nadir, 0 = horizon, +90 = zenith).
    var viewAltitudeDeg: Double = 24.0
    /// Quantized integer HUD telemetry so outer chrome only re-renders when displayed degrees change.
    private(set) var hudAzimuthDeg: Int = 180
    private(set) var hudAltitudeDeg: Int = 24
    private(set) var hudCompassDirection: String = "S"
    /// Vertical field of view in degrees (pinch-to-zoom between 14° and 88°; 60° matches iPhone wide lens).
    var verticalFovDeg: Double = 60.0
    /// Full 3D orthonormal camera basis in world NWU frame (X = North, Y = West, Z = Up).
    var cameraBasis: SkyCameraBasis = SkyCameraBasis.from(azimuthDeg: 180.0, altitudeDeg: 24.0)
    /// Whether live CoreMotion tracking is actively streaming.
    var isTrackingMotion = false
    /// True during active touch-drag, pinch-zoom, or fast gyro pan to enable dynamic faint-star LOD.
    var isActivelyMoving = false
    /// Whether hardware motion sensors are available on this device.
    let motionAvailable: Bool

    private let motionManager = CMMotionManager()
    private var smoothedForward = SkyVector3(x: -1, y: 0, z: 0)
    private var smoothedUp = SkyVector3(x: 0, y: 0, z: 1)
    private var hasInitialSample = false
    private var lastMotionSettledFrames = 0
    /// Responsive low-pass smoothing factor tuned for 60fps 1:1 tracking without micro-jitter.
    private let alpha: Double = 0.28

    init() {
        self.motionAvailable = motionManager.isDeviceMotionAvailable
    }

    func start() {
        guard motionManager.isDeviceMotionAvailable, !isTrackingMotion else { return }
        motionManager.deviceMotionUpdateInterval = 1.0 / 60.0
        hasInitialSample = false
        lastMotionSettledFrames = 0

        let available = CMMotionManager.availableAttitudeReferenceFrames()
        let frame: CMAttitudeReferenceFrame = available.contains(.xMagneticNorthZVertical)
            ? .xMagneticNorthZVertical
            : (available.contains(.xTrueNorthZVertical)
                ? .xTrueNorthZVertical
                : .xArbitraryCorrectedZVertical)

        motionManager.startDeviceMotionUpdates(using: frame, to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let orientation = Self.currentInterfaceOrientation()
            self.ingest(motion.attitude.rotationMatrix, orientation: orientation)
        }
        isTrackingMotion = true
    }

    func stop() {
        guard isTrackingMotion else { return }
        motionManager.stopDeviceMotionUpdates()
        isTrackingMotion = false
        if isActivelyMoving {
            isActivelyMoving = false
        }
    }

    func setInteracting(_ interacting: Bool) {
        if isActivelyMoving != interacting {
            isActivelyMoving = interacting
        }
    }

    func applyDragDelta(deltaAzimuth: Double, deltaAltitude: Double) {
        if isTrackingMotion {
            stop()
        }
        var az = (viewAzimuthDeg + deltaAzimuth).truncatingRemainder(dividingBy: 360.0)
        if az < 0 { az += 360.0 }
        viewAzimuthDeg = az
        viewAltitudeDeg = max(-60.0, min(88.0, viewAltitudeDeg + deltaAltitude))
        cameraBasis = SkyCameraBasis.from(azimuthDeg: viewAzimuthDeg, altitudeDeg: viewAltitudeDeg)
        updateQuantizedHUD(azimuth: viewAzimuthDeg, altitude: viewAltitudeDeg)
    }

    func applyZoomScale(_ scale: Double, baseFov: Double) {
        let clampedScale = max(0.35, min(4.2, scale))
        verticalFovDeg = max(14.0, min(88.0, baseFov / clampedScale))
    }

    /// Maps a CoreMotion `CMRotationMatrix` (which transforms Reference NWU → Device)
    /// into a world NWU camera basis (X = North, Y = West, Z = Up) pointing out the back of
    /// the device (`-Z_device`), calibrated to the given interface orientation.
    static func cameraBasis(
        from m: CMRotationMatrix,
        orientation: UIInterfaceOrientation = .portrait
    ) -> SkyCameraBasis {
        let devXWorld = SkyVector3(x: m.m11, y: m.m12, z: m.m13)
        let devYWorld = SkyVector3(x: m.m21, y: m.m22, z: m.m23)
        let rearCameraWorld = SkyVector3(x: -m.m31, y: -m.m32, z: -m.m33).normalized()

        let screenUpRaw: SkyVector3
        switch orientation {
        case .landscapeLeft:
            // Home indicator on left, device top (+Y) on right → screen up is -X_device
            screenUpRaw = SkyVector3(x: -devXWorld.x, y: -devXWorld.y, z: -devXWorld.z)
        case .landscapeRight:
            // Home indicator on right, device top (+Y) on left → screen up is +X_device
            screenUpRaw = devXWorld
        case .portraitUpsideDown:
            screenUpRaw = SkyVector3(x: -devYWorld.x, y: -devYWorld.y, z: -devYWorld.z)
        default:
            // Portrait: screen up is +Y_device
            screenUpRaw = devYWorld
        }

        let right = SkyVector3.cross(rearCameraWorld, screenUpRaw).normalized()
        let up = SkyVector3.cross(right, rearCameraWorld).normalized()
        return SkyCameraBasis(forward: rearCameraWorld, right: right, up: up)
    }

    private func ingest(_ matrix: CMRotationMatrix, orientation: UIInterfaceOrientation) {
        let rawBasis = Self.cameraBasis(from: matrix, orientation: orientation)

        let prevForward = smoothedForward
        if !hasInitialSample {
            smoothedForward = rawBasis.forward
            smoothedUp = rawBasis.up
            hasInitialSample = true
        } else {
            smoothedForward = SkyVector3(
                x: smoothedForward.x + alpha * (rawBasis.forward.x - smoothedForward.x),
                y: smoothedForward.y + alpha * (rawBasis.forward.y - smoothedForward.y),
                z: smoothedForward.z + alpha * (rawBasis.forward.z - smoothedForward.z)
            ).normalized()

            smoothedUp = SkyVector3(
                x: smoothedUp.x + alpha * (rawBasis.up.x - smoothedUp.x),
                y: smoothedUp.y + alpha * (rawBasis.up.y - smoothedUp.y),
                z: smoothedUp.z + alpha * (rawBasis.up.z - smoothedUp.z)
            ).normalized()
        }

        // Detect rapid device rotation for dynamic faint-star LOD (cos(1.2°) ≈ 0.99978)
        let stepDot = SkyVector3.dot(prevForward, smoothedForward)
        if stepDot < 0.99978 {
            lastMotionSettledFrames = 0
            if !isActivelyMoving {
                isActivelyMoving = true
            }
        } else if isActivelyMoving {
            lastMotionSettledFrames += 1
            if lastMotionSettledFrames >= 8 {
                isActivelyMoving = false
            }
        }

        // Gram-Schmidt re-orthonormalize camera basis to guarantee zero drift and zero gimbal lock.
        let fwd = smoothedForward
        let right = SkyVector3.cross(fwd, smoothedUp).normalized()
        let up = SkyVector3.cross(right, fwd).normalized()
        cameraBasis = SkyCameraBasis(forward: fwd, right: right, up: up)

        // Derive azimuth (N=0, E=90, S=180, W=270) & altitude from look vector for HUD telemetry.
        let altitudeRad = asin(max(-1.0, min(1.0, fwd.z)))
        let eastComponent = -fwd.y
        var azDeg = atan2(eastComponent, fwd.x) * 180.0 / .pi
        if azDeg < 0 { azDeg += 360.0 }

        viewAltitudeDeg = altitudeRad * 180.0 / .pi
        viewAzimuthDeg = azDeg
        updateQuantizedHUD(azimuth: azDeg, altitude: viewAltitudeDeg)
    }

    private func updateQuantizedHUD(azimuth: Double, altitude: Double) {
        let roundedAz = ((azimuth.safeRoundedInt() % 360) + 360) % 360
        let roundedAlt = altitude.safeRoundedInt()
        if hudAzimuthDeg != roundedAz {
            hudAzimuthDeg = roundedAz
            let dir = HorizontalCoordinate(altitude: altitude, azimuth: azimuth).compassDirection
            if hudCompassDirection != dir {
                hudCompassDirection = dir
            }
        }
        if hudAltitudeDeg != roundedAlt {
            hudAltitudeDeg = roundedAlt
        }
    }

    private static func currentInterfaceOrientation() -> UIInterfaceOrientation {
        for scene in UIApplication.shared.connectedScenes {
            if let windowScene = scene as? UIWindowScene,
               windowScene.activationState == .foregroundActive {
                return windowScene.effectiveGeometry.interfaceOrientation
            }
        }
        if let firstScene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            return firstScene.effectiveGeometry.interfaceOrientation
        }
        return .portrait
    }
}
