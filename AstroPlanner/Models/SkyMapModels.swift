import CoreGraphics
import Foundation
import Observation
import SwiftUI

nonisolated struct BrightStar: Identifiable, Equatable, Codable, Sendable {
    let id: String
    let name: String
    let constellation: String
    let raHours: Double
    let decDeg: Double
    let magnitude: Double
    /// Hipparcos catalog identifier (from HYG v4.4).
    let hip: Int?
    /// Yale Bright Star (Harvard Revised) identifier (from HYG v4.4).
    let hr: Int?
    /// Johnson B-V color index (`ci` from HYG v4.4).
    let colorIndexBV: Double?
    /// Rough spectral color category derived from B-V `ci`.
    let colorTemp: StarColorTemp
    /// True for proper-named / primary Bayer stars.
    let isNamed: Bool
    /// Precomputed J2000 equatorial unit vector for 60fps matrix projection.
    let equatorialVector: SkyVector3
    /// Precomputed physical RGB tint from B-V `ci` (Ballesteros' blackbody approximation).
    let tintRed: Double
    let tintGreen: Double
    let tintBlue: Double

    enum StarColorTemp: String, Codable, Sendable {
        case blueWhite, white, yellowWhite, orange
    }

    /// Compact HYG v4.4 keys (`i`, `n`, `h`, `r`, `a`, `d`, `m`, `c`, `k`) + legacy fallback keys.
    private enum CompactKeys: String, CodingKey {
        case i, n, h, r, a, d, m, c, k
    }

    private enum LegacyKeys: String, CodingKey {
        case id, name, constellation, raHours, decDeg, magnitude, colorTemp, isNamed
    }

    init(
        id: String,
        name: String,
        constellation: String,
        raHours: Double,
        decDeg: Double,
        magnitude: Double,
        colorTemp: StarColorTemp? = nil,
        isNamed: Bool? = nil,
        hip: Int? = nil,
        hr: Int? = nil,
        colorIndexBV: Double? = nil,
        precomputedEquatorialVector: SkyVector3? = nil,
        precomputedRGB: (r: Double, g: Double, b: Double)? = nil
    ) {
        self.id = id
        self.name = name
        self.constellation = constellation
        self.raHours = raHours
        self.decDeg = decDeg
        self.magnitude = magnitude
        self.hip = hip
        self.hr = hr
        self.colorIndexBV = colorIndexBV
        self.isNamed = isNamed ?? !name.isEmpty

        let resolvedTemp: StarColorTemp
        if let colorTemp {
            resolvedTemp = colorTemp
        } else if let bv = colorIndexBV {
            if bv < 0.05 { resolvedTemp = .blueWhite }
            else if bv < 0.42 { resolvedTemp = .white }
            else if bv < 0.85 { resolvedTemp = .yellowWhite }
            else { resolvedTemp = .orange }
        } else {
            resolvedTemp = .white
        }
        self.colorTemp = resolvedTemp

        let rgb = precomputedRGB ?? Self.rgbFromBV(colorIndexBV, fallback: resolvedTemp)
        self.tintRed = rgb.r
        self.tintGreen = rgb.g
        self.tintBlue = rgb.b
        self.equatorialVector = precomputedEquatorialVector
            ?? SkyProjection.equatorialUnitVector(raHours: raHours, decDeg: decDeg)
    }

    init(from decoder: Decoder) throws {
        if let compact = try? decoder.container(keyedBy: CompactKeys.self),
           compact.contains(.i),
           compact.contains(.a) {
            let id = try compact.decode(String.self, forKey: .i)
            let proper = try compact.decodeIfPresent(String.self, forKey: .n) ?? ""
            let hip = try compact.decodeIfPresent(Int.self, forKey: .h)
            let hr = try compact.decodeIfPresent(Int.self, forKey: .r)
            let ra = try compact.decode(Double.self, forKey: .a)
            let dec = try compact.decode(Double.self, forKey: .d)
            let mag = try compact.decode(Double.self, forKey: .m)
            let ci = try compact.decodeIfPresent(Double.self, forKey: .c)
            let con = try compact.decodeIfPresent(String.self, forKey: .k) ?? ""
            let displayName: String
            if !proper.isEmpty {
                displayName = proper
            } else if let hr {
                displayName = "HR \(hr)"
            } else if let hip {
                displayName = "HIP \(hip)"
            } else {
                displayName = id.uppercased()
            }
            self.init(
                id: id,
                name: displayName,
                constellation: con,
                raHours: ra,
                decDeg: dec,
                magnitude: mag,
                colorTemp: nil,
                isNamed: !proper.isEmpty,
                hip: hip,
                hr: hr,
                colorIndexBV: ci
            )
            return
        }

        let c = try decoder.container(keyedBy: LegacyKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        let name = try c.decode(String.self, forKey: .name)
        let constellation = try c.decode(String.self, forKey: .constellation)
        let raHours = try c.decode(Double.self, forKey: .raHours)
        let decDeg = try c.decode(Double.self, forKey: .decDeg)
        let magnitude = try c.decode(Double.self, forKey: .magnitude)
        let colorTemp = try c.decode(StarColorTemp.self, forKey: .colorTemp)
        let isNamed = try c.decodeIfPresent(Bool.self, forKey: .isNamed) ?? true
        self.init(
            id: id,
            name: name,
            constellation: constellation,
            raHours: raHours,
            decDeg: decDeg,
            magnitude: magnitude,
            colorTemp: colorTemp,
            isNamed: isNamed
        )
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CompactKeys.self)
        try c.encode(id, forKey: .i)
        if isNamed { try c.encode(name, forKey: .n) }
        try c.encodeIfPresent(hip, forKey: .h)
        try c.encodeIfPresent(hr, forKey: .r)
        try c.encode(raHours, forKey: .a)
        try c.encode(decDeg, forKey: .d)
        try c.encode(magnitude, forKey: .m)
        try c.encodeIfPresent(colorIndexBV, forKey: .c)
        if !constellation.isEmpty { try c.encode(constellation, forKey: .k) }
    }

    var coordinate: EquatorialCoordinate {
        EquatorialCoordinate(rightAscensionHours: raHours, declinationDegrees: decDeg)
    }

    var catalogIdentifierText: String {
        if let hip, let hr { return "HIP \(hip) · HR \(hr)" }
        if let hip { return "HIP \(hip)" }
        if let hr { return "HR \(hr)" }
        return id.uppercased()
    }

    /// Quantized spectral bin (0...6) for zero-allocation cached radial halo / diffraction flare lookup:
    /// 0: O/B blue-white, 1: B/A cool white, 2: A pure white, 3: F pale cream,
    /// 4: G warm ivory, 5: K soft amber, 6: M warm orange-red.
    var spectralColorBin: Int {
        if let bv = colorIndexBV {
            if bv < -0.10 { return 0 }
            if bv < 0.05 { return 1 }
            if bv < 0.28 { return 2 }
            if bv < 0.58 { return 3 }
            if bv < 0.90 { return 4 }
            if bv < 1.38 { return 5 }
            return 6
        }
        switch colorTemp {
        case .blueWhite: return 0
        case .white: return 2
        case .yellowWhite: return 3
        case .orange: return 5
        }
    }

    /// Accurate astronomical blackbody sRGB tint mapped from Johnson B-V color index (`ci`):
    /// O/B blue-white -> A pure white -> F/G pale cream -> K soft amber -> M warm orange-red.
    static func rgbFromBV(_ bv: Double?, fallback: StarColorTemp) -> (r: Double, g: Double, b: Double) {
        guard let rawBV = bv else {
            switch fallback {
            case .blueWhite: return (0.72, 0.84, 1.00)
            case .white: return (0.97, 0.98, 1.00)
            case .yellowWhite: return (1.00, 0.94, 0.82)
            case .orange: return (1.00, 0.72, 0.44)
            }
        }

        // Piecewise astronomical blackbody anchors calibrated for natural dark-sky star color.
        let anchors: [(bv: Double, r: Double, g: Double, b: Double)] = [
            (-0.35, 0.64, 0.78, 1.00), // O5 deep blue-white
            (-0.16, 0.74, 0.85, 1.00), // B5 crisp blue-white
            (-0.02, 0.89, 0.94, 1.00), // B9/A0 ice-white
            ( 0.08, 0.97, 0.98, 1.00), // A2 pure white (Sirius / Vega)
            ( 0.30, 1.00, 0.98, 0.93), // F0 warm white
            ( 0.52, 1.00, 0.95, 0.84), // F8 pale cream (Procyon)
            ( 0.72, 1.00, 0.91, 0.75), // G5 warm ivory-cream (Polaris / Capella)
            ( 1.02, 1.00, 0.82, 0.56), // K1 soft amber (Pollux)
            ( 1.32, 1.00, 0.73, 0.43), // K4 golden amber (Arcturus)
            ( 1.60, 1.00, 0.63, 0.34), // M0 warm orange-red (Betelgeuse / Aldebaran)
            ( 2.00, 1.00, 0.52, 0.27)  // M4 deep ember orange-red (Antares)
        ]

        let clamped = max(anchors[0].bv, min(anchors[anchors.count - 1].bv, rawBV))
        for idx in 0..<(anchors.count - 1) {
            let a = anchors[idx]
            let b = anchors[idx + 1]
            if clamped <= b.bv {
                let t = (clamped - a.bv) / max(1e-6, b.bv - a.bv)
                return (
                    r: a.r + (b.r - a.r) * t,
                    g: a.g + (b.g - a.g) * t,
                    b: a.b + (b.b - a.b) * t
                )
            }
        }
        let last = anchors[anchors.count - 1]
        return (last.r, last.g, last.b)
    }

    static func == (lhs: BrightStar, rhs: BrightStar) -> Bool {
        lhs.id == rhs.id
    }
}

