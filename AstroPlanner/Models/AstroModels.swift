import Foundation

nonisolated extension Double {
    /// Safely rounds a floating-point value to `Int`, returning `fallback` when non-finite
    /// and clamping to `Int` bounds so `NaN`, `±Infinity`, or overflow never trap.
    func safeRoundedInt(
        fallback: Int = 0,
        rule: FloatingPointRoundingRule = .toNearestOrAwayFromZero
    ) -> Int {
        guard isFinite else { return fallback }
        let value = rounded(rule)
        if value >= Double(Int.max) { return Int.max }
        if value <= Double(Int.min) { return Int.min }
        return Int(value)
    }

    /// Safely truncates a floating-point value toward zero to `Int`, returning `fallback` when non-finite.
    func safeInt(fallback: Int = 0) -> Int {
        safeRoundedInt(fallback: fallback, rule: .towardZero)
    }
}

nonisolated struct HorizontalCoordinate: Equatable, Sendable {
    let altitude: Double
    let azimuth: Double

    var compassDirection: String {
        guard azimuth.isFinite else { return "N" }
        let directions = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE",
                          "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
        let normalized = (azimuth.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        let index = (((normalized + 11.25) / 22.5).safeInt() % 16 + 16) % 16
        return directions[index]
    }
}

nonisolated struct EquatorialCoordinate: Equatable, Sendable {
    let rightAscensionHours: Double
    let declinationDegrees: Double

    var formattedRA: String {
        let totalSeconds = (rightAscensionHours * 3600).safeRoundedInt()
        let wrapped = ((totalSeconds % 86_400) + 86_400) % 86_400
        let h = (wrapped / 3600) % 24
        let m = (wrapped % 3600) / 60
        return String(format: "%02dh %02dm", h, m)
    }

    var formattedDec: String {
        let safeDec = declinationDegrees.isFinite ? declinationDegrees : 0
        let sign = safeDec >= 0 ? "+" : "−"
        let absDeg = abs(safeDec)
        let d = absDeg.safeInt()
        let m = ((absDeg - Double(d)) * 60).safeRoundedInt()
        return String(format: "%@%02d° %02d′", sign, d, m)
    }
}

/// Solar depression classification for gating astrophotography scoring and chart shading.
nonisolated enum SolarDarknessPhase: String, Equatable, Codable, Sendable {
    case astronomical = "Astro Dark"
    case nautical = "Nautical Twilight"
    case civil = "Civil Twilight"
    case daylight = "Daylight"

    var shortLabel: String {
        switch self {
        case .astronomical: "Astro Dark"
        case .nautical: "Nautical"
        case .civil: "Twilight"
        case .daylight: "Daylight"
        }
    }

    static func from(sunAltitudeDegrees altitude: Double) -> SolarDarknessPhase {
        if altitude < -18.0 { return .astronomical }
        if altitude < -12.0 { return .nautical }
        if altitude < -6.0 { return .civil }
        return .daylight
    }
}

nonisolated struct TwilightSchedule: Equatable, Sendable {
    let sunset: Date?
    let civilDusk: Date?
    let nauticalDusk: Date?
    let astronomicalDusk: Date?
    let astronomicalDawn: Date?
    let nauticalDawn: Date?
    let civilDawn: Date?
    let sunrise: Date?

    let nightWindow: DateInterval

    /// True when the Sun stays below -18° for the entire 24h polar winter window.
    let isPolarAstronomicalNight: Bool
    /// True when the Sun stays below -12° (but not -18°) across the night window.
    let isPolarNauticalNight: Bool

    init(
        sunset: Date?,
        civilDusk: Date?,
        nauticalDusk: Date?,
        astronomicalDusk: Date?,
        astronomicalDawn: Date?,
        nauticalDawn: Date?,
        civilDawn: Date?,
        sunrise: Date?,
        nightWindow: DateInterval,
        isPolarAstronomicalNight: Bool = false,
        isPolarNauticalNight: Bool = false
    ) {
        self.sunset = sunset
        self.civilDusk = civilDusk
        self.nauticalDusk = nauticalDusk
        self.astronomicalDusk = astronomicalDusk
        self.astronomicalDawn = astronomicalDawn
        self.nauticalDawn = nauticalDawn
        self.civilDawn = civilDawn
        self.sunrise = sunrise
        self.nightWindow = nightWindow
        self.isPolarAstronomicalNight = isPolarAstronomicalNight
        self.isPolarNauticalNight = isPolarNauticalNight
    }

    /// Strict Astronomical Darkness interval (Sun below -18°).
    var astronomicalNight: DateInterval? {
        if let start = astronomicalDusk, let end = astronomicalDawn, end > start {
            return DateInterval(start: start, end: end)
        }
        if isPolarAstronomicalNight {
            return nightWindow
        }
        return nil
    }

    /// Nautical Darkness interval (Sun below -12°), used as high-latitude summer fallback.
    var nauticalNight: DateInterval? {
        if let start = nauticalDusk, let end = nauticalDawn, end > start {
            return DateInterval(start: start, end: end)
        }
        if isPolarNauticalNight || isPolarAstronomicalNight {
            return nightWindow
        }
        return nil
    }

    /// Primary imaging darkness interval: Astronomical Darkness (<-18°), falling back gracefully
    /// to Nautical Twilight (<-12°) only on high-latitude summer nights where -18° is never reached.
    var effectiveImagingWindow: DateInterval? {
        astronomicalNight ?? nauticalNight
    }

    /// True when the Sun never reaches -18° tonight and we fell back to Nautical Twilight (<-12°).
    var usesNauticalFallback: Bool {
        astronomicalNight == nil && nauticalNight != nil
    }

    /// Solar altitude threshold (°) considered dark for tonight's imaging calculations.
    var darknessThresholdDegrees: Double {
        usesNauticalFallback ? -12.0 : -18.0
    }

    var darknessModeLabel: String {
        if astronomicalNight != nil {
            return "Astro Dark (−18°)"
        }
        if nauticalNight != nil {
            return "Nautical Dark (−12°)"
        }
        return "No Astro Darkness"
    }

    var effectiveDarknessHours: Double {
        (effectiveImagingWindow?.duration ?? 0) / 3600.0
    }

    /// Strict active astro-night start anchor: evening Astronomical Dusk (-18°),
    /// falling back to Nautical Dusk (-12°), then sunset / nightWindow start.
    var activeNightStart: Date {
        astronomicalDusk ?? nauticalDusk ?? sunset ?? nightWindow.start
    }

    /// Strict active astro-night end anchor: following morning's Astronomical Dawn (-18°),
    /// falling back to Nautical Dawn (-12°), then sunrise / nightWindow end.
    var activeNightEnd: Date {
        let candidate = astronomicalDawn ?? nauticalDawn ?? sunrise ?? nightWindow.end
        return candidate > activeNightStart ? candidate : nightWindow.end
    }

    /// Active astronomical night interval used for rollover detection (`now >= activeNightEnd` rolls forward).
    var activeNightInterval: DateInterval {
        let start = activeNightStart
        let end = max(start, activeNightEnd)
        return DateInterval(start: start, end: end)
    }

    /// Returns true if a given solar altitude qualifies as imaging darkness for this night.
    func isImagingDark(sunAltitudeDegrees altitude: Double) -> Bool {
        if astronomicalNight != nil {
            return altitude < -18.0
        }
        if nauticalNight != nil {
            return altitude < -12.0
        }
        return false
    }
}

/// Active astronomical night context anchored strictly in the observing site's local timezone.
/// - While `referenceDate` is between evening dusk (`astroNightStartUTC`) and morning dawn (`astroNightEndUTC`),
///   `isInProgress` is `true` and this represents the current in-progress astro night.
/// - The instant `referenceDate >= astroNightEndUTC` (all morning/daytime hours after dawn),
///   the active night rolls forward immediately to today's upcoming evening dusk through tomorrow's morning dawn.
nonisolated struct AstroNightContext: Equatable, Sendable {
    /// Start of the evening calendar day (00:00 local time) on which this astro night begins.
    let eveningDay: Date
    let twilight: TwilightSchedule
    let astroNightStartUTC: Date
    let astroNightEndUTC: Date
    let isInProgress: Bool

    /// Clear user-facing label (e.g., `Tonight · In Progress until 6:08 AM` or `Tonight · Dec 22–23`).
    func statusLabel(timeZone: TimeZone) -> String {
        if isInProgress {
            return "Tonight · In Progress until \(AstroTimeFormat.time(astroNightEndUTC, timeZone: timeZone))"
        }
        return "Tonight · \(AstroTimeFormat.nightSpan(eveningDay: eveningDay, timeZone: timeZone))"
    }
}

nonisolated struct MoonInfo: Equatable, Sendable {
    let illumination: Double
    let ageDays: Double
    let phaseName: String
    let systemImage: String
    let coordinate: EquatorialCoordinate
    let currentPosition: HorizontalCoordinate
    let moonrise: Date?
    let moonset: Date?

    var illuminationPercent: Int {
        (illumination * 100).safeRoundedInt()
    }

    var isAboveHorizon: Bool {
        currentPosition.altitude > 0
    }

    /// True during the first half of the synodic month (New → Full, right limb lit in Northern Hemisphere).
    var isWaxing: Bool {
        ageDays < AstronomyEngine.synodicMonthDays / 2.0
    }
}

/// Single source of truth for 5-tier astrophotography quality rating mapped from 0–100 scores.
nonisolated enum SkyConditionTier: String, CaseIterable, Identifiable, Equatable, Codable, Sendable {
    case terrible = "Terrible"
    case poor = "Poor"
    case average = "Average"
    case good = "Good"
    case excellent = "Excellent"

    var id: String { rawValue }

    static func from(score: Int) -> SkyConditionTier {
        switch score {
        case 80...100: return .excellent
        case 60...79: return .good
        case 40...59: return .average
        case 20...39: return .poor
        default: return .terrible
        }
    }

    var rangeLabel: String {
        switch self {
        case .terrible: "0–19"
        case .poor: "20–39"
        case .average: "40–59"
        case .good: "60–79"
        case .excellent: "80–100"
        }
    }
}

nonisolated struct NightConditionsSummary: Equatable, Sendable {
    let score: Int
    let rationale: String
    let bestWindow: DateInterval?
    let peakTime: Date?
    let peakScore: Int?
    let usesNauticalFallback: Bool
    let darknessModeLabel: String
    let averageCloudCover: Double
    let averageSeeing: Double?
    let averageTransparency: Double?
    let averageWindKph: Double
    let peakWindKph: Double
    let minDewSpreadC: Double
    let averageHumidity: Double
    let averageVisibilityKm: Double
    let moonlessDarkHours: Double
    let factorScores: [FactorScore]

    var ratingTier: SkyConditionTier {
        SkyConditionTier.from(score: score)
    }

    struct FactorScore: Identifiable, Equatable, Sendable {
        let id: String
        let title: String
        let score: Int
        let displayValue: String
    }
}

nonisolated struct AltitudeSample: Identifiable, Equatable, Sendable {
    var id: Date { date }
    let date: Date
    let altitude: Double
    let azimuth: Double
}

nonisolated struct HourlyTimelineColumn: Identifiable, Equatable, Sendable {
    var id: Date { point.date }
    let point: HourlyWeatherPoint
    let hourLabel: String
    /// Subtle micro-tag such as `NOW` on the first rolling slot or `THU` when crossing midnight.
    let dayMarker: String?
    let solarPhase: SolarDarknessPhase
    let isImagingDark: Bool
    let hourScore: Int

    init(
        point: HourlyWeatherPoint,
        hourLabel: String,
        dayMarker: String? = nil,
        solarPhase: SolarDarknessPhase,
        isImagingDark: Bool,
        hourScore: Int
    ) {
        self.point = point
        self.hourLabel = hourLabel
        self.dayMarker = dayMarker
        self.solarPhase = solarPhase
        self.isImagingDark = isImagingDark
        self.hourScore = hourScore
    }
}

#if !os(tvOS)
nonisolated struct TonightSnapshot: Equatable, Sendable {
    let generatedAt: Date
    let location: ObservingLocation
    let twilight: TwilightSchedule
    let moon: MoonInfo
    let weather: WeatherForecast
    let summary: NightConditionsSummary
    let targetReports: [TargetNightReport]
    let topVisibleTargets: [TargetNightReport]
    let isTargetsCatalogReady: Bool
    let sunSamples: [AltitudeSample]
    let moonSamples: [AltitudeSample]
    let hourlyColumns: [HourlyTimelineColumn]
    let formattedBestWindow: String?
    let formattedPeakTime: String?
    let isUsingCachedWeather: Bool
    let astroNightStartUTC: Date
    let astroNightEndUTC: Date
    let isAstroNightInProgress: Bool
    let astroNightLabel: String
    let locationTimeZoneIdentifier: String?
    let localAurora: LocalAuroraVisibility
    let stormBanner: TonightStormBanner?

    /// Returns true once the represented astro night's morning dawn has passed,
    /// requiring an immediate rollover to the upcoming evening astro night.
    func isAstroNightExpired(at now: Date = Date()) -> Bool {
        now >= astroNightEndUTC
    }

    var displayTimeZone: TimeZone {
        if let id = locationTimeZoneIdentifier, let tz = TimeZone(identifier: id) {
            return tz
        }
        return location.localTimeZone
    }

    func withUpdatedSpaceWeather(
        weather: WeatherForecast,
        localAurora: LocalAuroraVisibility,
        stormBanner: TonightStormBanner?
    ) -> TonightSnapshot {
        TonightSnapshot(
            generatedAt: generatedAt,
            location: location,
            twilight: twilight,
            moon: moon,
            weather: weather,
            summary: summary,
            targetReports: targetReports,
            topVisibleTargets: topVisibleTargets,
            isTargetsCatalogReady: isTargetsCatalogReady,
            sunSamples: sunSamples,
            moonSamples: moonSamples,
            hourlyColumns: hourlyColumns,
            formattedBestWindow: formattedBestWindow,
            formattedPeakTime: formattedPeakTime,
            isUsingCachedWeather: isUsingCachedWeather,
            astroNightStartUTC: astroNightStartUTC,
            astroNightEndUTC: astroNightEndUTC,
            isAstroNightInProgress: isAstroNightInProgress,
            astroNightLabel: astroNightLabel,
            locationTimeZoneIdentifier: locationTimeZoneIdentifier,
            localAurora: localAurora,
            stormBanner: stormBanner
        )
    }
}
/// Single immutable presentation snapshot published to `@MainActor` in one batched assignment
/// so startup refresh and rapid location switches never trigger sequential layout/chart redraw storms.
nonisolated struct DashboardPresentationState: Equatable, Sendable {
    let snapshot: TonightSnapshot?
    let lastUpdated: Date?
    let formattedLastUpdated: String?
    let formattedFullLastUpdated: String?
    let weatherNotice: String?
    let upcomingShowers: [MeteorShower]
    let featuredShowers: [MeteorShower]
    let showerOccurrences: [String: MeteorShowerOccurrence]
    let showerBestViewingTimes: [String: String]
    let isRefreshing: Bool

    static let empty = DashboardPresentationState(
        snapshot: nil,
        lastUpdated: nil,
        formattedLastUpdated: nil,
        formattedFullLastUpdated: nil,
        weatherNotice: nil,
        upcomingShowers: [],
        featuredShowers: [],
        showerOccurrences: [:],
        showerBestViewingTimes: [:],
        isRefreshing: false
    )

    func updating(
        snapshot: TonightSnapshot?? = nil,
        lastUpdated: Date?? = nil,
        formattedLastUpdated: String?? = nil,
        formattedFullLastUpdated: String?? = nil,
        weatherNotice: String?? = nil,
        isRefreshing: Bool? = nil
    ) -> DashboardPresentationState {
        DashboardPresentationState(
            snapshot: snapshot ?? self.snapshot,
            lastUpdated: lastUpdated ?? self.lastUpdated,
            formattedLastUpdated: formattedLastUpdated ?? self.formattedLastUpdated,
            formattedFullLastUpdated: formattedFullLastUpdated ?? self.formattedFullLastUpdated,
            weatherNotice: weatherNotice ?? self.weatherNotice,
            upcomingShowers: upcomingShowers,
            featuredShowers: featuredShowers,
            showerOccurrences: showerOccurrences,
            showerBestViewingTimes: showerBestViewingTimes,
            isRefreshing: isRefreshing ?? self.isRefreshing
        )
    }
}
#endif

