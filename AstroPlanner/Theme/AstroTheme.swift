import SwiftUI
import UIKit

/// Obsidian-Slate precision instrument design system inspired by Apple Pro apps, Flighty, and Linear.
/// - Standard Mode: Deep obsidian-charcoal base (#070A10) with an optional heavily desaturated
///   ambient twilight vignette strictly behind the hero header, translucent dark graphite glass
///   cards (#0E131D at ~76% opacity) with crisp 0.5pt white hairline borders (8–12% opacity),
///   crisp cool off-white (#F5F7FA) primary typography, muted slate (#94A3B8) secondary, and
///   subtle steel (#64748B) tertiary labels.
/// - Red Night Mode: Untouched dark-adaptation mode — pure #000000 black backgrounds
///   everywhere (cards, rows, strips, pills), #2A0808 subtle hairline borders, high-contrast
///   #FF3B30 primary numbers/titles, #CC2E26 secondary labels, and #661714 gridlines,
///   with zero filled colored boxes.
enum AstroTheme {
    // MARK: - Core Palette Constants

    // Red Night Mode palette (strict dark-adaptation contrast — preserved verbatim)
    static let redPrimary = Color(red: 1.000, green: 0.231, blue: 0.188)    // #FF3B30
    static let redSecondary = Color(red: 0.800, green: 0.180, blue: 0.149)  // #CC2E26
    static let redTertiary = Color(red: 0.651, green: 0.149, blue: 0.122)   // #A6261F
    static let redGridline = Color(red: 0.400, green: 0.090, blue: 0.078)   // #661714 (gridlines & dividers only)
    static let redBorder = Color(red: 0.165, green: 0.031, blue: 0.031)     // #2A0808 (hairline card/pill borders)

    // Standard Mode Obsidian-Slate Surfaces
    static let obsidianBase = Color(red: 0.027, green: 0.039, blue: 0.063)      // #070A10
    static let graphiteGlass = Color(red: 0.055, green: 0.075, blue: 0.114)     // #0E131D
    static let graphiteElevated = Color(red: 0.082, green: 0.110, blue: 0.165)  // #151C2A

    // Heavily desaturated hero ambient vignette tones (used strictly behind hero header)
    static let vignetteSlateIndigo = Color(red: 0.098, green: 0.133, blue: 0.212) // #192236
    static let vignetteCoolTeal = Color(red: 0.067, green: 0.161, blue: 0.192)    // #112931

    // Typography tokens
    static let coolOffWhite = Color(red: 0.961, green: 0.969, blue: 0.980)      // #F5F7FA
    static let mutedSlate = Color(red: 0.580, green: 0.639, blue: 0.722)        // #94A3B8
    static let subtleSteel = Color(red: 0.392, green: 0.455, blue: 0.545)       // #64748B

    // Restrained instrument accents (desaturated cool glacier-cyan & steel-blue)
    static let instrumentCyan = Color(red: 0.420, green: 0.722, blue: 0.824)    // #6BB8D2
    static let instrumentSlate = Color(red: 0.545, green: 0.643, blue: 0.784)   // #8BA4C8
    static let instrumentIce = Color(red: 0.820, green: 0.867, blue: 0.929)     // #D1DDED

    // Sky Map realistic Stellarium-inspired night-sky backdrop palette
    static let skyZenithNavy = Color(red: 0.012, green: 0.024, blue: 0.055)     // #03060E

    // Celestial DSO chart accents (subtle, astronomically grounded)
    static let skyGalaxySlate = Color(red: 0.635, green: 0.690, blue: 0.860)
    static let skyNebulaTeal = Color(red: 0.420, green: 0.745, blue: 0.765)
    static let skyNebulaRose = Color(red: 0.840, green: 0.540, blue: 0.640)
    static let skyClusterIce = Color(red: 0.640, green: 0.820, blue: 0.880)

    // Unified 5-Tier Astrophotography Rating Palette (SkyConditionTier)
    static let tierTerrible = Color(red: 0.937, green: 0.267, blue: 0.267)      // #EF4444 (Red, 0–19)
    static let tierPoor = Color(red: 0.976, green: 0.451, blue: 0.086)          // #F97316 (Orange, 20–39)
    static let tierAverage = Color(red: 0.918, green: 0.702, blue: 0.031)       // #EAB308 (Yellow, 40–59)
    static let tierGood = Color(red: 0.525, green: 0.937, blue: 0.675)          // #86EFAC (Light Green, 60–79)
    static let tierExcellent = Color(red: 0.086, green: 0.639, blue: 0.290)     // #16A34A (Full Green, 80–100)

