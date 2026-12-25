import Foundation

nonisolated enum NightScorer {
    /// Canonical scoring breakdown for an imaging darkness window, shared identically by
    /// Tonight's Hero card (`evaluate`) and 7-Day / 14-Day forecasts (`buildDailyNights`).
    struct NightScoreBreakdown: Equatable, Sendable {
        let totalScore: Int
        let tier: SkyConditionTier
        let averageCloudCover: Double
        let averageSeeing: Double?
        let averageTransparency: Double?
        let averageWindKph: Double
        let peakWindKph: Double
        let minDewSpreadC: Double
        let averageHumidity: Double
        let averageVisibilityKm: Double
        let maxPrecipChance: Double
        let cloudScore: Int
        let seeingScore: Int
        let transparencyScore: Int
        let windScore: Int
        let moonScore: Int
        let peakTime: Date?
        let peakScore: Int?
    }

    /// Canonical 0–100 sub-score breakdown for a single hourly sample.
    /// Nightly ratings (`scoreDarkWindow`) are the arithmetic mean of these hourly breakdowns.
    struct HourScoreBreakdown: Equatable, Sendable {
        let score: Int
        let cloudScore: Int
        let seeingScore: Int
        let transparencyScore: Int
        let windScore: Int
        let moonScore: Int

        static let zero = HourScoreBreakdown(
            score: 0,
            cloudScore: 0,
            seeingScore: 0,
            transparencyScore: 0,
            windScore: 0,
            moonScore: 0
        )
    }

    /// Evaluates lunar illumination (0...1) at the midpoint of `twilight.effectiveImagingWindow`
    /// so Hourly, Tonight's Hero, and 7-Day / 14-Day scores agree regardless of when the app is opened.
    static func darkWindowMoonIllumination(
        for twilight: TwilightSchedule,
        fallback: Double
    ) -> Double {
        guard let darkWindow = twilight.effectiveImagingWindow else { return fallback }
        let midpoint = darkWindow.start.addingTimeInterval(darkWindow.duration / 2.0)
        let moonEq = AstronomyEngine.moonEquatorialCoordinate(for: midpoint)
        let sunEq = AstronomyEngine.sunEquatorialCoordinate(for: midpoint)
        let elongationDeg = AstronomyEngine.angularSeparationDegrees(between: moonEq, and: sunEq)
        return max(0.0, min(1.0, (1.0 - cos(AstronomyEngine.degToRad(elongationDeg))) / 2.0))
    }

    /// Selects hourly samples falling inside `twilight.effectiveImagingWindow`, strictly
    /// gated by solar altitude when coordinates are provided. Allows the closest sample
    /// within 1 hour of the midpoint if a short high-latitude window contains no exact tick.
    static func darkWindowPoints(
        from hourly: [HourlyWeatherPoint],
        twilight: TwilightSchedule,
        latitudeDegrees: Double? = nil,
        longitudeDegrees: Double? = nil
    ) -> [HourlyWeatherPoint] {
        guard let darkWindow = twilight.effectiveImagingWindow else { return [] }
        let rawDarkPoints = hourly.filter { pt in
            guard pt.date >= darkWindow.start && pt.date <= darkWindow.end else { return false }
            if let lat = latitudeDegrees, let lon = longitudeDegrees {
                let sunAlt = AstronomyEngine.sunPosition(
                    for: pt.date,
                    latitudeDegrees: lat,
                    longitudeDegrees: lon
                ).altitude
                return twilight.isImagingDark(sunAltitudeDegrees: sunAlt)
            }
            return true
        }
        if !rawDarkPoints.isEmpty {
            return rawDarkPoints
        }
        let midpoint = darkWindow.start.addingTimeInterval(darkWindow.duration / 2.0)
        if let closest = hourly.min(by: { abs($0.date.timeIntervalSince(midpoint)) < abs($1.date.timeIntervalSince(midpoint)) }),
           abs(closest.date.timeIntervalSince(midpoint)) <= 3600 {
            return [closest]
        }
        return []
    }

    /// Estimates seeing index (1...5) from atmospheric wind stability and cloud cover
    /// when 7Timer! ASTRO forecasts are unavailable (e.g., extended days 4–14 or outages).
    static func estimatedSeeingIndex(avgWindKph: Double, avgCloudPercent: Double) -> Int {
        if avgCloudPercent >= 75 { return 1 }
        switch avgWindKph {
        case ..<8: return avgCloudPercent < 25 ? 5 : 4
        case 8..<15: return 4
        case 15..<22: return 3
        case 22..<30: return 2
        default: return 1
        }
    }

    /// Single canonical 0–100 Astrophotography scorer for a night's dark-window hourly samples.
    /// Computes each hour with `scoreHourBreakdown` and averages the hourly scores and sub-scores
    /// across the darkness window so Hero, Hourly, 7-Day, and 14-Day stay strictly consistent.
    static func scoreDarkWindow(
        points: [HourlyWeatherPoint],
        twilight: TwilightSchedule,
        moonIllumination: Double,
        isMoonAboveHorizonFallback: Bool = false,
        latitudeDegrees: Double? = nil,
        longitudeDegrees: Double? = nil
    ) -> NightScoreBreakdown {
        let avgClouds = average(points.map(\.cloudCoverTotal), fallback: 50)
        let avgWind = average(points.map(\.windSpeedKph), fallback: 10)
        let peakWind = points.map(\.windSpeedKph).max() ?? avgWind
        let minDewSpread = points.map(\.dewSpreadC).min() ?? 4
        let avgHumidity = average(points.map(\.relativeHumidity), fallback: 50)
        let avgVisibilityKm = average(points.map(\.visibilityKm), fallback: 15)
        let maxPrecipChance = points.map(\.precipitationProbability).max() ?? 0

        let seeingValues = points.compactMap(\.seeingIndex).map(Double.init)
        let avgSeeing = seeingValues.isEmpty ? nil : seeingValues.reduce(0, +) / Double(seeingValues.count)

        let transpValues = points.compactMap(\.transparencyIndex).map(Double.init)
        let avgTransparency = transpValues.isEmpty ? nil : transpValues.reduce(0, +) / Double(transpValues.count)

        // Score using the window's effective darkness phase so short high-latitude fallback windows
        // whose closest midpoint tick lies just outside -12° remain scored as `.nautical`.
        let windowSolarPhase: SolarDarknessPhase = twilight.usesNauticalFallback ? .nautical : .astronomical
        var scoredEntries: [(date: Date, breakdown: HourScoreBreakdown)] = []
        scoredEntries.reserveCapacity(points.count)

        for pt in points {
            let isMoonUp: Bool
            if let lat = latitudeDegrees, let lon = longitudeDegrees {
                isMoonUp = AstronomyEngine.moonPosition(
                    for: pt.date,
                    latitudeDegrees: lat,
                    longitudeDegrees: lon
                ).altitude > 0
            } else {
                isMoonUp = isMoonAboveHorizonFallback
            }
            let hourBreakdown = scoreHourBreakdown(
                pt,
                moonIllumination: moonIllumination,
                isMoonAboveHorizon: isMoonUp,
                solarPhase: windowSolarPhase,
                allowsNauticalFallback: twilight.usesNauticalFallback
            )
            scoredEntries.append((pt.date, hourBreakdown))
        }

        let count = Double(scoredEntries.count)
        let totalScore: Int
        let cloudScore: Int
        let seeingScore: Int
        let transparencyScore: Int
        let windScore: Int
        let moonScore: Int

        if count > 0 {
            totalScore = clampScore(scoredEntries.reduce(0.0) { $0 + Double($1.breakdown.score) } / count)
            cloudScore = clampScore(scoredEntries.reduce(0.0) { $0 + Double($1.breakdown.cloudScore) } / count)
            seeingScore = clampScore(scoredEntries.reduce(0.0) { $0 + Double($1.breakdown.seeingScore) } / count)
            transparencyScore = clampScore(scoredEntries.reduce(0.0) { $0 + Double($1.breakdown.transparencyScore) } / count)
            windScore = clampScore(scoredEntries.reduce(0.0) { $0 + Double($1.breakdown.windScore) } / count)
            moonScore = clampScore(scoredEntries.reduce(0.0) { $0 + Double($1.breakdown.moonScore) } / count)
        } else {
            totalScore = 0
            cloudScore = 0
            seeingScore = 0
            transparencyScore = 0
            windScore = 0
            moonScore = 0
        }

        let peakEntry = scoredEntries.max { a, b in
            if a.breakdown.score != b.breakdown.score { return a.breakdown.score < b.breakdown.score }
            return a.date > b.date
        }

        return NightScoreBreakdown(
            totalScore: totalScore,
            tier: SkyConditionTier.from(score: totalScore),
            averageCloudCover: avgClouds,
            averageSeeing: avgSeeing,
            averageTransparency: avgTransparency,
            averageWindKph: avgWind,
            peakWindKph: peakWind,
            minDewSpreadC: minDewSpread,
            averageHumidity: avgHumidity,
            averageVisibilityKm: avgVisibilityKm,
            maxPrecipChance: maxPrecipChance,
            cloudScore: cloudScore,
            seeingScore: seeingScore,
            transparencyScore: transparencyScore,
            windScore: windScore,
            moonScore: moonScore,
            peakTime: peakEntry?.date,
            peakScore: peakEntry?.breakdown.score
        )
    }

    /// Scores tonight 0–100 strictly over Astronomical Darkness (Sun < -18°), falling back
    /// gracefully to Nautical Twilight (Sun < -12°) only on high-latitude summer nights where
    /// the Sun never reaches -18°. Never selects daylight or sunrise hours for Best Window or Peak Time.
    static func evaluate(
        twilight: TwilightSchedule,
        moon: MoonInfo,
        weather: WeatherForecast,
        moonlessDarkHours: Double,
        latitudeDegrees: Double? = nil,
        longitudeDegrees: Double? = nil
    ) -> NightConditionsSummary {
        let darkWindow = twilight.effectiveImagingWindow
        let activePoints = darkWindowPoints(
            from: weather.hourly,
            twilight: twilight,
            latitudeDegrees: latitudeDegrees,
            longitudeDegrees: longitudeDegrees
        )

        guard let darkWindow, !activePoints.isEmpty else {
            let emptyFactors: [NightConditionsSummary.FactorScore] = [
                .init(id: "cloud", title: "CLOUD", score: 0, displayValue: "—"),
                .init(id: "seeing", title: "SEEING", score: 0, displayValue: "—"),
                .init(id: "transp", title: "TRANSP", score: 0, displayValue: "—"),
                .init(id: "wind", title: "WIND", score: 0, displayValue: "—"),
                .init(id: "moon", title: "MOON", score: 0, displayValue: "\(moon.illuminationPercent)%")
            ]
            return NightConditionsSummary(
                score: 0,
                rationale: "No astronomical or nautical darkness tonight at this latitude.",
                bestWindow: nil,
                peakTime: nil,
                peakScore: nil,
                usesNauticalFallback: false,
                darknessModeLabel: twilight.darknessModeLabel,
                averageCloudCover: 100,
                averageSeeing: nil,
                averageTransparency: nil,
                averageWindKph: 0,
                peakWindKph: 0,
                minDewSpreadC: 5,
                averageHumidity: 50,
                averageVisibilityKm: 15,
                moonlessDarkHours: 0,
                factorScores: emptyFactors
            )
        }

        // Evaluate lunar illumination at the dark-window midpoint so Hero matches Hourly and
        // 7-Day / 14-Day identically regardless of what time of day the user opens the app.
        let scoringMoonIllumination: Double
        if latitudeDegrees != nil, longitudeDegrees != nil {
            scoringMoonIllumination = darkWindowMoonIllumination(for: twilight, fallback: moon.illumination)
        } else {
            scoringMoonIllumination = moon.illumination
        }

        let breakdown = scoreDarkWindow(
            points: activePoints,
            twilight: twilight,
            moonIllumination: scoringMoonIllumination,
            isMoonAboveHorizonFallback: moon.isAboveHorizon,
            latitudeDegrees: latitudeDegrees,
            longitudeDegrees: longitudeDegrees
        )

        let bestWindow = findBestWindow(in: activePoints, clampedTo: darkWindow)

        let rationale = buildRationale(
            tier: breakdown.tier,
            avgClouds: breakdown.averageCloudCover,
            avgSeeing: breakdown.averageSeeing,
            peakWind: breakdown.peakWindKph,
            maxPrecipChance: breakdown.maxPrecipChance,
            minDewSpread: breakdown.minDewSpreadC,
            moonIllumination: scoringMoonIllumination,
            moonlessDarkHours: moonlessDarkHours,
            darkHours: twilight.effectiveDarknessHours,
            usesNauticalFallback: twilight.usesNauticalFallback
        )

        let factors: [NightConditionsSummary.FactorScore] = [
            .init(id: "cloud", title: "CLOUD", score: breakdown.cloudScore, displayValue: "\(Int(breakdown.averageCloudCover.rounded()))%"),
            .init(id: "seeing", title: "SEEING", score: breakdown.seeingScore, displayValue: breakdown.averageSeeing.map { String(format: "%.1f/5", $0) } ?? "—"),
            .init(id: "transp", title: "TRANSP", score: breakdown.transparencyScore, displayValue: breakdown.averageTransparency.map { String(format: "%.1f/5", $0) } ?? String(format: "%.0f km", breakdown.averageVisibilityKm)),
            .init(id: "wind", title: "WIND", score: breakdown.windScore, displayValue: "\(Int(breakdown.averageWindKph.rounded()))"),
            .init(id: "moon", title: "MOON", score: breakdown.moonScore, displayValue: "\(moon.illuminationPercent)%")
        ]

        return NightConditionsSummary(
            score: breakdown.totalScore,
            rationale: rationale,
            bestWindow: bestWindow,
            peakTime: breakdown.peakTime,
            peakScore: breakdown.peakScore,
            usesNauticalFallback: twilight.usesNauticalFallback,
            darknessModeLabel: twilight.darknessModeLabel,
            averageCloudCover: breakdown.averageCloudCover,
            averageSeeing: breakdown.averageSeeing,
            averageTransparency: breakdown.averageTransparency,
            averageWindKph: breakdown.averageWindKph,
            peakWindKph: breakdown.peakWindKph,
            minDewSpreadC: breakdown.minDewSpreadC,
            averageHumidity: breakdown.averageHumidity,
            averageVisibilityKm: breakdown.averageVisibilityKm,
            moonlessDarkHours: moonlessDarkHours,
            factorScores: factors
        )
    }

    /// Computes a full 0–100 Astrophotography score breakdown for an individual hour.
    /// Serves as the single source of truth shared by Hourly bars, Tonight's Hero, and 7/14-Day forecasts.
    static func scoreHourBreakdown(
        _ point: HourlyWeatherPoint,
        moonIllumination: Double,
        isMoonAboveHorizon: Bool,
        solarPhase: SolarDarknessPhase,
        allowsNauticalFallback: Bool = false
    ) -> HourScoreBreakdown {
        if solarPhase == .daylight {
            return .zero
        }

        let weightedClouds = max(
            point.cloudCoverTotal,
            point.cloudCoverLow * 0.6 + point.cloudCoverMid * 0.3 + point.cloudCoverHigh * 0.1
        )
        let cloudScore = clampScore(100.0 - weightedClouds * 1.15)

        let effectiveSeeing: Double = point.seeingIndex.map(Double.init)
            ?? Double(estimatedSeeingIndex(avgWindKph: point.windSpeedKph, avgCloudPercent: point.cloudCoverTotal))
        let seeingScore = clampScore((effectiveSeeing - 1.0) / 4.0 * 100.0)

        let visibilityTransp = min(100.0, point.visibilityKm / 22.0 * 100.0)
        let transparencyScore = clampScore(
            point.transparencyIndex.map { ((Double($0) - 1.0) / 4.0 * 100.0) * 0.7 + visibilityTransp * 0.3 } ?? visibilityTransp
        )

        let windScore = clampScore(100.0 - max(0.0, point.windSpeedKph - 8.0) * 3.0)
        let moonScore = isMoonAboveHorizon
            ? clampScore((1.0 - moonIllumination * 0.85) * 100.0)
            : 100

        // Weights: Cloud 46%, Seeing 10%, Transparency 16%, Moon 16%, Wind 12%
        var composite = Double(cloudScore) * 0.46
            + Double(seeingScore) * 0.10
            + Double(transparencyScore) * 0.16
            + Double(moonScore) * 0.16
            + Double(windScore) * 0.12

        // Apply a smooth cloud ceiling above 25% cloud cover so there are no abrupt step-cliffs
        // and split clear nights realistically outscore uniformly cloudy nights (~55%+ clouds).
        composite = min(composite, cloudCeiling(for: weightedClouds))

        if point.precipitationProbability >= 35 {
            composite -= min(25.0, (point.precipitationProbability - 25.0) * 0.45)
        }
        if point.dewSpreadC <= 1.5 {
            composite -= 5.0
        }

        switch solarPhase {
        case .astronomical:
            break
        case .nautical:
            composite -= allowsNauticalFallback ? 6.0 : 22.0
        case .civil:
            composite = min(composite * 0.35, 18.0)
        case .daylight:
            return .zero
        }

        return HourScoreBreakdown(
            score: clampScore(composite),
            cloudScore: cloudScore,
            seeingScore: seeingScore,
            transparencyScore: transparencyScore,
            windScore: windScore,
            moonScore: moonScore
        )
    }

    /// Computes a 0–100 Astrophotography Score for an individual hour, strictly penalizing
    /// daylight and twilight hours so they can never be mistaken for prime imaging hours.
    static func scoreHour(
        _ point: HourlyWeatherPoint,
        moonIllumination: Double,
        isMoonAboveHorizon: Bool,
        solarPhase: SolarDarknessPhase,
        allowsNauticalFallback: Bool = false
    ) -> Int {
        scoreHourBreakdown(
            point,
            moonIllumination: moonIllumination,
            isMoonAboveHorizon: isMoonAboveHorizon,
            solarPhase: solarPhase,
            allowsNauticalFallback: allowsNauticalFallback
        ).score
    }

    /// Backwards-compatible overload using boolean astronomical darkness flag.
    static func scoreHour(
        _ point: HourlyWeatherPoint,
        moonIllumination: Double,
        isMoonAboveHorizon: Bool,
        isAstronomicalDark: Bool
    ) -> Int {
        scoreHour(
            point,
            moonIllumination: moonIllumination,
            isMoonAboveHorizon: isMoonAboveHorizon,
            solarPhase: isAstronomicalDark ? .astronomical : .nautical,
            allowsNauticalFallback: false
        )
    }

    /// Convenience per-hour astro scorer computing true solar altitude and Moon altitude at the observer's coordinates.
    static func scoreHour(
        _ point: HourlyWeatherPoint,
        twilight: TwilightSchedule,
        moonIllumination: Double,
        latitudeDegrees: Double,
        longitudeDegrees: Double
    ) -> Int {
        let sunAlt = AstronomyEngine.sunPosition(
            for: point.date,
            latitudeDegrees: latitudeDegrees,
            longitudeDegrees: longitudeDegrees
        ).altitude
        let phase = SolarDarknessPhase.from(sunAltitudeDegrees: sunAlt)
        let moonAlt = AstronomyEngine.moonPosition(
            for: point.date,
            latitudeDegrees: latitudeDegrees,
            longitudeDegrees: longitudeDegrees
        ).altitude
        return scoreHour(
            point,
            moonIllumination: moonIllumination,
            isMoonAboveHorizon: moonAlt > 0,
            solarPhase: phase,
            allowsNauticalFallback: twilight.usesNauticalFallback
        )
    }

    private static func findBestWindow(
        in points: [HourlyWeatherPoint],
        clampedTo darkWindow: DateInterval
    ) -> DateInterval? {
        guard !points.isEmpty else { return nil }
        let sorted = points.sorted { $0.date < $1.date }

        var bestStart: Int?
        var bestLen = 0
        var currentStart: Int?
        var currentLen = 0

        for (index, pt) in sorted.enumerated() {
            if pt.cloudCoverTotal <= 35 && pt.precipitationProbability < 25 {
                if currentStart == nil { currentStart = index }
                currentLen += 1
                if currentLen > bestLen {
                    bestLen = currentLen
                    bestStart = currentStart
                }
            } else {
                currentStart = nil
                currentLen = 0
            }
        }

        if let startIdx = bestStart, bestLen >= 1 {
            let start = max(darkWindow.start, sorted[startIdx].date)
            let rawEnd = sorted[startIdx + bestLen - 1].date.addingTimeInterval(3600)
            let end = min(darkWindow.end, rawEnd)
            if end > start {
                return DateInterval(start: start, end: end)
            }
        }

        guard let clearest = sorted.min(by: { $0.cloudCoverTotal < $1.cloudCoverTotal }),
              clearest.cloudCoverTotal <= 65 else {
            return nil
        }
        let start = max(darkWindow.start, clearest.date)
        let end = min(darkWindow.end, start.addingTimeInterval(3600))
        return end > start ? DateInterval(start: start, end: end) : nil
    }

    private static func buildRationale(
        tier: SkyConditionTier,
        avgClouds: Double,
        avgSeeing: Double?,
        peakWind: Double,
        maxPrecipChance: Double,
        minDewSpread: Double,
        moonIllumination: Double,
        moonlessDarkHours: Double,
        darkHours: Double,
        usesNauticalFallback: Bool
    ) -> String {
        var flags: [String] = []
        if usesNauticalFallback { flags.append("nautical darkness (−12°)") }
        if avgClouds >= 60 { flags.append("high cloud cover") }
        else if avgClouds >= 30 { flags.append("intermittent cloud") }
        if maxPrecipChance >= 35 { flags.append("rain risk") }
        if let s = avgSeeing, s < 2.6 { flags.append("poor seeing") }
        if peakWind >= 24 { flags.append("gusty winds") }
        if minDewSpread <= 2.0 { flags.append("dew risk ≤2°C") }
        if moonIllumination > 0.65 && moonlessDarkHours < darkHours * 0.35 {
            flags.append("bright moon")
        }

        if flags.isEmpty {
            return (tier == .excellent || tier == .good)
                ? "Clear, steady air with favorable astronomical darkness."
                : "Usable conditions across primary darkness window."
        }
        return flags.prefix(3).joined(separator: " · ").capitalizedFirst
    }

    private static func average(_ values: [Double], fallback: Double) -> Double {
        guard !values.isEmpty else { return fallback }
        return values.reduce(0, +) / Double(values.count)
    }

    /// Smooth, monotonic ceiling capping composite score as cloud cover rises above 25%.
    /// Eliminates abrupt 60%/80% step-cliffs and ensures split clear nights realistically
    /// outscore uniformly cloudy (~55%+) nights under hourly averaging.
    private static func cloudCeiling(for cloudPercent: Double) -> Double {
        let c = max(0.0, min(100.0, cloudPercent))
        switch c {
        case ..<25.0:
            return 100.0
        case ..<40.0:
            return interpolate(c, from: (25.0, 100.0), to: (40.0, 76.0))
        case ..<55.0:
            return interpolate(c, from: (40.0, 76.0), to: (55.0, 45.0))
        case ..<70.0:
            return interpolate(c, from: (55.0, 45.0), to: (70.0, 26.0))
        case ..<85.0:
            return interpolate(c, from: (70.0, 26.0), to: (85.0, 15.0))
        default:
            return interpolate(c, from: (85.0, 15.0), to: (100.0, 10.0))
        }
    }

    private static func interpolate(
        _ x: Double,
        from a: (Double, Double),
        to b: (Double, Double)
    ) -> Double {
        let span = b.0 - a.0
        guard span > 0 else { return b.1 }
        let t = max(0.0, min(1.0, (x - a.0) / span))
        return a.1 + (b.1 - a.1) * t
    }

    private static func clampScore(_ value: Double) -> Int {
        Int(max(0, min(100, value)).rounded())
    }
}

private extension String {
    nonisolated var capitalizedFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}