nonisolated struct ConstellationLine: Identifiable, Codable, Sendable {
    let id: String
    let starA: String
    let starB: String
}

nonisolated struct ConstellationLabel: Identifiable, Codable, Sendable {
    let id: String
    let name: String
    let raHours: Double
    let decDeg: Double
    let equatorialVector: SkyVector3

    enum CodingKeys: String, CodingKey {
        case id, name, raHours, decDeg
    }

    init(
        id: String,
        name: String,
        raHours: Double,
        decDeg: Double,
        precomputedEquatorialVector: SkyVector3? = nil
    ) {
        self.id = id
        self.name = name
        self.raHours = raHours
        self.decDeg = decDeg
        self.equatorialVector = precomputedEquatorialVector
            ?? SkyProjection.equatorialUnitVector(raHours: raHours, decDeg: decDeg)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id),
            name: try c.decode(String.self, forKey: .name),
            raHours: try c.decode(Double.self, forKey: .raHours),
            decDeg: try c.decode(Double.self, forKey: .decDeg)
        )
    }
}

nonisolated struct MilkyWayCloudPuff: Sendable {
    enum Layer: UInt8, Sendable {
        case outerHalo  // Broad cool indigo-silver galactic glow
        case starCloud  // Organic mid-scale silver-ivory star cloud puffs
        case coreKnot   // Warm ivory bright pockets (Sagittarius, Scutum, Cygnus, Carina)
        case darkRift   // Soft dark dust absorption lanes (Great Rift, Coalsack)
    }

    let equatorialVector: SkyVector3
    /// Unit vector tangent to the galactic equator (+l direction) for elongating puffs along the band.
    let tangentEquatorial: SkyVector3
    let angularRadiusDeg: Double
    let intensity: Double
    let layer: Layer
    let elongation: Double
    let tiltOffsetRad: Double
    let spriteVariant: Int
}

/// Pure atmospheric & celestial rendering helpers for realistic Stellarium-inspired night skies.
nonisolated enum SkyAtmosphere {
    /// Normalized light-pollution scalar (0.0 = Bortle 1 pristine dark sky, 1.0 = Bortle 9 urban core).
    @inline(__always)
    static func bortleFactor(for bortleClass: Int) -> Double {
        Double(max(1, min(9, bortleClass)) - 1) / 8.0
    }

    /// Smooth atmospheric extinction transmittance (0.32...1.0) dimming stars and Milky Way
    /// near the horizon (0°–12° altitude). Accepts `sinAltitude` (`nwu.z`) directly for zero trig per star.
    @inline(__always)
    static func extinctionFactor(sinAltitude z: Double, bortleClass: Int) -> Double {
        if z >= 0.21 { return 1.0 } // Above ~12° altitude
        if z <= 0.0 { return 0.34 }
        let t = z / 0.21
        let smooth = t * t * (3.0 - 2.0 * t)
        let horizonFloor = 0.46 - bortleFactor(for: bortleClass) * 0.14
        return horizonFloor + (1.0 - horizonFloor) * smooth
    }

    /// Screen-space angle (radians; 0 = +X right, +π/2 = +Y down) from the Moon toward the Sun.
    /// Accurately orients the illuminated lunar crescent/gibbous limb for any latitude, date, and phone tilt.
    static func lunarSunDirectionAngle(
        moonWorld: SkyVector3,
        sunWorld: SkyVector3,
        camera: SkyCameraBasis
    ) -> Double {
        let dotMS = SkyVector3.dot(sunWorld, moonWorld)
        let tangent = SkyVector3(
            x: sunWorld.x - dotMS * moonWorld.x,
            y: sunWorld.y - dotMS * moonWorld.y,
            z: sunWorld.z - dotMS * moonWorld.z
        ).normalized()
        let sx = SkyVector3.dot(tangent, camera.right)
        let sy = -SkyVector3.dot(tangent, camera.up)
        if hypot(sx, sy) < 1e-6 { return 0.0 }
        return atan2(sy, sx)
    }
}

