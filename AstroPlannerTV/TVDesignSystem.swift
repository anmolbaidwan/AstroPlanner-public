import SwiftUI

// MARK: - Bulletproof tvOS Safe-Area & Floating Tab Bar Container

/// Wraps every Apple TV tab in a smooth vertical scroll container with guaranteed clearance
/// below the floating tvOS tab bar pill and generous horizontal/bottom overscan margins.
/// Applies `AstroCanvasBackground` as an edge-to-edge background layer without collapsing
/// content safe areas.
struct TVScreenContainer<Content: View>: View {
    let nightVision: Bool
    var showHeroVignette: Bool = true
    @ViewBuilder let content: () -> Content

    @State private var measuredSafeArea: EdgeInsets = EdgeInsets(top: 60, leading: 80, bottom: 60, trailing: 80)

    /// Ensures the first element starts cleanly beneath the floating tvOS top tab bar pill
    /// regardless of whether tvOS injects full tab-bar safe-area insets (~140pt) or standard overscan (~60pt).
    private var topPadding: CGFloat {
        max(152 - measuredSafeArea.top, 28)
    }

    private var horizontalPadding: CGFloat {
        max(80 - measuredSafeArea.leading, 28)
    }

    private var bottomPadding: CGFloat {
        max(76 - measuredSafeArea.bottom, 52)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 28) {
                content()
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, topPadding)
            .padding(.bottom, bottomPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background {
            AstroCanvasBackground(nightVision: nightVision, showHeroVignette: showHeroVignette && !nightVision)
        }
        .onGeometryChange(for: EdgeInsets.self) { proxy in
            proxy.safeAreaInsets
        } action: { newInsets in
            measuredSafeArea = newInsets
        }
    }
}

// MARK: - Custom 10-Foot Focusable Button Styles (Zero Card Chrome Artifacts)

/// Flagship Obsidian-Slate focusable glass card button style for Apple TV.
/// Avoids `.buttonStyle(.card)`'s washed-out white overlay and circular blur bleed on dark UIs.
struct TVFocusCardButtonStyle: ButtonStyle {
    let nightVision: Bool
    var accentColor: Color? = nil
    var cornerRadius: CGFloat = 20
    var isSelected: Bool = false
    var focusScale: CGFloat = 1.03

    @Environment(\.isFocused) private var isFocused

    func makeBody(configuration: Configuration) -> some View {
        let highlight = accentColor ?? AstroTheme.accent(nightVision: nightVision)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let activeScale: CGFloat = configuration.isPressed ? 0.985 : (isFocused ? focusScale : 1.0)

        configuration.label
            .background {
                if nightVision {
                    shape.fill(Color.black)
                } else {
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(
                            isFocused
                                ? AstroTheme.graphiteElevated.opacity(0.92)
                                : AstroTheme.graphiteGlass.opacity(0.84)
                        )
                        if isFocused || isSelected {
                            shape.fill(highlight.opacity(isFocused ? 0.12 : 0.06))
                        }
                    }
                }
            }
            .overlay {
                shape.stroke(
                    isFocused
                        ? (nightVision ? AstroTheme.redPrimary : highlight.opacity(0.92))
                        : (isSelected
                            ? highlight.opacity(nightVision ? 0.85 : 0.65)
                            : AstroTheme.hairline(nightVision: nightVision)),
                    lineWidth: isFocused ? 2.5 : (isSelected ? 1.8 : 0.9)
                )
            }
            .shadow(
                color: (isFocused && !nightVision) ? highlight.opacity(0.28) : .clear,
                radius: isFocused ? 22 : 0,
                x: 0,
                y: isFocused ? 10 : 0
            )
            .scaleEffect(activeScale)
            .animation(.spring(response: 0.28, dampingFraction: 0.78), value: isFocused)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Clean horizontal pill button style for toggles (`Live North` / `Live South`, units, search actions).
/// Renders crisp hairline capsules with smooth focus scaling and zero double-bezel blur overlap.
struct TVPillButtonStyle: ButtonStyle {
    let nightVision: Bool
    var isSelected: Bool = false
    var accentColor: Color? = nil
    var horizontalPadding: CGFloat = 22
    var verticalPadding: CGFloat = 11