    // Semantic status colors
    static let amberMarginal = Color(red: 0.961, green: 0.620, blue: 0.043)     // #F59E0B

    // MARK: - Surfaces (Pure #000000 in Red Night Mode)

    static func canvas(nightVision: Bool) -> Color {
        nightVision ? .black : obsidianBase
    }

    static func surface(nightVision: Bool) -> Color {
        nightVision ? .black : graphiteGlass.opacity(0.78)
    }

    static func subtleSurface(nightVision: Bool) -> Color {
        nightVision ? .black : Color.white.opacity(0.05)
    }

    // MARK: - Curves & Hairline Strokes

    /// Restrained cool instrument curve gradient for altitude charts and arcs.
    static func auroraGradient(nightVision: Bool) -> LinearGradient {
        if nightVision {
            return LinearGradient(
                colors: [redPrimary, redPrimary],
                startPoint: .leading,
                endPoint: .trailing
            )
        }
        return LinearGradient(
            colors: [instrumentSlate, instrumentCyan, instrumentIce],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    // MARK: - Foregrounds, Borders & Dividers

    static func primaryText(nightVision: Bool) -> Color {
        nightVision ? redPrimary : coolOffWhite
    }

    static func secondaryText(nightVision: Bool) -> Color {
        nightVision ? redSecondary : mutedSlate
    }

    static func tertiaryText(nightVision: Bool) -> Color {
        nightVision ? redTertiary : subtleSteel
    }

    /// Crisp hairline container/pill border (white at 10% opacity in Standard Mode, #2A0808 in Red Night Mode).
    static func hairline(nightVision: Bool) -> Color {
        nightVision ? redBorder : Color.white.opacity(0.10)
    }

    /// Gridlines and horizontal/vertical dividers (#661714 in Red Night Mode).
    static func gridline(nightVision: Bool) -> Color {
        nightVision ? redGridline : Color.white.opacity(0.08)
    }

    /// Unfilled progress bar track color.
    static func barTrack(nightVision: Bool) -> Color {
        nightVision ? redBorder : Color.white.opacity(0.09)
    }

    // MARK: - Semantic Accents

    static func accent(nightVision: Bool) -> Color {
        nightVision ? redPrimary : instrumentCyan
    }

    static func secondaryAccent(nightVision: Bool) -> Color {
        nightVision ? redSecondary : instrumentSlate
    }

    static func moonColor(nightVision: Bool) -> Color {
        nightVision ? redSecondary : Color(red: 0.90, green: 0.86, blue: 0.74)
    }

    static func sunColor(nightVision: Bool) -> Color {
        nightVision ? redTertiary : Color(red: 0.94, green: 0.68, blue: 0.42)
    }

    static func warningColor(nightVision: Bool) -> Color {
        nightVision ? redPrimary : amberMarginal
    }

    /// Unified 5-tier color-coding for 0–100 Astrophotography Ratings (`SkyConditionTier`).
    static func tierColor(_ tier: SkyConditionTier, nightVision: Bool) -> Color {
        if nightVision {
            switch tier {
            case .excellent, .good: return redPrimary
            case .average: return redSecondary
            case .poor: return redTertiary
            case .terrible: return redGridline
            }
        }
        switch tier {
        case .terrible: return tierTerrible
        case .poor: return tierPoor
        case .average: return tierAverage
        case .good: return tierGood
        case .excellent: return tierExcellent
        }
    }

    /// High-contrast label color for solid-filled `SkyConditionTier` pill badges.
    /// Uses crisp dark ink on light/yellow/light-green fills and crisp white on deep red/full-green fills.
    static func tierBadgeForeground(_ tier: SkyConditionTier, nightVision: Bool) -> Color {
        if nightVision {
            return tierColor(tier, nightVision: true)
        }
        switch tier {
        case .terrible:
            return .white
        case .poor, .average:
            return obsidianBase
        case .good:
            return Color(red: 0.020, green: 0.145, blue: 0.075)
        case .excellent:
            return .white
        }
    }

    static func scoreColor(for score: Int, nightVision: Bool) -> Color {
        tierColor(SkyConditionTier.from(score: score), nightVision: nightVision)
    }

    // MARK: - Clear Sky Strip Indicator Colors (Bars & Dots Only)

    /// Indicator color for cloud cover percentage (lower = clearer = better).
    static func cloudIndicatorColor(_ percent: Double, nightVision: Bool) -> Color {
        let clamped = max(0, min(100, percent))
        if nightVision {
            if clamped < 25 { return redPrimary }
            if clamped < 60 { return redSecondary }
            return redGridline
        }
        switch clamped {
        case ..<20: return tierExcellent
        case 20..<40: return tierGood
        case 40..<60: return tierAverage
        case 60..<80: return tierPoor
        default: return tierTerrible
        }
    }

    /// Indicator color for 1–5 Seeing / Transparency index (5 = best).
    static func indexIndicatorColor(_ index: Int?, nightVision: Bool) -> Color {
        guard let index else { return tertiaryText(nightVision: nightVision) }
        if nightVision {
            return index >= 4 ? redPrimary : (index >= 2 ? redSecondary : redGridline)
        }
        switch index {
        case 5: return tierExcellent
        case 4: return tierGood
        case 3: return tierAverage
        case 2: return tierPoor
        default: return tierTerrible
        }
    }

    /// Indicator color for wind speed (km/h).
    static func windIndicatorColor(_ kph: Double, nightVision: Bool) -> Color {
        if nightVision {
            return kph >= 22 ? redPrimary : redSecondary
        }
        if kph >= 26 { return tierTerrible }
        if kph >= 18 { return tierPoor }
        if kph >= 12 { return tierAverage }
        if kph < 8 { return tierExcellent }
        return tierGood
    }

    /// Indicator color for dew point spread (°C). Warning when Temp - Dew <= 2°C.
    static func dewIndicatorColor(_ spreadC: Double, nightVision: Bool) -> Color {
        if nightVision {
            return spreadC <= 2.0 ? redPrimary : redSecondary
        }
        if spreadC <= 1.0 { return tierTerrible }
        if spreadC <= 2.0 { return tierPoor }
        return coolOffWhite
    }

    // MARK: - Native Segmented Control Styling

    #if os(iOS)
    @MainActor
    static func applySegmentedControlAppearance(nightVision: Bool) {
        let appearance = UISegmentedControl.appearance()
        if nightVision {
            let primary = UIColor(red: 1.000, green: 0.231, blue: 0.188, alpha: 1.0)    // #FF3B30
            let secondary = UIColor(red: 0.800, green: 0.180, blue: 0.149, alpha: 1.0)  // #CC2E26
            let borderTint = UIColor(red: 0.165, green: 0.031, blue: 0.031, alpha: 1.0) // #2A0808
            appearance.backgroundColor = .black
            appearance.selectedSegmentTintColor = borderTint
            appearance.setTitleTextAttributes([.foregroundColor: secondary], for: .normal)
            appearance.setTitleTextAttributes([.foregroundColor: primary], for: .selected)
        } else {
            let bg = UIColor(red: 0.055, green: 0.075, blue: 0.114, alpha: 0.90)          // #0E131D
            let selectedTint = UIColor(red: 0.118, green: 0.161, blue: 0.231, alpha: 1.0) // #1E293B
            let normalText = UIColor(red: 0.580, green: 0.639, blue: 0.722, alpha: 1.0)   // #94A3B8
            let selectedText = UIColor(red: 0.961, green: 0.969, blue: 0.980, alpha: 1.0) // #F5F7FA
            appearance.backgroundColor = bg
            appearance.selectedSegmentTintColor = selectedTint
            appearance.setTitleTextAttributes([.foregroundColor: normalText], for: .normal)
            appearance.setTitleTextAttributes([.foregroundColor: selectedText], for: .selected)
        }
    }
    #endif
}

/// Deep obsidian-charcoal global canvas background (#070A10).
/// Optionally renders a subtle, heavily desaturated ambient twilight vignette strictly behind
/// the hero header (low opacity deep slate-indigo and faint cool teal).
/// Renders pure #000000 black in Red Night Mode.
struct AstroCanvasBackground: View {
    let nightVision: Bool
    var showHeroVignette: Bool = false

    var body: some View {
        if nightVision {
            Color.black.ignoresSafeArea()
        } else {
            ZStack(alignment: .top) {
                AstroTheme.obsidianBase

                if showHeroVignette {
                    ZStack {
                        // Subtle desaturated slate-indigo wash strictly behind top hero header
                        RadialGradient(
                            colors: [
                                AstroTheme.vignetteSlateIndigo.opacity(0.42),
                                AstroTheme.vignetteSlateIndigo.opacity(0.14),
                                Color.clear
                            ],
                            center: UnitPoint(x: 0.22, y: 0.08),
                            startRadius: 10,
                            endRadius: 310
                        )

                        // Faint cool teal twilight whisper (top trailing hero edge)
                        RadialGradient(
                            colors: [
                                AstroTheme.vignetteCoolTeal.opacity(0.30),
                                AstroTheme.vignetteCoolTeal.opacity(0.08),
                                Color.clear
                            ],
                            center: UnitPoint(x: 0.84, y: 0.10),
                            startRadius: 8,
                            endRadius: 260
                        )
                    }
                    .frame(height: 360)
                    .allowsHitTesting(false)
                }
            }
            .ignoresSafeArea()
        }
    }
}

/// Hairline separator respecting Red Night Mode (#661714) and Obsidian-Slate Mode.
struct InstrumentDivider: View {
    let nightVision: Bool

    var body: some View {
        Rectangle()
            .fill(AstroTheme.gridline(nightVision: nightVision))
            .frame(height: 0.5)
    }
}

/// Translucent dark graphite glass card (#0E131D at ~76% opacity) with crisp 0.5pt white hairline border.
/// In Red Night Mode, renders pure #000000 black with a subtle #2A0808 hairline border.
struct InstrumentCardModifier: ViewModifier {
    let nightVision: Bool
    var cornerRadius: CGFloat = 14

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if nightVision {
            content
                .background(Color.black, in: shape)
                .overlay(shape.stroke(AstroTheme.redBorder, lineWidth: 0.5))
        } else {
            content
                .background {
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(AstroTheme.graphiteGlass.opacity(0.76))
                    }
                }
                .overlay(
                    shape.stroke(Color.white.opacity(0.10), lineWidth: 0.5)
                )
        }
    }
}