nonisolated struct SolarSystemBody: Identifiable, Sendable {
    let id: String
    let name: String
    let planetKey: String
    let approximateMagnitude: Double
    let hasRings: Bool
}

enum SkyObjectSelection: Identifiable, Equatable, Sendable {
    case target(TargetNightReport)
    case planet(name: String, planetKey: String, magnitude: Double, coordinate: EquatorialCoordinate, diameterArcmin: Double, report: TargetNightReport?)
    case star(BrightStar)
    case moon(MoonInfo)

    var id: String {
        switch self {
        case .target(let report): "target-\(report.id)"
        case .planet(_, let key, _, _, _, _): "planet-\(key)"
        case .star(let star): "star-\(star.id)"
        case .moon: "moon"
        }
    }

    var displayName: String {
        switch self {
        case .target(let report): report.target.name
        case .planet(let name, _, _, _, _, _): name
        case .star(let star): star.name
        case .moon: "The Moon"
        }
    }

    var catalogBadge: String {
        switch self {
        case .target(let report):
            return report.target.catalogID
        case .planet:
            return "PLANET"
        case .star(let star):
            if let hr = star.hr { return "HR \(hr)" }
            if let hip = star.hip { return "HIP \(hip)" }
            return star.isNamed ? "STAR" : star.id.uppercased()
        case .moon:
            return "LUNAR"
        }
    }

    var subtitle: String {
        switch self {
        case .target(let report):
            let altPart = report.target.alternateIDs.map { " (\($0))" } ?? ""
            return "\(report.target.catalogID)\(altPart) · \(report.target.category.rawValue) · \(report.target.constellation)"
        case .planet:
            return "Solar System Planet"
        case .star(let star):
            let bvText = star.colorIndexBV.map { String(format: " · B−V %+.2f", $0) } ?? ""
            let con = star.constellation.isEmpty ? "" : " · \(star.constellation)"
            return "\(star.spectralDescription)\(bvText)\(con)"
        case .moon(let info):
            return "\(info.phaseName) · \(info.illuminationPercent)% illuminated"
        }
    }

    var magnitudeText: String {
        switch self {
        case .target(let report): String(format: "mag %.1f", report.target.magnitude)
        case .planet(_, _, let mag, _, _, _): String(format: "mag %.1f", mag)
        case .star(let star): String(format: "mag %.2f", star.magnitude)
        case .moon(let info): "\(info.illuminationPercent)% lit"
        }
    }

    var equatorialCoordinate: EquatorialCoordinate {
        switch self {
        case .target(let report): report.resolvedCoordinate
        case .planet(_, _, _, let coord, _, _): coord
        case .star(let star): star.coordinate
        case .moon(let info): info.coordinate
        }
    }

    var angularSizeArcmin: (width: Double, height: Double) {
        switch self {
        case .target(let report):
            (report.resolvedWidthArcmin, report.resolvedHeightArcmin)
        case .planet(_, _, _, _, let diameter, let report):
            if let report {
                (report.resolvedWidthArcmin, report.resolvedHeightArcmin)
            } else {
                (max(0.15, diameter), max(0.15, diameter))
            }
        case .star:
            (1.5, 1.5)
        case .moon:
            (31.1, 31.1)
        }
    }

    var positionAngleDeg: Double? {
        switch self {
        case .target(let report): report.target.positionAngleDeg
        default: nil
        }
    }

    var sizeLabel: String {
        switch self {
        case .target(let report): report.formattedSize
        case .planet(_, _, _, _, let diameter, let report):
            report?.formattedSize ?? String(format: "%.0f″", diameter * 60.0)
        case .star: "Point source"
        case .moon: "31′ disc"
        }
    }

    var framingReport: TargetNightReport? {
        switch self {
        case .target(let report): report
        case .planet(_, _, _, _, _, let report): report
        case .star, .moon: nil
        }
    }

    var notes: String? {
        switch self {
        case .target(let report):
            return report.target.notes
        case .planet(_, _, _, _, _, let report):
            return report?.target.notes
        case .star(let star):
            let idInfo = star.catalogIdentifierText
            return star.magnitude <= 1.8
                ? "\(idInfo) · Prime navigation & GoTo alignment star. Ideal for Bahtinov mask focusing."
                : "\(idInfo) · HYG v4.4 catalog star (mag \(String(format: "%.2f", star.magnitude)))."
        case .moon(let info):
            return "Lunar age \(String(format: "%.1f", info.ageDays)) days (\(info.phaseName))."
        }
    }
}

private extension BrightStar {
    var spectralDescription: String {
        switch colorTemp {
        case .blueWhite: "Blue-White Star (O/B/A)"
        case .white: "White Star (A/F)"
        case .yellowWhite: "Yellow-White Star (F/G)"
        case .orange: "Warm Gold / Orange Star (K/M)"
        }
    }
}

// MARK: - 3D Sky Projection Math (60fps Matrix Accelerated)

nonisolated struct SkyVector3: Equatable, Sendable {
    let x: Double
    let y: Double
    let z: Double

    static func dot(_ a: SkyVector3, _ b: SkyVector3) -> Double {
        a.x * b.x + a.y * b.y + a.z * b.z
    }

    static func cross(_ a: SkyVector3, _ b: SkyVector3) -> SkyVector3 {
        SkyVector3(
            x: a.y * b.z - a.z * b.y,
            y: a.z * b.x - a.x * b.z,
            z: a.x * b.y - a.y * b.x
        )
    }

    func normalized() -> SkyVector3 {
        let len = sqrt(x * x + y * y + z * z)
        guard len > 1e-9 else { return SkyVector3(x: 1, y: 0, z: 0) }
        return SkyVector3(x: x / len, y: y / len, z: z / len)
    }
}

/// Fast 3×3 orthonormal matrix mapping J2000 equatorial unit vectors into World NWU
/// (X = North, Y = West, Z = Up). Built once per frame to render 15,000+ stars at 60fps
/// with zero per-object trigonometric calls.
nonisolated struct SkyEquatorialTransform: Sendable {
    let rowX: SkyVector3 // North
    let rowY: SkyVector3 // West
    let rowZ: SkyVector3 // Up (sin altitude)

    init(date: Date, latitudeDegrees: Double, longitudeDegrees: Double) {
        let lstRad = AstronomyEngine.localSiderealTimeDegrees(for: date, longitudeDegrees: longitudeDegrees) * .pi / 180.0
        let latRad = latitudeDegrees * .pi / 180.0

        let sinLat = sin(latRad)
        let cosLat = cos(latRad)
        let sinLST = sin(lstRad)
        let cosLST = cos(lstRad)

        self.rowX = SkyVector3(x: -sinLat * cosLST, y: -sinLat * sinLST, z: cosLat)
        self.rowY = SkyVector3(x: sinLST, y: -cosLST, z: 0.0)
        self.rowZ = SkyVector3(x: cosLat * cosLST, y: cosLat * sinLST, z: sinLat)
    }

    @inline(__always)
    func toWorldNWU(_ eq: SkyVector3) -> SkyVector3 {
        SkyVector3(
            x: rowX.x * eq.x + rowX.y * eq.y + rowX.z * eq.z,
            y: rowY.x * eq.x + rowY.y * eq.y,
            z: rowZ.x * eq.x + rowZ.y * eq.y + rowZ.z * eq.z
        )
    }

    /// Maps a world NWU unit vector back to J2000 equatorial unit vector (transpose of orthonormal matrix).
    @inline(__always)
    func toEquatorial(_ nwu: SkyVector3) -> SkyVector3 {
        SkyVector3(
            x: rowX.x * nwu.x + rowY.x * nwu.y + rowZ.x * nwu.z,
            y: rowX.y * nwu.x + rowY.y * nwu.y + rowZ.y * nwu.z,
            z: rowX.z * nwu.x + rowZ.z * nwu.z
        )
    }
}

