import SwiftUI

/// Scaled rectangular sensor FOV overlay showing how the target fits within
/// the active equipment profile's field of view.
struct FOVPreviewView: View {
    let rig: RigProfile
    let targetWidthArcmin: Double
    let targetHeightArcmin: Double
    var positionAngleDeg: Double? = nil
    let targetLabel: String
    let framingFit: FramingFit
    let nightVision: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("FOV FRAMING PREVIEW")
                    .font(.caption2.weight(.semibold))
                    .tracking(1.0)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
                Spacer()
                Text(framingFit.rawValue.uppercased())
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AstroTheme.primaryText(nightVision: nightVision))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(AstroTheme.subtleSurface(nightVision: nightVision), in: Capsule())
                    .overlay(Capsule().stroke(AstroTheme.hairline(nightVision: nightVision), lineWidth: 0.5))
            }

            Canvas { context, size in
                let fovW = max(rig.fieldOfViewWidthDegrees * 60.0, 1.0) // arcmin
                let fovH = max(rig.fieldOfViewHeightDegrees * 60.0, 1.0) // arcmin
                let tW = max(targetWidthArcmin, 0.2)
                let tH = max(targetHeightArcmin, 0.2)

                // Fit both the sensor rectangle and target ellipse comfortably inside canvas.
                let spanW = max(fovW, tW) * 1.25
                let spanH = max(fovH, tH) * 1.25
                let scale = min(size.width / spanW, size.height / spanH)

                let cx = size.width / 2.0
                let cy = size.height / 2.0

                // Subtle crosshair axes
                var axis = Path()
                axis.move(to: CGPoint(x: 0, y: cy))
                axis.addLine(to: CGPoint(x: size.width, y: cy))
                axis.move(to: CGPoint(x: cx, y: 0))
                axis.addLine(to: CGPoint(x: cx, y: size.height))
                context.stroke(
                    axis,
                    with: .color(AstroTheme.gridline(nightVision: nightVision)),
                    style: StrokeStyle(lineWidth: 0.5, dash: [3, 4])
                )

                // Target ellipse (scaled to true angular size & oriented by OpenNGC position angle)
                let ellipseW = max(6.0, CGFloat(tW * scale))
                let ellipseH = max(6.0, CGFloat(tH * scale))
                let localEllipseRect = CGRect(
                    x: -ellipseW / 2,
                    y: -ellipseH / 2,
                    width: ellipseW,
                    height: ellipseH
                )
                let localEllipsePath = Path(ellipseIn: localEllipseRect)
                context.drawLayer { layer in
                    layer.translateBy(x: cx, y: cy)
                    if let pa = positionAngleDeg {
                        // PA is measured East of North (0° = vertical major axis -> subtract 90° for horizontal major axis)
                        layer.rotate(by: .degrees(pa - 90.0))
                    }
                    if !nightVision {
                        layer.fill(
                            localEllipsePath,
                            with: .linearGradient(
                                Gradient(colors: [
                                    AstroTheme.instrumentSlate.opacity(0.28),
                                    AstroTheme.instrumentCyan.opacity(0.20)
                                ]),
                                startPoint: CGPoint(x: localEllipseRect.minX, y: localEllipseRect.minY),
                                endPoint: CGPoint(x: localEllipseRect.maxX, y: localEllipseRect.maxY)
                            )
                        )
                    }
                    layer.stroke(
                        localEllipsePath,
                        with: .color(nightVision ? AstroTheme.redPrimary.opacity(0.85) : AstroTheme.instrumentCyan.opacity(0.88)),
                        lineWidth: 1.1
                    )
                }

                // Active rig sensor FOV frame rectangle
                let frameW = max(12.0, CGFloat(fovW * scale))
                let frameH = max(8.0, CGFloat(fovH * scale))
                let frameRect = CGRect(
                    x: cx - frameW / 2,
                    y: cy - frameH / 2,
                    width: frameW,
                    height: frameH
                )
                let framePath = Path(frameRect)
                context.stroke(
                    framePath,
                    with: .color(AstroTheme.primaryText(nightVision: nightVision)),
                    lineWidth: 1.25
                )

                // Corner reticle ticks on sensor frame
                let tick: CGFloat = 7
                var corners = Path()
                // TL
                corners.move(to: CGPoint(x: frameRect.minX, y: frameRect.minY + tick))
                corners.addLine(to: CGPoint(x: frameRect.minX, y: frameRect.minY))
                corners.addLine(to: CGPoint(x: frameRect.minX + tick, y: frameRect.minY))
                // TR
                corners.move(to: CGPoint(x: frameRect.maxX - tick, y: frameRect.minY))
                corners.addLine(to: CGPoint(x: frameRect.maxX, y: frameRect.minY))
                corners.addLine(to: CGPoint(x: frameRect.maxX, y: frameRect.minY + tick))
                // BL
                corners.move(to: CGPoint(x: frameRect.minX, y: frameRect.maxY - tick))
                corners.addLine(to: CGPoint(x: frameRect.minX, y: frameRect.maxY))
                corners.addLine(to: CGPoint(x: frameRect.minX + tick, y: frameRect.maxY))
                // BR
                corners.move(to: CGPoint(x: frameRect.maxX - tick, y: frameRect.maxY))
                corners.addLine(to: CGPoint(x: frameRect.maxX, y: frameRect.maxY))
                corners.addLine(to: CGPoint(x: frameRect.maxX, y: frameRect.maxY - tick))
                context.stroke(corners, with: .color(AstroTheme.primaryText(nightVision: nightVision)), lineWidth: 2.0)
            }
            .frame(height: 170)
            .background(AstroTheme.canvas(nightVision: nightVision), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(AstroTheme.hairline(nightVision: nightVision), lineWidth: 0.5)
            )

            HStack {
                Text("\(rig.name) (\(rig.formattedFOV))")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
                Spacer()
                Text(targetLabel)
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
            }
        }
    }
}
