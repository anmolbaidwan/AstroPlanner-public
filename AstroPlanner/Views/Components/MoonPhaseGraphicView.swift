import SwiftUI

/// Crisp vector Moon Phase graphic rendered via SwiftUI `Canvas` using exact elliptical
/// terminator geometry computed from lunar illumination (0...1) and waxing/waning state.
struct MoonPhaseGraphicView: View {
    let illumination: Double
    let isWaxing: Bool
    let phaseName: String
    let nightVision: Bool
    var diameter: CGFloat = 52
    var showPercentLabel: Bool = true

    private var clampedIllumination: Double {
        max(0.0, min(1.0, illumination))
    }

    private var percentText: String {
        "\(Int((clampedIllumination * 100.0).rounded()))%"
    }

    var body: some View {
        VStack(spacing: 4) {
            Canvas { context, size in
                drawMoon(into: &context, size: size)
            }
            .frame(width: diameter, height: diameter)
            .accessibilityLabel("\(phaseName), \(percentText) illuminated")

            if showPercentLabel {
                Text(percentText)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
                    .lineLimit(1)
            }
        }
    }

    private func drawMoon(into context: inout GraphicsContext, size: CGSize) {
        let side = min(size.width, size.height)
        let r = side * 0.44
        let cx = size.width * 0.5
        let cy = size.height * 0.5
        let center = CGPoint(x: cx, y: cy)
        let discRect = CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)
        let discPath = Path(ellipseIn: discRect)

        // Subtle outer lunar halo (disabled in Red Night Mode to preserve dark adaptation)
        if !nightVision && clampedIllumination > 0.08 {
            let glowR = r * 1.24
            let glowRect = CGRect(x: cx - glowR, y: cy - glowR, width: glowR * 2, height: glowR * 2)
            let glowAlpha = 0.06 + clampedIllumination * 0.12
            context.fill(
                Path(ellipseIn: glowRect),
                with: .radialGradient(
                    Gradient(colors: [
                        AstroTheme.moonColor(nightVision: false).opacity(glowAlpha),
                        Color.clear
                    ]),
                    center: center,
                    startRadius: r * 0.85,
                    endRadius: glowR
                )
            )
        }

        // Unlit dark lunar hemisphere (subtle obsidian earthshine in Standard Mode, pure black in Red Night Mode)
        let darkFill: Color = nightVision
            ? Color.black
            : Color(red: 0.082, green: 0.105, blue: 0.160)
        context.fill(discPath, with: .color(darkFill))

        // Illuminated vector crescent / quarter / gibbous / full path
        if clampedIllumination > 0.015 {
            let litPath: Path
            if clampedIllumination >= 0.985 {
                litPath = discPath
            } else {
                litPath = illuminatedPhasePath(center: center, radius: r, k: clampedIllumination, waxing: isWaxing)
            }

            let litStart: Color = nightVision
                ? AstroTheme.redPrimary
                : Color(red: 0.98, green: 0.95, blue: 0.86)
            let litEnd: Color = nightVision
                ? AstroTheme.redSecondary
                : Color(red: 0.84, green: 0.78, blue: 0.63)

            context.drawLayer { layer in
                layer.clip(to: litPath)
                layer.fill(
                    discPath,
                    with: .radialGradient(
                        Gradient(colors: [litStart, litEnd]),
                        center: CGPoint(x: cx + (isWaxing ? r * 0.22 : -r * 0.22), y: cy - r * 0.18),
                        startRadius: r * 0.1,
                        endRadius: r * 1.25
                    )
                )

                // Subtle vector lunar maria shading clipped cleanly inside the illuminated portion
                let mariaColor: Color = nightVision
                    ? Color.black.opacity(0.28)
                    : Color(red: 0.52, green: 0.49, blue: 0.43).opacity(0.24)
                let mariaSpecs: [(dx: CGFloat, dy: CGFloat, rx: CGFloat, ry: CGFloat)] = [
                    (-0.22, -0.22, 0.24, 0.20), // Mare Imbrium
                    (0.18, -0.14, 0.20, 0.16),  // Mare Serenitatis
                    (0.32, 0.06, 0.18, 0.14),   // Mare Tranquillitatis
                    (-0.34, 0.10, 0.16, 0.22),  // Oceanus Procellarum
                    (0.12, 0.28, 0.14, 0.12)    // Mare Nectaris / Nubium
                ]
                for mare in mariaSpecs {
                    let mRect = CGRect(
                        x: cx + mare.dx * r - mare.rx * r,
                        y: cy + mare.dy * r - mare.ry * r,
                        width: mare.rx * 2 * r,
                        height: mare.ry * 2 * r
                    )
                    layer.fill(Path(ellipseIn: mRect), with: .color(mariaColor))
                }
            }
        }

        // Delicate outer rim stroke so New Moon and crescent dark limbs remain legible
        let rimColor: Color = nightVision
            ? AstroTheme.redGridline
            : AstroTheme.moonColor(nightVision: false).opacity(0.35)
        context.stroke(discPath, with: .color(rimColor), lineWidth: 0.85)
    }

    /// Constructs an exact closed vector path for the illuminated lunar disc:
    /// - Outer limb semicircle (`+cos(θ)` for waxing right limb, `-cos(θ)` for waning left limb)
    /// - Elliptical terminator (`-(2k - 1)·cos(θ)` for waxing, `+(2k - 1)·cos(θ)` for waning)
    private func illuminatedPhasePath(
        center: CGPoint,
        radius r: CGFloat,
        k: Double,
        waxing: Bool
    ) -> Path {
        let steps = 48
        let limbSign: CGFloat = waxing ? 1.0 : -1.0
        let termFactor = CGFloat(2.0 * k - 1.0) // -1 (New) → 0 (Quarter) → +1 (Full)

        var path = Path()

        // 1. Trace outer illuminated limb from North pole (-π/2) to South pole (+π/2)
        for i in 0...steps {
            let t = Double(i) / Double(steps)
            let theta = -Double.pi / 2.0 + t * Double.pi
            let x = center.x + limbSign * r * CGFloat(cos(theta))
            let y = center.y + r * CGFloat(sin(theta))
            if i == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }

        // 2. Trace elliptical terminator back from South pole (+π/2) to North pole (-π/2)
        for i in stride(from: steps, through: 0, by: -1) {
            let t = Double(i) / Double(steps)
            let theta = -Double.pi / 2.0 + t * Double.pi
            let x = center.x - limbSign * termFactor * r * CGFloat(cos(theta))
            let y = center.y + r * CGFloat(sin(theta))
            path.addLine(to: CGPoint(x: x, y: y))
        }

        path.closeSubpath()
        return path
    }
}

#Preview {
    HStack(spacing: 16) {
        MoonPhaseGraphicView(illumination: 0.02, isWaxing: true, phaseName: "New Moon", nightVision: false)
        MoonPhaseGraphicView(illumination: 0.24, isWaxing: true, phaseName: "Waxing Crescent", nightVision: false)
        MoonPhaseGraphicView(illumination: 0.50, isWaxing: true, phaseName: "First Quarter", nightVision: false)
        MoonPhaseGraphicView(illumination: 0.78, isWaxing: true, phaseName: "Waxing Gibbous", nightVision: false)
        MoonPhaseGraphicView(illumination: 0.99, isWaxing: false, phaseName: "Full Moon", nightVision: false)
        MoonPhaseGraphicView(illumination: 0.30, isWaxing: false, phaseName: "Waning Crescent", nightVision: false)
    }
    .padding()
    .background(AstroTheme.obsidianBase)
}