/// Orthonormal camera basis in world NWU coordinates (X = North, Y = West, Z = Up).
nonisolated struct SkyCameraBasis: Equatable, Sendable {
    let forward: SkyVector3
    let right: SkyVector3
    let up: SkyVector3

    /// Builds a roll-free camera basis from azimuth (N=0, E=90, S=180, W=270) and altitude (-90...+90).
    static func from(azimuthDeg: Double, altitudeDeg: Double) -> SkyCameraBasis {
        let clampedAlt = max(-88.0, min(88.0, altitudeDeg))
        let fwd = SkyProjection.worldVector(altitudeDeg: clampedAlt, azimuthDeg: azimuthDeg)
        let worldUp = SkyVector3(x: 0, y: 0, z: 1)
        let right = SkyVector3.cross(fwd, worldUp).normalized()
        let up = SkyVector3.cross(right, fwd).normalized()
        return SkyCameraBasis(forward: fwd, right: right, up: up)
    }
}

nonisolated enum SkyProjection {
    /// Precomputes a J2000 equatorial unit vector from RA (hours) and Dec (degrees).
    static func equatorialUnitVector(raHours: Double, decDeg: Double) -> SkyVector3 {
        let ra = raHours * 15.0 * .pi / 180.0
        let dec = decDeg * .pi / 180.0
        let cosDec = cos(dec)
        return SkyVector3(
            x: cosDec * cos(ra),
            y: cosDec * sin(ra),
            z: sin(dec)
        )
    }

    /// Converts IAU J2000 Galactic coordinates (`lDeg`, `bDeg`) into a J2000 Equatorial unit vector
    /// using the exact Hipparcos/ESA orthonormal Galactic-to-Equatorial matrix.
    static func galacticToEquatorialVector(lDeg: Double, bDeg: Double) -> SkyVector3 {
        let l = lDeg * .pi / 180.0
        let b = bDeg * .pi / 180.0
        let cosB = cos(b)
        let gx = cosB * cos(l)
        let gy = cosB * sin(l)
        let gz = sin(b)
        return SkyVector3(
            x: -0.0548755604 * gx + 0.4941094279 * gy - 0.8676661490 * gz,
            y: -0.8734370902 * gx - 0.4448296300 * gy - 0.1980763734 * gz,
            z: -0.4838350155 * gx + 0.7469822445 * gy + 0.4559837762 * gz
        ).normalized()
    }

    /// Converts a J2000 equatorial unit vector to RA (hours, 0..<24) and Dec (degrees, -90...+90).
    static func equatorialCoordinate(from unitVector: SkyVector3) -> EquatorialCoordinate {
        let decDeg = asin(max(-1.0, min(1.0, unitVector.z))) * 180.0 / .pi
        var raDeg = atan2(unitVector.y, unitVector.x) * 180.0 / .pi
        if raDeg < 0 { raDeg += 360.0 }
        return EquatorialCoordinate(rightAscensionHours: raDeg / 15.0, declinationDegrees: decDeg)
    }

    /// Converts horizontal (altitude, azimuth) in degrees into a unit vector in world NWU frame.
    static func worldVector(altitudeDeg: Double, azimuthDeg: Double) -> SkyVector3 {
        let alt = altitudeDeg * .pi / 180.0
        let az = azimuthDeg * .pi / 180.0
        let cosAlt = cos(alt)
        return SkyVector3(
            x: cosAlt * cos(az),
            y: -cosAlt * sin(az),
            z: sin(alt)
        )
    }

    /// Cosine of half the diagonal FOV cone (with margin) for fast frustum rejection before projection.
    @inline(__always)
    static func frustumMinDot(viewportSize: CGSize, focalLength: CGFloat) -> Double {
        let halfDiag = hypot(Double(viewportSize.width) * 0.55, Double(viewportSize.height) * 0.55)
        let f = max(1.0, Double(focalLength))
        return max(0.08, f / hypot(f, halfDiag) - 0.04)
    }

    /// Gnomonic (tangent-plane) perspective projection onto screen coordinates.
    @inline(__always)
    static func project(
        worldVector v: SkyVector3,
        camera: SkyCameraBasis,
        viewportSize: CGSize,
        focalLength: CGFloat,
        margin: CGFloat = 260
    ) -> CGPoint? {
        let zCam = v.x * camera.forward.x + v.y * camera.forward.y + v.z * camera.forward.z
        guard zCam > 0.08 else { return nil }

        let xCam = v.x * camera.right.x + v.y * camera.right.y + v.z * camera.right.z
        let yCam = v.x * camera.up.x + v.y * camera.up.y + v.z * camera.up.z

        let invZ = focalLength / CGFloat(zCam)
        let sx = viewportSize.width * 0.5 + CGFloat(xCam) * invZ
        let sy = viewportSize.height * 0.5 - CGFloat(yCam) * invZ

        guard sx >= -margin && sx <= viewportSize.width + margin &&
              sy >= -margin && sy <= viewportSize.height + margin else {
            return nil
        }
        return CGPoint(x: sx, y: sy)
    }

    static func focalLength(viewportHeight: CGFloat, verticalFovDeg: Double) -> CGFloat {
        let halfFovRad = (verticalFovDeg * 0.5) * .pi / 180.0
        return (viewportHeight * 0.5) / max(0.05, tan(halfFovRad))
    }

    static func project(
        worldVector v: SkyVector3,
        camera: SkyCameraBasis,
        viewportSize: CGSize,
        verticalFovDeg: Double
    ) -> CGPoint? {
        project(
            worldVector: v,
            camera: camera,
            viewportSize: viewportSize,
            focalLength: focalLength(viewportHeight: viewportSize.height, verticalFovDeg: verticalFovDeg)
        )
    }

    static func project(
        horizontal: HorizontalCoordinate,
        camera: SkyCameraBasis,
        viewportSize: CGSize,
        verticalFovDeg: Double
    ) -> CGPoint? {
        project(
            worldVector: worldVector(altitudeDeg: horizontal.altitude, azimuthDeg: horizontal.azimuth),
            camera: camera,
            viewportSize: viewportSize,
            verticalFovDeg: verticalFovDeg
        )
    }
}

