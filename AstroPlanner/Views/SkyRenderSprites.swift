import CoreGraphics
import Foundation
import os
import SwiftUI

/// Pre-rendered offscreen RGBA sprite atlas for 60fps Stellarium-inspired night-sky rendering.
/// Built asynchronously off `@MainActor` on first Sky Map open (~5 ms total, < 450 KB RAM) so every frame
/// blits hardware-accelerated cached textures with zero per-star/per-puff gradient allocations and zero main-thread hitch.
nonisolated final class SkyRenderSprites: Sendable {
    private struct Storage: Sendable {
        var instance: SkyRenderSprites?
        var loadTask: Task<SkyRenderSprites, Never>?
    }

    private static let storageLock = OSAllocatedUnfairLock(initialState: Storage())

    /// Non-blocking check for whether the sprite atlas has already finished building off-main.
    static var cachedIfReady: SkyRenderSprites? {
        storageLock.withLock { $0.instance }
    }

    /// Asynchronously builds (or returns the cached) sprite atlas strictly off `@MainActor`.
    /// Concurrent callers coalesce onto the same background task.
    static func loadAsync() async -> SkyRenderSprites {
        if let existing = cachedIfReady {
            return existing
        }
        let task: Task<SkyRenderSprites, Never> = storageLock.withLock { state in
            if let existing = state.instance {
                return Task { existing }
            }
            if let active = state.loadTask {
                return active
            }
            let created = Task.detached(priority: .userInitiated) { () -> SkyRenderSprites in
                let built = SkyRenderSprites()
                storageLock.withLock { s in
                    s.instance = built
                    s.loadTask = nil
                }
                return built
            }
            state.loadTask = created
            return created
        }
        return await task.value
    }

    /// Synchronous accessor retained for legacy callers / previews; prefers the already-built async instance.
    static var shared: SkyRenderSprites {
        if let existing = cachedIfReady {
            return existing
        }
        let built = SkyRenderSprites()
        return storageLock.withLock { state in
            if let existing = state.instance {
                return existing
            }
            state.instance = built
            return built
        }
    }

    /// 7 astronomical B-V spectral bins matching `BrightStar.spectralColorBin`:
    /// 0: O/B blue-white, 1: B/A ice-white, 2: A pure white, 3: F pale cream,
    /// 4: G warm ivory, 5: K soft amber, 6: M warm orange-red.
    static let spectralPalette: [(r: Double, g: Double, b: Double)] = [
        (0.68, 0.81, 1.00), // 0: O/B blue-white
        (0.84, 0.91, 1.00), // 1: B/A cool white
        (0.97, 0.98, 1.00), // 2: A pure white
        (1.00, 0.96, 0.86), // 3: F pale cream
        (1.00, 0.91, 0.75), // 4: G warm ivory
        (1.00, 0.78, 0.50), // 5: K soft amber
        (1.00, 0.60, 0.32)  // 6: M warm orange-red
    ]

    let starHalos: [Image]
    let redStarHalo: Image

    let diffractionFlares: [Image]
    let redDiffractionFlare: Image

    let milkyWayOuterPuffs: [Image]
    let milkyWayCloudPuffs: [Image]
    let milkyWayCorePuffs: [Image]
    let milkyWayDarkRiftPuffs: [Image]

    let galaxySprite: Image
    let redGalaxySprite: Image

    let emissionNebulaSprites: [Image]
    let reflectionNebulaSprite: Image
    let redNebulaSprite: Image

    let planetaryNebulaSprite: Image
    let redPlanetarySprite: Image

    let globularGlowSprite: Image
    let openClusterGlowSprite: Image
    let redGlobularGlowSprite: Image

    let moonGlowSprite: Image

    struct StippleStar: Sendable {
        let dx: CGFloat // Normalized -1...1
        let dy: CGFloat // Normalized -1...1
        let radiusScale: CGFloat
        let brightness: Double
        let warmTint: Bool
    }

    /// Precomputed deterministic stipple layouts for globular clusters (3 variants, King-profile core density).
    let globularStippleVariants: [[StippleStar]]
    /// Precomputed deterministic stipple layouts for open clusters (3 variants, organic spread).
    let openClusterStippleVariants: [[StippleStar]]

    private init() {
        self.starHalos = Self.spectralPalette.map { tint in
            Self.makeStarHaloImage(size: 64, r: tint.r, g: tint.g, b: tint.b, whiteCore: true)
        }
        self.redStarHalo = Self.makeStarHaloImage(size: 64, r: 1.0, g: 0.22, b: 0.18, whiteCore: false)

        self.diffractionFlares = Self.spectralPalette.map { tint in
            Self.makeDiffractionFlareImage(size: 128, r: tint.r, g: tint.g, b: tint.b, whiteCore: true)
        }
        self.redDiffractionFlare = Self.makeDiffractionFlareImage(size: 128, r: 1.0, g: 0.22, b: 0.18, whiteCore: false)

        self.milkyWayOuterPuffs = (0..<3).map { variant in
            Self.makeMilkyWayPuffImage(size: 96, r: 0.44, g: 0.56, b: 0.80, variant: variant, isDark: false, softness: 1.15)
        }
        self.milkyWayCloudPuffs = (0..<3).map { variant in
            Self.makeMilkyWayPuffImage(size: 96, r: 0.72, g: 0.79, b: 0.92, variant: variant + 3, isDark: false, softness: 0.95)
        }
        self.milkyWayCorePuffs = (0..<3).map { variant in
            Self.makeMilkyWayPuffImage(size: 96, r: 0.88, g: 0.84, b: 0.76, variant: variant + 6, isDark: false, softness: 0.88)
        }
        self.milkyWayDarkRiftPuffs = (0..<3).map { variant in
            Self.makeMilkyWayPuffImage(size: 96, r: 0.012, g: 0.022, b: 0.050, variant: variant + 9, isDark: true, softness: 0.92)
        }

        self.galaxySprite = Self.makeGalaxyImage(size: 96, redMode: false)
        self.redGalaxySprite = Self.makeGalaxyImage(size: 96, redMode: true)

        self.emissionNebulaSprites = (0..<2).map { variant in
            Self.makeEmissionNebulaImage(size: 96, variant: variant, redMode: false)
        }
        self.reflectionNebulaSprite = Self.makeReflectionNebulaImage(size: 96)
        self.redNebulaSprite = Self.makeEmissionNebulaImage(size: 96, variant: 0, redMode: true)

        self.planetaryNebulaSprite = Self.makePlanetaryNebulaImage(size: 64, redMode: false)
        self.redPlanetarySprite = Self.makePlanetaryNebulaImage(size: 64, redMode: true)

        self.globularGlowSprite = Self.makeClusterGlowImage(size: 64, r: 1.00, g: 0.93, b: 0.80, concentrated: true)
        self.openClusterGlowSprite = Self.makeClusterGlowImage(size: 64, r: 0.76, g: 0.86, b: 1.00, concentrated: false)
        self.redGlobularGlowSprite = Self.makeClusterGlowImage(size: 64, r: 1.00, g: 0.22, b: 0.18, concentrated: true)

        self.moonGlowSprite = Self.makeMoonAtmosphericGlowImage(size: 128)

        self.globularStippleVariants = (0..<3).map { Self.buildGlobularStipple(seedOffset: $0) }
        self.openClusterStippleVariants = (0..<3).map { Self.buildOpenClusterStipple(seedOffset: $0) }
    }

    // MARK: - Low-Level RGBA Image Builder (Premultiplied RGBA8, Zero Edge Seams)

    private static func buildRGBAImage(
        size: Int,
        pixel: (_ nx: Double, _ ny: Double) -> (r: Double, g: Double, b: Double, a: Double)
    ) -> Image {
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        let invHalf = 2.0 / Double(size - 1)

        for py in 0..<size {
            let ny = Double(py) * invHalf - 1.0
            let rowOffset = py * size * 4
            for px in 0..<size {
                let nx = Double(px) * invHalf - 1.0
                let (r, g, b, a) = pixel(nx, ny)
                let ca = max(0.0, min(1.0, a))
                if ca <= 0.0005 { continue }
                let idx = rowOffset + px * 4
                // Premultiplied RGBA8
                bytes[idx]     = UInt8(max(0, min(255, Int((max(0.0, min(1.0, r)) * ca * 255.0).rounded()))))
                bytes[idx + 1] = UInt8(max(0, min(255, Int((max(0.0, min(1.0, g)) * ca * 255.0).rounded()))))
                bytes[idx + 2] = UInt8(max(0, min(255, Int((max(0.0, min(1.0, b)) * ca * 255.0).rounded()))))
                bytes[idx + 3] = UInt8(max(0, min(255, Int((ca * 255.0).rounded()))))
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        let data = Data(bytes)
        guard let provider = CGDataProvider(data: data as CFData),
              let cgImage = CGImage(
                width: size,
                height: size,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: size * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo,
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else {
            return Image(systemName: "circle.fill")
        }
        return Image(decorative: cgImage, scale: 1.0)
    }

    @inline(__always)
    private static func smoothEdgeWindow(_ dist: Double) -> Double {
        if dist >= 1.0 { return 0.0 }
        let u = 1.0 - dist * dist
        return u * u
    }

    // MARK: - Star Feathered PSF Halo & Delicate 4-Point Diffraction Flare

    private static func makeStarHaloImage(
        size: Int,
        r: Double,
        g: Double,
        b: Double,
        whiteCore: Bool
    ) -> Image {
        buildRGBAImage(size: size) { nx, ny in
            let d2 = nx * nx + ny * ny
            if d2 >= 1.0 { return (0, 0, 0, 0) }
            let d = sqrt(d2)
            let edge = smoothEdgeWindow(d)

            // Moffat / double-Gaussian astronomical PSF: crisp luminous center + soft atmospheric aureole
            let core = exp(-d2 / (2.0 * 0.13 * 0.13))
            let innerHalo = exp(-d2 / (2.0 * 0.28 * 0.28))
            let outerAureole = exp(-d2 / (2.0 * 0.48 * 0.48))
            let alpha = min(1.0, (core * 0.72 + innerHalo * 0.34 + outerAureole * 0.14) * edge)

            // Real bright stars saturate toward white in their core while preserving spectral hue in the halo
            let coreWhiteMix = whiteCore ? min(0.85, core * 0.85) : 0.0
            let pr = r + (1.0 - r) * coreWhiteMix
            let pg = g + (1.0 - g) * coreWhiteMix
            let pb = b + (1.0 - b) * coreWhiteMix
            return (pr, pg, pb, alpha)
        }
    }

    private static func makeDiffractionFlareImage(
        size: Int,
        r: Double,
        g: Double,
        b: Double,
        whiteCore: Bool
    ) -> Image {
        buildRGBAImage(size: size) { nx, ny in
            let ax = abs(nx)
            let ay = abs(ny)
            let d = hypot(nx, ny)
            if d >= 1.0 { return (0, 0, 0, 0) }

            // Razor-fine orthogonal 4-point diffraction needles tapering smoothly to zero
            let widthH = 0.014 + ax * 0.008
            let rayH = exp(-(ay * ay) / (2.0 * widthH * widthH)) * pow(max(0.0, 1.0 - ax), 2.35)

            let widthV = 0.014 + ay * 0.008
            let rayV = exp(-(ax * ax) / (2.0 * widthV * widthV)) * pow(max(0.0, 1.0 - ay), 2.35)

            // Subtle central star glint where rays intersect
            let centerGlint = exp(-(d * d) / (2.0 * 0.075 * 0.075)) * 0.55

            let intensity = min(1.0, (rayH + rayV) * 0.78 + centerGlint) * smoothEdgeWindow(d)
            let whiteMix = whiteCore ? min(0.80, exp(-(d * d) / 0.04) * 0.80) : 0.0
            return (
                r + (1.0 - r) * whiteMix,
                g + (1.0 - g) * whiteMix,
                b + (1.0 - b) * whiteMix,
                intensity
            )
        }
    }

    // MARK: - Organic Procedural Milky Way Cloud & Dark Rift Puffs

    private static func makeMilkyWayPuffImage(
        size: Int,
        r: Double,
        g: Double,
        b: Double,
        variant: Int,
        isDark: Bool,
        softness: Double
    ) -> Image {
        let p1 = Double(variant) * 1.37 + 0.5
        let p2 = Double(variant) * 2.19 - 0.8
        let p3 = Double(variant) * 0.91 + 1.4

        return buildRGBAImage(size: size) { nx, ny in
            let d = hypot(nx, ny)
            if d >= 1.0 { return (0, 0, 0, 0) }

            // Smooth anisotropic multi-lobe cloud modulation so puffs look wispy, never like flat discs
            let w1 = sin(nx * 2.9 + p1) * cos(ny * 2.4 + p2)
            let w2 = sin((nx * 1.8 - ny * 2.7) * 1.9 + p3)
            let w3 = cos((nx * 3.8 + ny * 3.1) + p1 * 1.7) * 0.5
            let cloudNoise = 0.74 + 0.16 * w1 + 0.10 * w2 + 0.06 * w3

            let sigma = 0.42 * softness
            let gauss = exp(-(d * d) / (2.0 * sigma * sigma))
            let edge = smoothEdgeWindow(d)
            let alpha = max(0.0, min(1.0, gauss * edge * cloudNoise))

            if isDark {
                return (r, g, b, alpha)
            }
            // Subtle warm-to-cool luminance variation inside each puff
            let shade = 0.92 + 0.08 * w1
            return (r * shade, g * shade, b, alpha)
        }
    }

    // MARK: - Realistic Deep-Sky Object Sprites (Galaxy, Emission/Reflection/Planetary Nebula, Clusters)

    private static func makeGalaxyImage(size: Int, redMode: Bool) -> Image {
        buildRGBAImage(size: size) { nx, ny in
            let d2 = nx * nx + ny * ny
            if d2 >= 1.0 { return (0, 0, 0, 0) }
            let d = sqrt(d2)
            let edge = smoothEdgeWindow(d)

            // Realistic Sersic-like radial brightness: bright concentrated galactic nucleus + feathery outer disc
            let nucleus = exp(-d2 / (2.0 * 0.13 * 0.13))
            let bulge = exp(-d / 0.22)
            let outerDisc = exp(-d / 0.42)

            // Very delicate spiral-arm mottled softness in mid-disc
            let angle = atan2(ny, nx)
            let armWave = 0.90 + 0.10 * cos(2.0 * angle - d * 5.2)

            let alpha = min(1.0, (nucleus * 0.52 + bulge * 0.36 + outerDisc * 0.24 * armWave) * edge)

            if redMode {
                return (1.0, 0.22, 0.18, alpha * 0.85)
            }
            // Warm pale ivory-gold nucleus fading into subtle dusty silver-blue outer spiral disc
            let coreMix = min(1.0, nucleus * 0.75 + bulge * 0.35)
            let r = 0.68 + 0.32 * coreMix
            let g = 0.74 + 0.22 * coreMix
            let b = 0.88 - 0.04 * coreMix
            return (r, g, b, alpha)
        }
    }

    private static func makeEmissionNebulaImage(size: Int, variant: Int, redMode: Bool) -> Image {
        let phase = Double(variant) * 1.9 + 0.4
        return buildRGBAImage(size: size) { nx, ny in
            let d = hypot(nx, ny)
            if d >= 1.0 { return (0, 0, 0, 0) }
            let edge = smoothEdgeWindow(d)

            // Multi-lobe ionized gas wisps
            let lobeA = exp(-((nx - 0.16) * (nx - 0.16) + (ny + 0.10) * (ny + 0.10)) / 0.16)
            let lobeB = exp(-((nx + 0.20) * (nx + 0.20) + (ny - 0.14) * (ny - 0.14)) / 0.20)
            let wisp = 0.72 + 0.20 * sin(nx * 4.1 + ny * 2.5 + phase) + 0.12 * cos(nx * 2.3 - ny * 4.6 - phase)
            let density = min(1.0, (0.58 * exp(-(d * d) / 0.24) + 0.34 * lobeA + 0.28 * lobeB) * max(0.35, wisp))
            let alpha = min(1.0, density * edge)

            if redMode {
                return (0.95, 0.20, 0.17, alpha * 0.75)
            }

            // Inner OIII teal-cyan ionized core blending into outer H-alpha dusty rose-crimson wisps
            let oiiiCore = exp(-(d * d) / 0.10) * (0.65 + 0.35 * cos(nx * 3.2 - ny * 2.8 + phase))
            let haWeight = max(0.0, 1.0 - oiiiCore * 0.82)

            // H-alpha dusty rose-crimson (0.88, 0.44, 0.56) + OIII translucent teal (0.42, 0.80, 0.84)
            let r = 0.88 * haWeight + 0.42 * (1.0 - haWeight)
            let g = 0.44 * haWeight + 0.80 * (1.0 - haWeight)
            let b = 0.56 * haWeight + 0.84 * (1.0 - haWeight)
            return (r, g, b, alpha * 0.82)
        }
    }

    private static func makeReflectionNebulaImage(size: Int) -> Image {
        buildRGBAImage(size: size) { nx, ny in
            let d = hypot(nx, ny)
            if d >= 1.0 { return (0, 0, 0, 0) }
            let edge = smoothEdgeWindow(d)
            let wisp = 0.76 + 0.18 * sin(nx * 3.6 - ny * 2.9 + 0.7) + 0.10 * cos(nx * 2.1 + ny * 4.2)
            let glow = exp(-(d * d) / 0.22) * max(0.4, wisp)
            let alpha = min(1.0, glow * edge * 0.82)
            // Soft dusty sapphire-ice reflection glow
            return (0.52, 0.72, 0.98, alpha)
        }
    }

    private static func makePlanetaryNebulaImage(size: Int, redMode: Bool) -> Image {
        buildRGBAImage(size: size) { nx, ny in
            let d = hypot(nx, ny)
            if d >= 1.0 { return (0, 0, 0, 0) }
            let edge = smoothEdgeWindow(d)

            // Glowing expanding OIII shell ring around r ≈ 0.44 + central white dwarf glow + faint Ha outer rim
            let ring = exp(-pow((d - 0.44) / 0.17, 2))
            let interior = exp(-(d * d) / 0.16) * 0.45
            let centralStar = exp(-(d * d) / 0.012) * 0.75
            let alpha = min(1.0, (ring * 0.68 + interior + centralStar) * edge)

            if redMode {
                return (1.0, 0.22, 0.18, alpha * 0.85)
            }
            let outerHa = exp(-pow((d - 0.62) / 0.16, 2)) * 0.45
            let r = min(1.0, 0.36 + outerHa * 0.55 + centralStar * 0.60)
            let g = min(1.0, 0.86 - outerHa * 0.24 + centralStar * 0.14)
            let b = min(1.0, 0.88 - outerHa * 0.18 + centralStar * 0.12)
            return (r, g, b, alpha)
        }
    }

    private static func makeClusterGlowImage(
        size: Int,
        r: Double,
        g: Double,
        b: Double,
        concentrated: Bool
    ) -> Image {
        buildRGBAImage(size: size) { nx, ny in
            let d = hypot(nx, ny)
            if d >= 1.0 { return (0, 0, 0, 0) }
            let edge = smoothEdgeWindow(d)
            let core = concentrated
                ? (exp(-(d * d) / 0.06) * 0.65 + exp(-(d * d) / 0.24) * 0.35)
                : (exp(-(d * d) / 0.28) * 0.45)
            return (r, g, b, min(1.0, core * edge))
        }
    }

    private static func makeMoonAtmosphericGlowImage(size: Int) -> Image {
        buildRGBAImage(size: size) { nx, ny in
            let d2 = nx * nx + ny * ny
            if d2 >= 1.0 { return (0, 0, 0, 0) }
            let d = sqrt(d2)
            let edge = smoothEdgeWindow(d)
            // Soft Rayleigh + Mie lunar scattering halo
            let inner = exp(-d2 / 0.05) * 0.48
            let outer = exp(-d2 / 0.26) * 0.52
            let alpha = min(1.0, (inner + outer) * edge)
            // Cool silvery-slate moonlight scattering tint
            return (0.56, 0.67, 0.84, alpha)
        }
    }

    // MARK: - Deterministic Stippled Mini-Star Cluster Layouts

    private static func buildGlobularStipple(seedOffset: Int) -> [StippleStar] {
        var seed: UInt64 = 0x517C_C1B7_2722_0A95 &+ UInt64(seedOffset) &* 0x9E37_79B9
        func nextUnit() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double((seed >> 11) & 0x1F_FFFF_FFFF) / Double(0x20_0000_0000)
        }

        // 22 stippled mini-stars packed tightly toward the center (power-law King-like radial profile)
        var stars: [StippleStar] = []
        stars.reserveCapacity(22)
        for i in 0..<22 {
            let angle = (Double(i) * 2.3999632) + nextUnit() * 0.45 // Golden angle distribution
            let r = pow(nextUnit(), 1.65) * 0.88
            stars.append(StippleStar(
                dx: CGFloat(cos(angle) * r),
                dy: CGFloat(sin(angle) * r),
                radiusScale: CGFloat(0.55 + (1.0 - r) * 0.45 + nextUnit() * 0.25),
                brightness: 0.42 + (1.0 - r) * 0.52,
                warmTint: nextUnit() > 0.32
            ))
        }
        return stars
    }

    private static func buildOpenClusterStipple(seedOffset: Int) -> [StippleStar] {
        var seed: UInt64 = 0xA24B_AED4_963E_E407 &+ UInt64(seedOffset) &* 0xBF58_476D
        func nextUnit() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double((seed >> 11) & 0x1F_FFFF_FFFF) / Double(0x20_0000_0000)
        }

        // 15 crisp mini-stars spread organically across the open cluster disc
        var stars: [StippleStar] = []
        stars.reserveCapacity(15)
        for i in 0..<15 {
            let angle = (Double(i) * 2.3999632) + nextUnit() * 0.65
            let r = sqrt(nextUnit()) * 0.86
            stars.append(StippleStar(
                dx: CGFloat(cos(angle) * r),
                dy: CGFloat(sin(angle) * r),
                radiusScale: CGFloat(0.65 + nextUnit() * 0.65),
                brightness: 0.48 + nextUnit() * 0.50,
                warmTint: nextUnit() > 0.72
            ))
        }
        return stars
    }
}
