import SwiftUI

/// Compact sparkline altitude arc rendered inline inside target list rows.
struct MiniAltitudeArcView: View {
    let samples: [AltitudeSample]
    let nightVision: Bool
    var referenceDate: Date = Date()

    var body: some View {
        Canvas { context, size in
            guard samples.count >= 2 else { return }

            let w = size.width
            let h = size.height
            let minY: Double = 0
            let maxY: Double = 90

            func xFor(index: Int) -> CGFloat {
                CGFloat(index) / CGFloat(samples.count - 1) * w
            }
            func yFor(altitude: Double) -> CGFloat {
                let clamped = max(minY, min(maxY, altitude))
                return h - CGFloat((clamped - minY) / (maxY - minY)) * h
            }

            // 30° imaging floor dashed hairline
            let y30 = yFor(altitude: 30)
            var floorPath = Path()
            floorPath.move(to: CGPoint(x: 0, y: y30))
            floorPath.addLine(to: CGPoint(x: w, y: y30))
            context.stroke(
                floorPath,
                with: .color(AstroTheme.gridline(nightVision: nightVision)),
                style: StrokeStyle(lineWidth: 0.6, dash: [2, 2])
            )

            // Horizon baseline
            var basePath = Path()
            basePath.move(to: CGPoint(x: 0, y: h - 0.5))
            basePath.addLine(to: CGPoint(x: w, y: h - 0.5))
            context.stroke(basePath, with: .color(AstroTheme.gridline(nightVision: nightVision)), lineWidth: 0.6)

            // Target altitude arc
            var arc = Path()
            for (idx, sample) in samples.enumerated() {
                let pt = CGPoint(x: xFor(index: idx), y: yFor(altitude: sample.altitude))
                if idx == 0 {
                    arc.move(to: pt)
                } else {
                    arc.addLine(to: pt)
                }
            }
            context.stroke(
                arc,
                with: nightVision
                    ? .color(AstroTheme.redPrimary)
                    : .linearGradient(
                        Gradient(colors: [AstroTheme.instrumentSlate, AstroTheme.instrumentCyan, AstroTheme.instrumentIce]),
                        startPoint: CGPoint(x: 0, y: h),
                        endPoint: CGPoint(x: w, y: 0)
                    ),
                style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
            )

            // Current UTC dot
            if let closestIdx = samples.indices.min(by: {
                abs(samples[$0].date.timeIntervalSince(referenceDate)) < abs(samples[$1].date.timeIntervalSince(referenceDate))
            }), let firstDate = samples.first?.date, let lastDate = samples.last?.date,
               referenceDate >= firstDate && referenceDate <= lastDate {
                let cx = xFor(index: closestIdx)
                let cy = yFor(altitude: samples[closestIdx].altitude)
                let dot = Path(ellipseIn: CGRect(x: cx - 2.5, y: cy - 2.5, width: 5, height: 5))
                context.fill(dot, with: .color(AstroTheme.primaryText(nightVision: nightVision)))
            }
        }
        .frame(width: 68, height: 26)
        .accessibilityHidden(true)
    }
}