// MARK: - Bundled HYG v4.4 Offline Star & Constellation Catalog (mag <= 7.0)

private nonisolated struct BundledSkyStarCatalog: Codable {
    let source: String?
    let stars: [BrightStar]
    let constellationLines: [ConstellationLine]
    let constellationLabels: [ConstellationLabel]
}

nonisolated struct SkyConstellationSegment: Sendable {
    let a: SkyVector3
    let b: SkyVector3
}

nonisolated struct SkyCatalogPayload: Sendable {
    let stars: [BrightStar]
    let brightStarCount: Int
    let namedStars: [BrightStar]
    let constellationLines: [ConstellationLine]
    let constellationLabels: [ConstellationLabel]
    let constellationSegments: [SkyConstellationSegment]
    let loadedFromBinaryCache: Bool

    var brightStars: [BrightStar] {
        Array(stars.prefix(brightStarCount))
    }
}

/// Background actor loading HYG v4.4 star catalog off `@MainActor` with compact binary caching
/// in `Caches/AstroPlannerCatalogCache/BrightStarsCatalog.v1.bin`.
actor SkyCatalogLoader {
    static let shared = SkyCatalogLoader()

    private var cachedPayload: SkyCatalogPayload?
    private var inFlightTask: Task<SkyCatalogPayload, Never>?

    func loadPayload() async -> SkyCatalogPayload {
        if let cachedPayload {
            return cachedPayload
        }
        if let existing = inFlightTask {
            return await existing.value
        }

        let task = Task.detached(priority: .userInitiated) {
            SkyCatalog.loadPayloadOffMain()
        }
        inFlightTask = task
        let payload = await task.value
        cachedPayload = payload
        inFlightTask = nil
        return payload
    }

    func searchStars(_ query: String, limit: Int = 6) async -> [BrightStar] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let lowered = trimmed.lowercased()
        let compact = lowered.replacingOccurrences(of: " ", with: "")
        let payload = await loadPayload()

        var results: [BrightStar] = []
        results.reserveCapacity(limit)
        for star in payload.stars {
            let nameLower = star.name.lowercased()
            let idCompact = star.catalogIdentifierText.lowercased().replacingOccurrences(of: " ", with: "")
            if (star.isNamed && nameLower.contains(lowered))
                || idCompact.contains(compact)
                || nameLower.replacingOccurrences(of: " ", with: "").contains(compact) {
                results.append(star)
                if results.count >= limit { break }
            }
        }
        return results
    }
}

/// Main-actor observable store for progressive two-stage star loading:
/// Stage 1 publishes bright stars (mag <= 5.5) + constellations immediately so Sky mode becomes
/// interactive right away; Stage 2 streams in remaining faint stars (5.5 < mag <= 7.0) afterward.
@MainActor
@Observable
final class SkyCatalogStore {
    static let shared = SkyCatalogStore()

    private(set) var stars: [BrightStar] = []
    private(set) var namedStars: [BrightStar] = []
    private(set) var constellationSegments: [SkyConstellationSegment] = []
    private(set) var constellationLabels: [ConstellationLabel] = []
    private(set) var isBrightStageLoaded = false
    private(set) var isFullyLoaded = false

    private var loadTask: Task<Void, Never>?

    private init() {}

    func ensureLoaded() {
        guard !isFullyLoaded, loadTask == nil else { return }
        loadTask = Task { [weak self] in
            let payload = await SkyCatalogLoader.shared.loadPayload()
            guard let self else { return }

            // Stage 1: publish bright stars (mag <= 5.5) + constellations immediately for instant interaction
            self.stars = payload.brightStars
            self.namedStars = payload.namedStars
            self.constellationSegments = payload.constellationSegments
            self.constellationLabels = payload.constellationLabels
            self.isBrightStageLoaded = true

            // Yield so SwiftUI can commit and paint the interactive bright-star frame immediately
            await Task.yield()
            guard !Task.isCancelled else { return }

            // Stage 2: stream full catalog (mag <= 7.0)
            self.stars = payload.stars
            self.isFullyLoaded = true
            self.loadTask = nil
        }
    }

    func starCount(brighterThan magLimit: Double) -> Int {
        SkyCatalog.starCount(in: stars, brighterThan: magLimit)
    }
}