/// Restrained Liquid Glass surface modifier for interactive pills and floating controls.
/// In Red Night Mode, renders pure #000000 black with a subtle #2A0808 hairline border
/// and zero specular glow to protect dark adaptation.
struct AdaptiveGlassModifier<S: Shape>: ViewModifier {
    let nightVision: Bool
    let shape: S
    var tint: Color?
    var interactive: Bool = false

    func body(content: Content) -> some View {
        if nightVision {
            content
                .background(Color.black, in: shape)
                .overlay(shape.stroke(AstroTheme.redBorder, lineWidth: 0.6))
        } else {
            let effectiveTint = tint ?? AstroTheme.graphiteGlass.opacity(0.68)
            let base: Glass = Glass.regular.tint(effectiveTint)
            let resolved = interactive ? base.interactive() : base
            content
                .glassEffect(resolved, in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.11), lineWidth: 0.5))
        }
    }
}

extension View {
    func instrumentCard(nightVision: Bool, cornerRadius: CGFloat = 14) -> some View {
        modifier(InstrumentCardModifier(nightVision: nightVision, cornerRadius: cornerRadius))
    }

    func adaptiveGlass<S: Shape>(
        nightVision: Bool,
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        modifier(AdaptiveGlassModifier(nightVision: nightVision, shape: shape, tint: tint, interactive: interactive))
    }
}

