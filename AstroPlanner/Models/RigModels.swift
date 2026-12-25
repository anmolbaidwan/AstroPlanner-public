import Foundation

nonisolated enum MountMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case altAz = "Alt-Az"
    case equatorial = "Equatorial"

    var id: String { rawValue }

    var fieldRotationNote: String {
        switch self {
        case .altAz:
            "Field rotation present — keep subs 10–30s; corner stars may trail on long stacks."
        case .equatorial:
            "No field rotation — enables 30–180s+ subs and cleaner wide-frame stacking."
        }
    }
}

nonisolated enum SeestarOpticsMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case telephoto = "Telephoto"
    case wideAngle = "Wide-Angle"

    var id: String { rawValue }
}

nonisolated enum FramingFit: String, Equatable, Sendable {
    case fitsFrame = "Fits Frame"
    case mosaic = "Mosaic"
    case wideField = "Wide-Field"
    case tooSmall = "Too Small"

    var shortCode: String {
        switch self {
        case .fitsFrame: "FIT"
        case .mosaic: "MOSAIC"
        case .wideField: "WIDE"
        case .tooSmall: "SMALL"
        }
    }
}

nonisolated struct RigProfile: Identifiable, Equatable, Codable, Sendable {
    let id: String
    var name: String
    var apertureMm: Double
    var focalLengthMm: Double
    var sensorWidthMm: Double
    var sensorHeightMm: Double
    var builtInFilters: [String]
    var mountMode: MountMode
    /// Enables dual-lens Telephoto / Wide-Angle toggle (Seestar S50 Pro).
    var supportsDualMode: Bool
    var activeOpticsMode: SeestarOpticsMode
    /// Optional explicit wide-angle FOV in degrees (horizontal × vertical) when `activeOpticsMode == .wideAngle`.
    var wideFieldWidthDeg: Double?
    var wideFieldHeightDeg: Double?
    /// Optional explicit telephoto horizontal FOV override if needed for exact vendor specs.
    var telephotoOverrideDeg: Double?

    var focalRatio: Double {
        guard apertureMm > 0 else { return 0 }
        return focalLengthMm / apertureMm
    }

    /// Horizontal FOV in degrees for the currently selected optics mode.
    var fieldOfViewWidthDegrees: Double {
        if supportsDualMode && activeOpticsMode == .wideAngle {
            return wideFieldWidthDeg ?? 63.0
        }
        if let override = telephotoOverrideDeg, supportsDualMode && activeOpticsMode == .telephoto {
            // Preserve aspect ratio from sensor dimensions while matching diagonal/horizontal spec.
            return override
        }
        return Self.computeFOVDegrees(sensorDimensionMm: sensorWidthMm, focalLengthMm: focalLengthMm)
    }

    /// Vertical FOV in degrees for the currently selected optics mode.
    var fieldOfViewHeightDegrees: Double {
        if supportsDualMode && activeOpticsMode == .wideAngle {
            return wideFieldHeightDeg ?? (63.0 * (sensorHeightMm / max(sensorWidthMm, 0.1)))
        }
        let aspect = sensorHeightMm / max(sensorWidthMm, 0.1)
        return fieldOfViewWidthDegrees * aspect
    }

    var formattedFOV: String {
        let w = fieldOfViewWidthDegrees
        let h = fieldOfViewHeightDegrees
        if w >= 10 {
            return String(format: "%.0f° × %.0f°", w, h)
        }
        return String(format: "%.2f° × %.2f°", w, h)
    }

    var formattedSummary: String {
        if supportsDualMode && activeOpticsMode == .wideAngle {
            return String(format: "Wide %.0f° FOV  ·  %@", fieldOfViewWidthDegrees, mountMode.rawValue)
        }
        return String(format: "%.0fmm f/%.1f  ·  %.1f°  ·  %@", apertureMm, focalRatio, fieldOfViewWidthDegrees, mountMode.rawValue)
    }

    /// Horizontal telephoto FOV width in degrees (respecting vendor override when present).
    var telephotoFOVWidthDegrees: Double {
        if let override = telephotoOverrideDeg, supportsDualMode {
            return override
        }
        return Self.computeFOVDegrees(sensorDimensionMm: sensorWidthMm, focalLengthMm: focalLengthMm)
    }

    /// Horizontal wide-angle FOV width in degrees for dual-mode rigs.
    var wideAngleFOVWidthDegrees: Double {
        wideFieldWidthDeg ?? 63.0
    }

    /// Dynamic segmented-picker label for telephoto optics mode (never hardcoded to Seestar 2.8°).
    var telephotoModeLabel: String {
        String(format: "Telephoto %.1f°", telephotoFOVWidthDegrees)
    }

    /// Dynamic segmented-picker label for wide-angle optics mode (never hardcoded to Seestar 63°).
    var wideAngleModeLabel: String {
        String(format: "Wide-Angle %.0f°", wideAngleFOVWidthDegrees)
    }

    /// Best matching narrowband / dual-band filter installed on this rig, if any.
    var primaryNarrowbandFilter: String? {
        builtInFilters.first { Self.isNarrowbandFilterName($0) }
    }

    /// Best matching broadband / UV-IR Cut filter installed on this rig, if any.
    var primaryBroadbandFilter: String? {
        if let explicit = builtInFilters.first(where: { Self.isBroadbandFilterName($0) }) {
            return explicit
        }
        return builtInFilters.first { !Self.isNarrowbandFilterName($0) }
    }

    var hasNarrowbandFilter: Bool {
        primaryNarrowbandFilter != nil
    }

    static func isNarrowbandFilterName(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        let tokens = ["dual", "ha", "h-alpha", "oiii", "o3", "sii", "s2", "narrow", "extreme", "enhance", "ultimate", "alp-t", "nb", "sho", "tri-band", "quad"]
        return tokens.contains { lower.contains($0) }
    }

    static func isBroadbandFilterName(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        let tokens = ["uv", "ir", "cut", "l-pro", "broad", "lum", "clear", "cls", "rgb", "lp"]
        return tokens.contains { lower.contains($0) }
    }

    /// Computes framing fit classification from target angular size (arcmin) against active rig FOV.
    func evaluateFraming(targetWidthArcmin: Double, targetHeightArcmin: Double) -> (fit: FramingFit, coverageRatio: Double) {
        let fovMinArcmin = min(fieldOfViewWidthDegrees, fieldOfViewHeightDegrees) * 60.0
        let fovMaxArcmin = max(fieldOfViewWidthDegrees, fieldOfViewHeightDegrees) * 60.0
        let targetMajor = max(targetWidthArcmin, targetHeightArcmin)
        let ratio = targetMajor / max(fovMaxArcmin, 1.0)

        if supportsDualMode && activeOpticsMode == .wideAngle {
            if targetMajor >= 180 || ratio >= 0.08 {
                return (.wideField, ratio)
            }
            return (.tooSmall, ratio)
        }

        if fovMaxArcmin >= 600 {
            return (targetMajor >= 120 ? .wideField : .tooSmall, ratio)
        }

        if targetMajor > fovMaxArcmin * 0.92 {
            return (.mosaic, ratio)
        } else if targetMajor < fovMinArcmin * 0.045 {
            return (.tooSmall, ratio)
        } else {
            return (.fitsFrame, ratio)
        }
    }

    static func computeFOVDegrees(sensorDimensionMm: Double, focalLengthMm: Double) -> Double {
        guard focalLengthMm > 0, sensorDimensionMm > 0 else { return 1.0 }
        return 2.0 * atan(sensorDimensionMm / (2.0 * focalLengthMm)) * 180.0 / .pi
    }

    /// Pre-populated default rig: Seestar S50 Pro (50mm aperture, 260mm focal length,
    /// Telephoto 2.8° / Wide-Angle 63° dual mode, built-in UV/IR-Cut & Dual-Band OIII/Ha filters).
    static let seestarS50Pro = RigProfile(
        id: "rig-seestar-s50-pro",
        name: "Seestar S50 Pro",
        apertureMm: 50,
        focalLengthMm: 260,
        // Sensor width chosen so 2 * atan(w / 520) ≈ 2.8° horizontal in Telephoto mode (16:9 ratio).
        sensorWidthMm: 12.71,
        sensorHeightMm: 7.15,
        builtInFilters: ["UV/IR-Cut", "Dual-Band OIII/Ha"],
        mountMode: .altAz,
        supportsDualMode: true,
        activeOpticsMode: .telephoto,
        wideFieldWidthDeg: 63.0,
        wideFieldHeightDeg: 35.4,
        telephotoOverrideDeg: 2.8
    )

    static let defaultProfiles: [RigProfile] = [seestarS50Pro]
}