    @Environment(\.isFocused) private var isFocused

    func makeBody(configuration: Configuration) -> some View {
        let accent = accentColor ?? AstroTheme.accent(nightVision: nightVision)
        let capsule = Capsule()
        let activeScale: CGFloat = configuration.isPressed ? 0.96 : (isFocused ? 1.06 : 1.0)

        configuration.label
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .foregroundStyle(
                isFocused
                    ? (nightVision ? AstroTheme.redPrimary : Color.white)
                    : (isSelected
                        ? (nightVision ? AstroTheme.redPrimary : AstroTheme.coolOffWhite)
                        : AstroTheme.secondaryText(nightVision: nightVision))
            )
            .background {
                if nightVision {
                    capsule.fill(Color.black)
                } else if isFocused {
                    capsule.fill(accent.opacity(isSelected ? 0.42 : 0.30))
                } else if isSelected {
                    capsule.fill(accent.opacity(0.24))
                } else {
                    capsule.fill(AstroTheme.graphiteElevated.opacity(0.68))
                }
            }
            .overlay {
                capsule.stroke(
                    isFocused
                        ? (nightVision ? AstroTheme.redPrimary : accent)
                        : (isSelected
                            ? accent.opacity(nightVision ? 0.85 : 0.70)
                            : AstroTheme.hairline(nightVision: nightVision)),
                    lineWidth: isFocused ? 2.2 : (isSelected ? 1.4 : 0.85)
                )
            }
            .shadow(
                color: (isFocused && !nightVision) ? accent.opacity(0.32) : .clear,
                radius: isFocused ? 14 : 0,
                x: 0,
                y: isFocused ? 5 : 0
            )
            .scaleEffect(activeScale)
            .animation(.spring(response: 0.24, dampingFraction: 0.76), value: isFocused)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
    }
}

// MARK: - High-Contrast Bortle Badge

struct TVBortleBadge: View {
    let bortleClass: Int
    var sqm: Double? = nil
    let nightVision: Bool
    var compact: Bool = false