/// Single source of truth 5-tier color-coded badge pill (`SkyConditionTier`)
/// used across Hero, Hourly, 7-Day, 14-Day, Tooltips, and Widgets.
struct AstroRatingBadge: View {
    let score: Int
    let nightVision: Bool
    var showScore: Bool = false
    var compact: Bool = false

    private var tier: SkyConditionTier {
        SkyConditionTier.from(score: score)
    }

    var body: some View {
        let fillColor = AstroTheme.tierColor(tier, nightVision: nightVision)
        let fgColor = AstroTheme.tierBadgeForeground(tier, nightVision: nightVision)
        let text = showScore ? "\(score) · \(tier.rawValue)" : tier.rawValue

        Text(text)
            .font(.system(size: compact ? 8.5 : 10, weight: .bold))
            .tracking(compact ? 0.3 : 0.6)
            .monospacedDigit()
            .foregroundStyle(fgColor)
            .lineLimit(1)
            .padding(.horizontal, compact ? 6.5 : 9)
            .padding(.vertical, compact ? 2.5 : 3.5)
            .background(
                nightVision ? Color.black : fillColor,
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .stroke(
                        nightVision ? AstroTheme.redBorder : Color.white.opacity(0.14),
                        lineWidth: nightVision ? 0.75 : 0.5
                    )
            )
    }
}

/// Consistent 5-tier `SkyConditionTier` legend (Terrible → Excellent).
struct AstroRatingLegendView: View {
    let nightVision: Bool

    var body: some View {
        HStack(spacing: 0) {
            ForEach(SkyConditionTier.allCases) { tier in
                HStack(spacing: 3.5) {
                    Circle()
                        .fill(AstroTheme.tierColor(tier, nightVision: nightVision))
                        .frame(width: 6, height: 6)
                    Text(tier.rawValue)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}