/// Loaded once offline from bundled `BrightStarsCatalog.json` (HYG Database v4.4, Astronexus, CC BY-SA-4.0):
/// ~15,597 stars down to mag 7.0 (sorted brightest-first for zoom-based magnitude slicing at 60fps),
/// 320 constellation stick-figure segments, 47 constellation labels, Solar System planets, and Milky Way nodes.
nonisolated enum SkyCatalog {
    private static let binaryMagic: UInt32 = 0x4150_5343 // "APSC"
    private static let binaryVersion: UInt32 = 2
    private static let cacheFileName = "BrightStarsCatalog.v2.bin"
    static let brightStageMagnitudeCutoff: Double = 5.5

    static let planets: [SolarSystemBody] = [
        .init(id: "planet-mercury", name: "Mercury", planetKey: "mercury", approximateMagnitude: -0.2, hasRings: false),
        .init(id: "planet-venus", name: "Venus", planetKey: "venus", approximateMagnitude: -4.1, hasRings: false),
        .init(id: "planet-mars", name: "Mars", planetKey: "mars", approximateMagnitude: 0.4, hasRings: false),
        .init(id: "planet-jupiter", name: "Jupiter", planetKey: "jupiter", approximateMagnitude: -2.4, hasRings: false),
        .init(id: "planet-saturn", name: "Saturn", planetKey: "saturn", approximateMagnitude: 0.7, hasRings: true)
    ]

    /// Synchronous payload backing legacy/unit-test static properties.
    /// App UI uses `SkyCatalogStore.shared` / `SkyCatalogLoader.shared` so `@MainActor` never blocks.
    private static let syncPayload: SkyCatalogPayload = loadPayloadOffMain()

    /// All ~15,597 HYG v4.4 stars down to mag 7.0, sorted ascending by visual magnitude.
    static var stars: [BrightStar] { syncPayload.stars }
    static var constellationLabels: [ConstellationLabel] { syncPayload.constellationLabels }

    /// Fast binary search prefix count for rendering stars brighter than a dynamic zoom magnitude limit.
    static func starCount(in starList: [BrightStar], brighterThan magLimit: Double) -> Int {
        var lo = 0
        var hi = starList.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if starList[mid].magnitude <= magLimit {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo
    }

    /// Pre-resolved pairs of equatorial unit vectors for constellation stick-figures (zero dictionary lookups per frame).
    static var constellationSegments: [(a: SkyVector3, b: SkyVector3)] {
        syncPayload.constellationSegments.map { ($0.a, $0.b) }
    }

    static func loadPayloadOffMain() -> SkyCatalogPayload {
        let bundleInfo = CatalogBinaryCacheSupport.BundleFingerprint.forResource(
            named: "BrightStarsCatalog",
            extension: "json"
        )

        if let info = bundleInfo,
           let cacheURL = CatalogBinaryCacheSupport.cacheFileURL(named: cacheFileName),
           let cachedData = try? Data(contentsOf: cacheURL),
           let payload = decodeBinary(cachedData, expectedFingerprint: info.fingerprint) {
            return payload
        }

        let bundle: BundledSkyStarCatalog
        if let info = bundleInfo,
           let data = try? Data(contentsOf: info.url),
           let decoded = try? JSONDecoder().decode(BundledSkyStarCatalog.self, from: data),
           !decoded.stars.isEmpty {
            bundle = decoded
        } else {
            bundle = BundledSkyStarCatalog(
                source: "Fallback",
                stars: fallbackStars,
                constellationLines: fallbackLines,
                constellationLabels: fallbackLabels
            )
        }

        let sortedStars = bundle.stars.sorted { $0.magnitude < $1.magnitude }
        let byID = Dictionary(sortedStars.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let segments: [SkyConstellationSegment] = bundle.constellationLines.compactMap { line in
            guard let starA = byID[line.starA], let starB = byID[line.starB] else { return nil }
            return SkyConstellationSegment(a: starA.equatorialVector, b: starB.equatorialVector)
        }
        let brightCount = starCount(in: sortedStars, brighterThan: brightStageMagnitudeCutoff)
        let named = sortedStars.filter(\.isNamed)

        let payload = SkyCatalogPayload(
            stars: sortedStars,
            brightStarCount: brightCount,
            namedStars: named,
            constellationLines: bundle.constellationLines,
            constellationLabels: bundle.constellationLabels,
            constellationSegments: segments,
            loadedFromBinaryCache: false
        )

        if let info = bundleInfo,
           let cacheURL = CatalogBinaryCacheSupport.cacheFileURL(named: cacheFileName),
           bundle.source != "Fallback" {
            let binary = encodeBinary(payload, fingerprint: info.fingerprint)
            try? binary.write(to: cacheURL, options: .atomic)
        }

        return payload
    }

    // MARK: - Binary Cache Serialization

    static func encodeBinary(
        _ payload: SkyCatalogPayload,
        fingerprint: CatalogBinaryCacheSupport.BundleFingerprint
    ) -> Data {
        var writer = CatalogBinaryCacheSupport.Writer(capacity: payload.stars.count * 128 + 32_768)
        writer.writeUInt32(binaryMagic)
        writer.writeUInt32(binaryVersion)
        writer.writeUInt64(fingerprint.fileSize)
        writer.writeInt64(fingerprint.modificationSeconds)

        writer.writeUInt32(UInt32(payload.stars.count))
        writer.writeUInt32(UInt32(payload.brightStarCount))
        for s in payload.stars {
            writer.writeString(s.id)
            writer.writeString(s.name)
            writer.writeString(s.constellation)
            writer.writeDouble(s.raHours)
            writer.writeDouble(s.decDeg)
            writer.writeDouble(s.magnitude)
            writer.writeOptionalInt(s.hip)
            writer.writeOptionalInt(s.hr)
            writer.writeOptionalDouble(s.colorIndexBV)
            writer.writeUInt8(colorTempByte(s.colorTemp))
            writer.writeBool(s.isNamed)
            writer.writeDouble(s.equatorialVector.x)
            writer.writeDouble(s.equatorialVector.y)
            writer.writeDouble(s.equatorialVector.z)
            writer.writeDouble(s.tintRed)
            writer.writeDouble(s.tintGreen)
            writer.writeDouble(s.tintBlue)
        }

        writer.writeUInt32(UInt32(payload.constellationLines.count))
        for l in payload.constellationLines {
            writer.writeString(l.id)
            writer.writeString(l.starA)
            writer.writeString(l.starB)
        }

        writer.writeUInt32(UInt32(payload.constellationLabels.count))
        for lbl in payload.constellationLabels {
            writer.writeString(lbl.id)
            writer.writeString(lbl.name)
            writer.writeDouble(lbl.raHours)
            writer.writeDouble(lbl.decDeg)
            writer.writeDouble(lbl.equatorialVector.x)
            writer.writeDouble(lbl.equatorialVector.y)
            writer.writeDouble(lbl.equatorialVector.z)
        }

        writer.writeUInt32(UInt32(payload.constellationSegments.count))
        for seg in payload.constellationSegments {
            writer.writeDouble(seg.a.x)
            writer.writeDouble(seg.a.y)
            writer.writeDouble(seg.a.z)
            writer.writeDouble(seg.b.x)
            writer.writeDouble(seg.b.y)
            writer.writeDouble(seg.b.z)
        }

        return writer.data
    }

    static func decodeBinary(
        _ data: Data,
        expectedFingerprint: CatalogBinaryCacheSupport.BundleFingerprint
    ) -> SkyCatalogPayload? {
        var reader = CatalogBinaryCacheSupport.Reader(data: data)
        guard reader.readUInt32() == binaryMagic,
              reader.readUInt32() == binaryVersion,
              reader.readUInt64() == expectedFingerprint.fileSize,
              reader.readInt64() == expectedFingerprint.modificationSeconds,
              let starCountU32 = reader.readUInt32(),
              let brightCountU32 = reader.readUInt32() else {
            return nil
        }

        let starCount = Int(starCountU32)
        let brightCount = min(starCount, Int(brightCountU32))
        guard starCount > 0, starCount <= 200_000 else { return nil }

        var stars: [BrightStar] = []
        stars.reserveCapacity(starCount)
        var namedStars: [BrightStar] = []
        namedStars.reserveCapacity(512)

        for _ in 0..<starCount {
            guard let id = reader.readString(),
                  let name = reader.readString(),
                  let con = reader.readString(),
                  let ra = reader.readDouble(),
                  let dec = reader.readDouble(),
                  let mag = reader.readDouble(),
                  let hip = reader.readOptionalInt(),
                  let hr = reader.readOptionalInt(),
                  let bv = reader.readOptionalDouble(),
                  let ctByte = reader.readUInt8(),
                  let ct = colorTempFromByte(ctByte),
                  let isNamed = reader.readBool(),
                  let vx = reader.readDouble(),
                  let vy = reader.readDouble(),
                  let vz = reader.readDouble(),
                  let r = reader.readDouble(),
                  let g = reader.readDouble(),
                  let b = reader.readDouble() else {
                return nil
            }
            let star = BrightStar(
                id: id,
                name: name,
                constellation: con,
                raHours: ra,
                decDeg: dec,
                magnitude: mag,
                colorTemp: ct,
                isNamed: isNamed,
                hip: hip,
                hr: hr,
                colorIndexBV: bv,
                precomputedEquatorialVector: SkyVector3(x: vx, y: vy, z: vz),
                precomputedRGB: (r: r, g: g, b: b)
            )
            stars.append(star)
            if isNamed { namedStars.append(star) }
        }

        guard let lineCountU32 = reader.readUInt32(), lineCountU32 <= 50_000 else { return nil }
        var lines: [ConstellationLine] = []
        lines.reserveCapacity(Int(lineCountU32))
        for _ in 0..<Int(lineCountU32) {
            guard let id = reader.readString(),
                  let starA = reader.readString(),
                  let starB = reader.readString() else {
                return nil
            }
            lines.append(ConstellationLine(id: id, starA: starA, starB: starB))
        }

        guard let labelCountU32 = reader.readUInt32(), labelCountU32 <= 5_000 else { return nil }
        var labels: [ConstellationLabel] = []
        labels.reserveCapacity(Int(labelCountU32))
        for _ in 0..<Int(labelCountU32) {
            guard let id = reader.readString(),
                  let name = reader.readString(),
                  let ra = reader.readDouble(),
                  let dec = reader.readDouble(),
                  let vx = reader.readDouble(),
                  let vy = reader.readDouble(),
                  let vz = reader.readDouble() else {
                return nil
            }
            labels.append(
                ConstellationLabel(
                    id: id,
                    name: name,
                    raHours: ra,
                    decDeg: dec,
                    precomputedEquatorialVector: SkyVector3(x: vx, y: vy, z: vz)
                )
            )
        }

        guard let segCountU32 = reader.readUInt32(), segCountU32 <= 50_000 else { return nil }
        var segments: [SkyConstellationSegment] = []
        segments.reserveCapacity(Int(segCountU32))
        for _ in 0..<Int(segCountU32) {
            guard let ax = reader.readDouble(),
                  let ay = reader.readDouble(),
                  let az = reader.readDouble(),
                  let bx = reader.readDouble(),
                  let by = reader.readDouble(),
                  let bz = reader.readDouble() else {
                return nil
            }
            segments.append(
                SkyConstellationSegment(
                    a: SkyVector3(x: ax, y: ay, z: az),
                    b: SkyVector3(x: bx, y: by, z: bz)
                )
            )
        }

        return SkyCatalogPayload(
            stars: stars,
            brightStarCount: brightCount,
            namedStars: namedStars,
            constellationLines: lines,
            constellationLabels: labels,
            constellationSegments: segments,
            loadedFromBinaryCache: true
        )
    }

    private static func colorTempByte(_ ct: BrightStar.StarColorTemp) -> UInt8 {
        switch ct {
        case .blueWhite: 0
        case .white: 1
        case .yellowWhite: 2
        case .orange: 3
        }
    }

    private static func colorTempFromByte(_ b: UInt8) -> BrightStar.StarColorTemp? {
        switch b {
        case 0: .blueWhite
        case 1: .white
        case 2: .yellowWhite
        case 3: .orange
        default: nil
        }
    }

    /// Multi-layered procedural Milky Way cloud puffs + Great Rift / Coalsack dark dust lanes
    /// precomputed once in J2000 equatorial unit vectors so the galactic band rotates smoothly at 60fps.
    static let milkyWayCloudPuffs: [MilkyWayCloudPuff] = {
        var puffs: [MilkyWayCloudPuff] = []
        puffs.reserveCapacity(210)

        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        func nextUnit() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double((seed >> 11) & 0x1F_FFFF_FFFF) / Double(0x20_0000_0000)
        }
        func nextSigned() -> Double { nextUnit() * 2.0 - 1.0 }

        func makePuff(
            lDeg: Double,
            bDeg: Double,
            angularRadiusDeg: Double,
            intensity: Double,
            layer: MilkyWayCloudPuff.Layer,
            elongation: Double,
            tiltOffsetRad: Double,
            variant: Int
        ) -> MilkyWayCloudPuff {
            let v = SkyProjection.galacticToEquatorialVector(lDeg: lDeg, bDeg: bDeg)
            let vNext = SkyProjection.galacticToEquatorialVector(lDeg: lDeg + 1.5, bDeg: bDeg)
            let tangent = SkyVector3(
                x: vNext.x - v.x,
                y: vNext.y - v.y,
                z: vNext.z - v.z
            ).normalized()
            return MilkyWayCloudPuff(
                equatorialVector: v,
                tangentEquatorial: tangent,
                angularRadiusDeg: angularRadiusDeg,
                intensity: intensity,
                layer: layer,
                elongation: elongation,
                tiltOffsetRad: tiltOffsetRad,
                spriteVariant: variant
            )
        }

        // 1. Broad Outer Galactic Halo (soft cool indigo-silver envelope along the tilted galactic plane)
        for i in 0..<44 {
            let lDeg = (Double(i) * (360.0 / 44.0) + nextSigned() * 2.2).truncatingRemainder(dividingBy: 360.0)
            let brightness = galacticSurfaceBrightness(lDeg: lDeg)
            let bulgeWidth = 1.0 + 0.65 * exp(-pow(wrappedAngleDiffDeg(lDeg, 2.0) / 26.0, 2))
            let bDeg = nextSigned() * 4.5 * bulgeWidth
            let radius = (11.5 + nextUnit() * 5.0) * (0.85 + 0.30 * bulgeWidth)
            puffs.append(makePuff(
                lDeg: lDeg,
                bDeg: bDeg,
                angularRadiusDeg: radius,
                intensity: brightness * (0.55 + nextUnit() * 0.30),
                layer: .outerHalo,
                elongation: 1.45 + nextUnit() * 0.35,
                tiltOffsetRad: nextSigned() * 0.22,
                variant: i % 3
            ))
        }

        // 2. Main Layered Star-Cloud Puffs (organic overlapping galactic dust clouds)
        for i in 0..<92 {
            let baseL = Double(i) * (360.0 / 92.0)
            let lDeg = (baseL + nextSigned() * 2.0 + 360.0).truncatingRemainder(dividingBy: 360.0)
            let brightness = galacticSurfaceBrightness(lDeg: lDeg)
            let isBulge = abs(wrappedAngleDiffDeg(lDeg, 1.0)) < 26.0
            let bSpread = isBulge ? 7.8 : 4.8
            let bDeg = nextSigned() * bSpread
            let latFalloff = exp(-pow(bDeg / (isBulge ? 9.0 : 6.2), 2))
            let radius = 5.4 + nextUnit() * 4.6
            puffs.append(makePuff(
                lDeg: lDeg,
                bDeg: bDeg,
                angularRadiusDeg: radius,
                intensity: brightness * latFalloff * (0.62 + nextUnit() * 0.38),
                layer: .starCloud,
                elongation: 1.25 + nextUnit() * 0.55,
                tiltOffsetRad: nextSigned() * 0.35,
                variant: i % 3
            ))
        }

        // 3. Bright Galactic Star-Cloud Knots (Sagittarius, Scutum, Cygnus, Carina, Norma, Vela)
        let brightRegions: [(l: Double, b: Double, r: Double, w: Double)] = [
            (359.5, -2.5, 6.2, 1.00), (2.0, 2.2, 5.8, 0.94), (6.5, -3.2, 5.2, 0.90),
            (13.0, -1.8, 4.8, 0.84), (25.5, -2.2, 5.0, 0.92), // Scutum Star Cloud
            (348.0, -2.0, 5.4, 0.88), (354.5, 3.0, 5.6, 0.86),
            (69.5, 1.8, 5.2, 0.86), (76.0, 1.2, 5.6, 0.92), (82.5, 2.5, 5.0, 0.82), // Cygnus Star Cloud
            (98.0, -1.5, 4.4, 0.62), (122.0, -1.0, 4.6, 0.64), (135.0, 0.5, 4.4, 0.58), // Cas / Per
            (285.0, -1.2, 5.6, 0.88), (294.0, -0.5, 5.0, 0.82), (312.0, 0.4, 4.8, 0.78), // Carina / Crux
            (328.0, -1.4, 5.4, 0.86), (338.0, -0.8, 5.2, 0.84), // Norma / Ara
            (265.0, -1.8, 4.6, 0.68), (242.0, 0.5, 4.4, 0.52)   // Vela / Puppis
        ]
        for (idx, reg) in brightRegions.enumerated() {
            puffs.append(makePuff(
                lDeg: reg.l,
                bDeg: reg.b,
                angularRadiusDeg: reg.r,
                intensity: reg.w,
                layer: .coreKnot,
                elongation: 1.2 + nextUnit() * 0.4,
                tiltOffsetRad: nextSigned() * 0.3,
                variant: idx % 3
            ))
        }

        // 4. Great Rift & Southern Dark Dust Absorption Lanes (splits Milky Way into realistic twin branches)
        // Great Rift runs from ~l=346° through Sagittarius/Aquila/Serpens to Cygnus (~l=88°)
        for i in 0..<32 {
            let frac = Double(i) / 31.0
            let lRaw = 346.0 + frac * 102.0 // 346° -> 448° (88°)
            let lDeg = lRaw.truncatingRemainder(dividingBy: 360.0)
            let bCenter = 0.7 + 1.4 * sin(frac * .pi * 2.1 + 0.4) + nextSigned() * 0.9
            let radius = 3.0 + nextUnit() * 2.4
            let riftStrength = 0.60 + 0.38 * sin(frac * .pi)
            puffs.append(makePuff(
                lDeg: lDeg,
                bDeg: bCenter,
                angularRadiusDeg: radius,
                intensity: riftStrength,
                layer: .darkRift,
                elongation: 1.45 + nextUnit() * 0.45,
                tiltOffsetRad: nextSigned() * 0.25,
                variant: i % 3
            ))
        }
        // Coalsack Nebula (l ≈ 303°, b ≈ -1°) & Cepheus/Cassiopeia dark pockets
        let extraDarkRifts: [(l: Double, b: Double, r: Double, w: Double)] = [
            (303.0, -1.0, 3.6, 0.88), (306.5, -0.4, 2.8, 0.72), // Coalsack
            (320.0, 0.8, 3.4, 0.65), (334.0, 0.2, 3.8, 0.70),
            (104.0, 1.5, 3.2, 0.56), (114.0, 0.8, 3.4, 0.54),
            (142.0, -0.8, 3.2, 0.48), (156.0, 0.4, 3.0, 0.44),
            (272.0, 0.2, 3.2, 0.55), (288.0, 0.9, 3.0, 0.58)
        ]
        for (idx, dark) in extraDarkRifts.enumerated() {
            puffs.append(makePuff(
                lDeg: dark.l,
                bDeg: dark.b,
                angularRadiusDeg: dark.r,
                intensity: dark.w,
                layer: .darkRift,
                elongation: 1.35 + nextUnit() * 0.35,
                tiltOffsetRad: nextSigned() * 0.3,
                variant: idx % 3
            ))
        }

        return puffs
    }()

    private static func wrappedAngleDiffDeg(_ a: Double, _ b: Double) -> Double {
        var diff = (a - b).truncatingRemainder(dividingBy: 360.0)
        if diff > 180.0 { diff -= 360.0 }
        if diff < -180.0 { diff += 360.0 }
        return diff
    }

    private static func galacticSurfaceBrightness(lDeg: Double) -> Double {
        let bulge = exp(-pow(wrappedAngleDiffDeg(lDeg, 1.0) / 34.0, 2)) * 0.58
        let cygnus = exp(-pow(wrappedAngleDiffDeg(lDeg, 76.0) / 26.0, 2)) * 0.34
        let carina = exp(-pow(wrappedAngleDiffDeg(lDeg, 298.0) / 36.0, 2)) * 0.32
        let cassiopeia = exp(-pow(wrappedAngleDiffDeg(lDeg, 126.0) / 28.0, 2)) * 0.16
        return min(1.0, max(0.28, 0.30 + bulge + cygnus + carina + cassiopeia))
    }

    private static let fallbackStars: [BrightStar] = [
        .init(id: "sirius", name: "Sirius", constellation: "CMa", raHours: 6.752, decDeg: -16.716, magnitude: -1.46, colorTemp: .blueWhite, isNamed: true, hip: 32349, hr: 2491, colorIndexBV: 0.01),
        .init(id: "betelgeuse", name: "Betelgeuse", constellation: "Ori", raHours: 5.919, decDeg: 7.407, magnitude: 0.42, colorTemp: .orange, isNamed: true, hip: 27989, hr: 2061, colorIndexBV: 1.85),
        .init(id: "rigel", name: "Rigel", constellation: "Ori", raHours: 5.242, decDeg: -8.202, magnitude: 0.13, colorTemp: .blueWhite, isNamed: true, hip: 24436, hr: 1713, colorIndexBV: -0.03),
        .init(id: "polaris", name: "Polaris", constellation: "UMi", raHours: 2.530, decDeg: 89.264, magnitude: 1.98, colorTemp: .yellowWhite, isNamed: true, hip: 11767, hr: 424, colorIndexBV: 0.60),
        .init(id: "vega", name: "Vega", constellation: "Lyr", raHours: 18.616, decDeg: 38.784, magnitude: 0.03, colorTemp: .blueWhite, isNamed: true, hip: 91262, hr: 7001, colorIndexBV: 0.00),
        .init(id: "arcturus", name: "Arcturus", constellation: "Boo", raHours: 14.261, decDeg: 19.182, magnitude: -0.05, colorTemp: .orange, isNamed: true, hip: 69673, hr: 5340, colorIndexBV: 1.23)
    ]
    private static let fallbackLines: [ConstellationLine] = [
        .init(id: "ori1", starA: "betelgeuse", starB: "rigel")
    ]
    private static let fallbackLabels: [ConstellationLabel] = [
        .init(id: "lbl-ori", name: "ORION", raHours: 5.60, decDeg: -0.5)
    ]
}