    var body: some View {
        let fg = BortleEstimator.badgeForegroundColor(for: bortleClass, nightVision: nightVision)
        let bg = BortleEstimator.badgeBackgroundColor(for: bortleClass, nightVision: nightVision)
        let border = BortleEstimator.badgeBorderColor(for: bortleClass, nightVision: nightVision)

        HStack(spacing: 6) {
            Circle()
                .fill(fg)
                .frame(width: compact ? 7 : 8, height: compact ? 7 : 8)

            Text("Bortle \(bortleClass)")
                .font(.system(size: compact ? 15 : 17, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(fg)

            if let sqm {
                Text(String(format: "· SQM %.1f", sqm))
                    .font(.system(size: compact ? 14 : 16, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(nightVision ? AstroTheme.redSecondary : AstroTheme.coolOffWhite.opacity(0.86))
            }
        }
        .padding(.horizontal, compact ? 12 : 15)
        .padding(.vertical, compact ? 5 : 7)
        .background(bg, in: Capsule())
        .overlay(Capsule().stroke(border, lineWidth: 1.0))
        .fixedSize(horizontal: true, vertical: false)
    }
}

// MARK: - 10-Foot Rating Badge

struct TVRatingBadge: View {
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
            .font(.system(size: compact ? 14 : 18, weight: .bold))
            .tracking(compact ? 0.3 : 0.6)
            .monospacedDigit()
            .foregroundStyle(fgColor)
            .lineLimit(1)
            .padding(.horizontal, compact ? 11 : 15)
            .padding(.vertical, compact ? 4 : 6)
            .background(
                nightVision ? Color.black : fillColor,
                in: Capsule()
            )
            .overlay(
                Capsule().stroke(
                    nightVision ? AstroTheme.redPrimary.opacity(0.8) : Color.white.opacity(0.18),
                    lineWidth: nightVision ? 1.2 : 0.75
                )
            )
    }
}

// MARK: - Hero Circular Score Ring

struct TVScoreRingView: View {
    let score: Int?
    let nightVision: Bool
    var diameter: CGFloat = 176
    var lineWidth: CGFloat = 14

    var body: some View {
        let resolvedScore = score ?? 0
        let progress = max(0.0, min(1.0, Double(resolvedScore) / 100.0))
        let tierColor = score.map { AstroTheme.scoreColor(for: $0, nightVision: nightVision) }
            ?? AstroTheme.tertiaryText(nightVision: nightVision)

        ZStack {
            if !nightVision, score != nil {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [tierColor.opacity(0.24), tierColor.opacity(0.06), Color.clear],
                            center: .center,
                            startRadius: diameter * 0.14,
                            endRadius: diameter * 0.65
                        )
                    )
                    .frame(width: diameter * 1.28, height: diameter * 1.28)
            }

            Circle()
                .stroke(
                    nightVision ? AstroTheme.redBorder : Color.white.opacity(0.09),
                    lineWidth: lineWidth
                )
                .frame(width: diameter, height: diameter)

            if score != nil {
                Circle()
                    .trim(from: 0, to: max(0.03, progress))
                    .stroke(
                        AngularGradient(
                            gradient: Gradient(colors: [
                                tierColor.opacity(0.75),
                                tierColor
                            ]),
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .frame(width: diameter, height: diameter)
                    .shadow(color: nightVision ? .clear : tierColor.opacity(0.42), radius: 10)
            }

            VStack(spacing: 2) {
                Text(score.map { "\($0)" } ?? "—")
                    .font(.system(size: diameter * 0.38, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(nightVision ? AstroTheme.redPrimary : (score == nil ? AstroTheme.tertiaryText(nightVision: false) : AstroTheme.coolOffWhite))
                    .lineLimit(1)

                Text("OUT OF 100")
                    .font(.system(size: 12, weight: .bold))
                    .tracking(1.1)
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
            }
        }
        .frame(width: diameter + 12, height: diameter + 12)
    }
}

// MARK: - Vector Moon Phase Graphic (10-Foot TV Edition)

struct TVMoonPhaseGraphicView: View {
    let illumination: Double
    let isWaxing: Bool
    let phaseName: String
    let nightVision: Bool
    var diameter: CGFloat = 86

    private var clampedIllumination: Double {
        max(0.0, min(1.0, illumination))
    }

    var body: some View {
        Canvas { context, size in
            drawMoon(into: &context, size: size)
        }
        .frame(width: diameter, height: diameter)
        .accessibilityLabel("\(phaseName), \(Int((clampedIllumination * 100).rounded()))% illuminated")
    }

    private func drawMoon(into context: inout GraphicsContext, size: CGSize) {
        let side = min(size.width, size.height)
        let r = side * 0.43
        let cx = size.width * 0.5
        let cy = size.height * 0.5
        let center = CGPoint(x: cx, y: cy)
        let discRect = CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)
        let discPath = Path(ellipseIn: discRect)

        if !nightVision && clampedIllumination > 0.08 {
            let glowR = r * 1.28
            let glowRect = CGRect(x: cx - glowR, y: cy - glowR, width: glowR * 2, height: glowR * 2)
            let glowAlpha = 0.08 + clampedIllumination * 0.14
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

        let darkFill: Color = nightVision
            ? Color.black
            : Color(red: 0.082, green: 0.105, blue: 0.160)
        context.fill(discPath, with: .color(darkFill))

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

                let mariaColor: Color = nightVision
                    ? Color.black.opacity(0.28)
                    : Color(red: 0.52, green: 0.49, blue: 0.43).opacity(0.24)
                let mariaSpecs: [(dx: CGFloat, dy: CGFloat, rx: CGFloat, ry: CGFloat)] = [
                    (-0.22, -0.22, 0.24, 0.20),
                    (0.18, -0.14, 0.20, 0.16),
                    (0.32, 0.06, 0.18, 0.14),
                    (-0.34, 0.10, 0.16, 0.22),
                    (0.12, 0.28, 0.14, 0.12)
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

        let rimColor: Color = nightVision
            ? AstroTheme.redGridline
            : AstroTheme.moonColor(nightVision: false).opacity(0.38)
        context.stroke(discPath, with: .color(rimColor), lineWidth: 1.0)
    }

    private func illuminatedPhasePath(
        center: CGPoint,
        radius r: CGFloat,
        k: Double,
        waxing: Bool
    ) -> Path {
        let steps = 48
        let limbSign: CGFloat = waxing ? 1.0 : -1.0
        let termFactor = CGFloat(2.0 * k - 1.0)

        var path = Path()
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

// MARK: - Active Geomagnetic Storm Banner

struct TVStormBannerCard: View {
    let banner: TonightStormBanner
    let nightVision: Bool
    var action: (() -> Void)? = nil

    var body: some View {
        let accent = TVSpaceWeatherPalette.gScaleColor(banner.storm.scale, nightVision: nightVision)
        let content = HStack(spacing: 18) {
            Text(banner.badgeCode)
                .font(.system(size: 22, weight: .heavy))
                .monospacedDigit()
                .foregroundStyle(nightVision ? AstroTheme.redPrimary : Color.white)
                .padding(.horizontal, 15)
                .padding(.vertical, 7)
                .background(nightVision ? Color.black : accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(accent.opacity(nightVision ? 0.9 : 0.0), lineWidth: 1.5)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(banner.headline)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(AstroTheme.primaryText(nightVision: nightVision))
                    .lineLimit(1)

                Text(banner.subtitle)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            if banner.isOpenEnded {
                Text("G3+ ACTIVE")
                    .font(.system(size: 14, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(nightVision ? Color.black : accent.opacity(0.16), in: Capsule())
                    .overlay(Capsule().stroke(accent.opacity(0.5), lineWidth: 1))
            }

            if action != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)

        if let action {
            Button(action: action) {
                content
            }
            .buttonStyle(TVFocusCardButtonStyle(nightVision: nightVision, accentColor: accent, cornerRadius: 18, isSelected: true, focusScale: 1.015))
        } else {
            content
                .background(
                    nightVision ? Color.black : accent.opacity(0.14),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(accent.opacity(nightVision ? 0.85 : 0.50), lineWidth: 1.4)
                )
        }
    }
}

// MARK: - First-Launch Empty Site Prompt

struct TVEmptySitePromptView: View {
    let title: String
    let message: String
    let nightVision: Bool
    let onOpenSites: () -> Void

    var body: some View {
        VStack(alignment: .center, spacing: 24) {
            ZStack {
                if !nightVision {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [AstroTheme.instrumentCyan.opacity(0.24), Color.clear],
                                center: .center,
                                startRadius: 8,
                                endRadius: 72
                            )
                        )
                        .frame(width: 140, height: 140)
                }

                Image(systemName: "mappin.and.ellipse")
                    .font(.system(size: 56, weight: .medium))
                    .foregroundStyle(AstroTheme.accent(nightVision: nightVision))
            }

            VStack(spacing: 10) {
                Text(title)
                    .font(.system(size: 36, weight: .bold))
                    .foregroundStyle(AstroTheme.primaryText(nightVision: nightVision))

                Text(message)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 760)
            }

            Button(action: onOpenSites) {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 20, weight: .bold))
                    Text("Search Observing Sites")
                        .font(.system(size: 22, weight: .bold))
                }
            }
            .buttonStyle(TVPillButtonStyle(nightVision: nightVision, isSelected: true, horizontalPadding: 34, verticalPadding: 16))
        }
        .padding(.vertical, 64)
        .padding(.horizontal, 48)
        .frame(maxWidth: .infinity)
        .instrumentCard(nightVision: nightVision, cornerRadius: 24)
    }
}
