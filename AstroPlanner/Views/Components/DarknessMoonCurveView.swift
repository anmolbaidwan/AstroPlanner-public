import Charts
import SwiftUI

/// Plots Sun altitude (marking Civil -6°, Nautical -12°, Astronomical -18° twilight)
/// and Moon altitude across tonight's window, explicitly calling out moonless dark hours.
struct DarknessMoonCurveView: View {
    let twilight: TwilightSchedule
    let moon: MoonInfo
    let sunSamples: [AltitudeSample]
    let moonSamples: [AltitudeSample]
    let moonlessDarkHours: Double
    let referenceDate: Date
    let nightVision: Bool
    var timeZone: TimeZone = .current

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("DARKNESS & MOON")
                    .font(.caption2.weight(.semibold))
                    .tracking(1.0)
                    .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
                Spacer()
                Text(String(format: "%.1fh moonless", moonlessDarkHours))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.accent(nightVision: nightVision))
            }

            Chart {
                // Astronomical darkness markers (-18°): pure black background in Red Night Mode
                if let astro = twilight.astronomicalNight {
                    if !nightVision {
                        RectangleMark(
                            xStart: .value("Astro Start", astro.start),
                            xEnd: .value("Astro End", astro.end),
                            yStart: .value("Min", -75),
                            yEnd: .value("Max", 80)
                        )
                        .foregroundStyle(AstroTheme.vignetteSlateIndigo.opacity(0.28))
                    } else {
                        RuleMark(x: .value("Astro Start", astro.start))
                            .lineStyle(StrokeStyle(lineWidth: 0.6, dash: [3, 4]))
                            .foregroundStyle(AstroTheme.redGridline)
                        RuleMark(x: .value("Astro End", astro.end))
                            .lineStyle(StrokeStyle(lineWidth: 0.6, dash: [3, 4]))
                            .foregroundStyle(AstroTheme.redGridline)
                    }
                }

                // Horizon & Twilight reference lines
                RuleMark(y: .value("Horizon", 0))
                    .lineStyle(StrokeStyle(lineWidth: 0.8))
                    .foregroundStyle(AstroTheme.gridline(nightVision: nightVision))

                RuleMark(y: .value("Civil", -6))
                    .lineStyle(StrokeStyle(lineWidth: 0.5, dash: [3, 4]))
                    .foregroundStyle(AstroTheme.gridline(nightVision: nightVision))

                RuleMark(y: .value("Nautical", -12))
                    .lineStyle(StrokeStyle(lineWidth: 0.5, dash: [3, 4]))
                    .foregroundStyle(AstroTheme.gridline(nightVision: nightVision))

                RuleMark(y: .value("Astronomical", -18))
                    .lineStyle(StrokeStyle(lineWidth: 0.8, dash: [4, 3]))
                    .foregroundStyle(AstroTheme.accent(nightVision: nightVision).opacity(0.6))
                    .annotation(position: .bottom, alignment: .leading) {
                        Text("ASTRO −18°")
                            .font(.system(size: 9, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                    }

                // Sun altitude curve
                ForEach(sunSamples) { sample in
                    LineMark(
                        x: .value("Time", sample.date),
                        y: .value("Altitude", clamp(sample.altitude)),
                        series: .value("Body", "Sun")
                    )
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 1.75))
                    .foregroundStyle(AstroTheme.sunColor(nightVision: nightVision))
                }

                // Moon altitude curve
                ForEach(moonSamples) { sample in
                    LineMark(
                        x: .value("Time", sample.date),
                        y: .value("Altitude", clamp(sample.altitude)),
                        series: .value("Body", "Moon")
                    )
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2.0, dash: [5, 3]))
                    .foregroundStyle(AstroTheme.moonColor(nightVision: nightVision))
                }

                // Current time marker
                if twilight.nightWindow.contains(referenceDate) {
                    RuleMark(x: .value("Now", referenceDate))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nightVision).opacity(0.55))
                }
            }
            .chartYScale(domain: -70...75)
            .chartYAxis {
                AxisMarks(position: .leading, values: [-60, -18, 0, 30, 60]) { value in
                    AxisValueLabel {
                        if let deg = value.as(Int.self) {
                            Text("\(deg)°")
                                .font(.system(size: 9))
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .hour, count: 3)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.4))
                        .foregroundStyle(AstroTheme.hairline(nightVision: nightVision).opacity(0.5))
                    AxisValueLabel {
                        if let date = value.as(Date.self) {
                            Text(AstroTimeFormat.hour(date, timeZone: timeZone))
                                .font(.system(size: 9.5))
                                .monospacedDigit()
                                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
                        }
                    }
                }
            }
            .frame(height: 158)

            // Legend + exact 12-hour AM/PM twilight timestamps
            HStack(spacing: 14) {
                legendLine(color: AstroTheme.sunColor(nightVision: nightVision), dashed: false, label: "Sun")
                legendLine(color: AstroTheme.moonColor(nightVision: nightVision), dashed: true, label: "Moon \(moon.illuminationPercent)%")
                Spacer()
                Text(moon.phaseName)
                    .font(.caption2)
                    .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
            }

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3),
                alignment: .leading,
                spacing: 10
            ) {
                milestone("SUNSET", twilight.sunset)
                milestone("CIVIL", twilight.civilDusk)
                milestone("NAUTICAL", twilight.nauticalDusk)
                milestone("ASTRO DARK", twilight.astronomicalDusk)
                milestone("ASTRO DAWN", twilight.astronomicalDawn)
                milestone("SUNRISE", twilight.sunrise)
            }
            .padding(.top, 2)
        }
    }

    private func clamp(_ value: Double) -> Double {
        max(-70, min(75, value))
    }

    private func legendLine(color: Color, dashed: Bool, label: String) -> some View {
        HStack(spacing: 6) {
            Rectangle()
                .fill(color)
                .frame(width: 14, height: dashed ? 1.5 : 2)
            Text(label)
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
        }
    }

    private func milestone(_ code: String, _ date: Date?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(code)
                .font(.system(size: 8.5, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nightVision))
            Text(date.map { AstroTimeFormat.time($0, timeZone: timeZone) } ?? "—")
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(AstroTheme.primaryText(nightVision: nightVision))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
