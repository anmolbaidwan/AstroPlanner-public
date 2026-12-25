import Foundation

nonisolated struct HourlyWeatherPoint: Identifiable, Equatable, Codable, Sendable {
    static let modelDisagreementSpreadThreshold: Double = 40.0

    var id: Date { date }
    let date: Date
    /// Percentage 0...100 (Open-Meteo multi-model consensus or `best_match` fallback)
    let cloudCoverTotal: Double
    /// Percentage 0...100 (Open-Meteo)
    let cloudCoverLow: Double
    /// Percentage 0...100 (Open-Meteo)
    let cloudCoverMid: Double
    /// Percentage 0...100 (Open-Meteo)
    let cloudCoverHigh: Double
    /// Degrees Celsius
    let temperatureC: Double
    /// Percentage 0...100
    let relativeHumidity: Double
    /// Degrees Celsius
    let dewPointC: Double
    /// Kilometers per hour
    let windSpeedKph: Double
    /// Kilometers per hour
    let windGustsKph: Double
    /// Meters
    let visibilityMeters: Double
    /// Percentage 0...100
    let precipitationProbability: Double
    /// 7Timer! seeing index normalized to 1 (Poor) ... 5 (Excellent). Nil when unavailable.
    var seeingIndex: Int?
    /// 7Timer! transparency index normalized to 1 (Poor) ... 5 (Excellent). Nil when unavailable.
    var transparencyIndex: Int?
    /// Spread (`max - min`) in percentage points across independent cloud models for this hour.
    /// `nil` when fewer than 2 models contributed.
    let cloudSpread: Double?
    /// Number of independent weather models contributing to this hour's cloud consensus.
    let cloudModelCount: Int?

    init(
        date: Date,
        cloudCoverTotal: Double,
        cloudCoverLow: Double,
        cloudCoverMid: Double,
        cloudCoverHigh: Double,
        temperatureC: Double,
        relativeHumidity: Double,
        dewPointC: Double,
        windSpeedKph: Double,
        windGustsKph: Double,
        visibilityMeters: Double,
        precipitationProbability: Double,
        seeingIndex: Int?,
        transparencyIndex: Int?,
        cloudSpread: Double? = nil,
        cloudModelCount: Int? = nil
    ) {
        self.date = date
        self.cloudCoverTotal = cloudCoverTotal
        self.cloudCoverLow = cloudCoverLow
        self.cloudCoverMid = cloudCoverMid
        self.cloudCoverHigh = cloudCoverHigh
        self.temperatureC = temperatureC
        self.relativeHumidity = relativeHumidity
        self.dewPointC = dewPointC
        self.windSpeedKph = windSpeedKph
        self.windGustsKph = windGustsKph
        self.visibilityMeters = visibilityMeters
        self.precipitationProbability = precipitationProbability
        self.seeingIndex = seeingIndex
        self.transparencyIndex = transparencyIndex
        self.cloudSpread = cloudSpread
        self.cloudModelCount = cloudModelCount
    }

    enum CodingKeys: String, CodingKey {
        case date, cloudCoverTotal, cloudCoverLow, cloudCoverMid, cloudCoverHigh,
             temperatureC, relativeHumidity, dewPointC, windSpeedKph, windGustsKph,
             visibilityMeters, precipitationProbability, seeingIndex, transparencyIndex,
             cloudSpread, cloudModelCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.date = try c.decode(Date.self, forKey: .date)
        self.cloudCoverTotal = try c.decode(Double.self, forKey: .cloudCoverTotal)
        self.cloudCoverLow = try c.decode(Double.self, forKey: .cloudCoverLow)
        self.cloudCoverMid = try c.decode(Double.self, forKey: .cloudCoverMid)
        self.cloudCoverHigh = try c.decode(Double.self, forKey: .cloudCoverHigh)
        self.temperatureC = try c.decode(Double.self, forKey: .temperatureC)
        self.relativeHumidity = try c.decode(Double.self, forKey: .relativeHumidity)
        self.dewPointC = try c.decode(Double.self, forKey: .dewPointC)
        self.windSpeedKph = try c.decode(Double.self, forKey: .windSpeedKph)
        self.windGustsKph = try c.decode(Double.self, forKey: .windGustsKph)
        self.visibilityMeters = try c.decode(Double.self, forKey: .visibilityMeters)
        self.precipitationProbability = try c.decode(Double.self, forKey: .precipitationProbability)
        self.seeingIndex = try c.decodeIfPresent(Int.self, forKey: .seeingIndex)
        self.transparencyIndex = try c.decodeIfPresent(Int.self, forKey: .transparencyIndex)
        self.cloudSpread = try c.decodeIfPresent(Double.self, forKey: .cloudSpread)
        self.cloudModelCount = try c.decodeIfPresent(Int.self, forKey: .cloudModelCount)
    }

    /// True when contributing weather models diverge substantially on cloud cover (spread ≥ 40%).
    var hasCloudModelDisagreement: Bool {
        guard let cloudSpread else { return false }
        return cloudSpread >= Self.modelDisagreementSpreadThreshold
    }

    /// Temperature minus dew point in °C. Values <= 2°C trigger a dew warning.
    var dewSpreadC: Double {
        temperatureC - dewPointC
    }

    var hasDewWarning: Bool {
        dewSpreadC <= 2.0
    }

    var visibilityKm: Double {
        visibilityMeters / 1000.0
    }
}

nonisolated struct DailyNightForecast: Identifiable, Equatable, Codable, Sendable {
    var id: Date { nightDate }
    let nightDate: Date
    let cloudCoverPercent: Double
    let avgWindKph: Double
    let minTempC: Double
    let minDewSpreadC: Double
    let precipitationChance: Double
    let moonIllumination: Double
    let moonPhaseName: String
    let moonSystemImage: String
    /// Peak seeing rating for the night (1...5). Sourced from 7Timer! when in range,
    /// or estimated from atmospheric wind stability on extended days (4–14).
    let peakSeeingIndex: Int?
    let isSeeingEstimated: Bool
    let score: Int
    /// True when Sun never dips below -18° and score reflects Nautical Twilight (<-12°).
    let usesNauticalFallback: Bool
    let darknessStart: Date?
    let darknessEnd: Date?

    init(
        nightDate: Date,
        cloudCoverPercent: Double,
        avgWindKph: Double,
        minTempC: Double,
        minDewSpreadC: Double,
        precipitationChance: Double,
        moonIllumination: Double,
        moonPhaseName: String,
        moonSystemImage: String,
        peakSeeingIndex: Int? = nil,
        isSeeingEstimated: Bool = false,
        score: Int,
        usesNauticalFallback: Bool = false,
        darknessStart: Date? = nil,
        darknessEnd: Date? = nil
    ) {
        self.nightDate = nightDate
        self.cloudCoverPercent = cloudCoverPercent
        self.avgWindKph = avgWindKph
        self.minTempC = minTempC
        self.minDewSpreadC = minDewSpreadC
        self.precipitationChance = precipitationChance
        self.moonIllumination = moonIllumination
        self.moonPhaseName = moonPhaseName
        self.moonSystemImage = moonSystemImage
        self.peakSeeingIndex = peakSeeingIndex
        self.isSeeingEstimated = isSeeingEstimated
        self.score = score
        self.usesNauticalFallback = usesNauticalFallback
        self.darknessStart = darknessStart
        self.darknessEnd = darknessEnd
    }

    enum CodingKeys: String, CodingKey {
        case nightDate, cloudCoverPercent, avgWindKph, minTempC, minDewSpreadC,
             precipitationChance, moonIllumination, moonPhaseName, moonSystemImage,
             peakSeeingIndex, isSeeingEstimated, score,
             usesNauticalFallback, darknessStart, darknessEnd
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.nightDate = try c.decode(Date.self, forKey: .nightDate)
        self.cloudCoverPercent = try c.decode(Double.self, forKey: .cloudCoverPercent)
        self.avgWindKph = try c.decode(Double.self, forKey: .avgWindKph)
        self.minTempC = try c.decode(Double.self, forKey: .minTempC)
        self.minDewSpreadC = try c.decode(Double.self, forKey: .minDewSpreadC)
        self.precipitationChance = try c.decode(Double.self, forKey: .precipitationChance)
        self.moonIllumination = try c.decode(Double.self, forKey: .moonIllumination)
        self.moonPhaseName = try c.decode(String.self, forKey: .moonPhaseName)
        self.moonSystemImage = try c.decode(String.self, forKey: .moonSystemImage)
        self.peakSeeingIndex = try c.decodeIfPresent(Int.self, forKey: .peakSeeingIndex)
        self.isSeeingEstimated = try c.decodeIfPresent(Bool.self, forKey: .isSeeingEstimated) ?? false
        self.score = try c.decode(Int.self, forKey: .score)
        self.usesNauticalFallback = try c.decodeIfPresent(Bool.self, forKey: .usesNauticalFallback) ?? false
        self.darknessStart = try c.decodeIfPresent(Date.self, forKey: .darknessStart)
        self.darknessEnd = try c.decodeIfPresent(Date.self, forKey: .darknessEnd)
    }

    var ratingTier: SkyConditionTier {
        SkyConditionTier.from(score: score)
    }

    var darknessWindow: DateInterval? {
        guard let start = darknessStart, let end = darknessEnd, end > start else { return nil }
        return DateInterval(start: start, end: end)
    }

    var hasDewRisk: Bool {
        minDewSpreadC <= 2.0
    }

    var moonIlluminationPercent: Int {
        (moonIllumination * 100).safeRoundedInt()
    }

    var peakSeeingLabel: String {
        guard let idx = peakSeeingIndex else { return "—" }
        return "\(idx)/5"
    }
}

nonisolated struct KpForecastPoint: Identifiable, Equatable, Codable, Sendable {
    var id: Date { time }
    let time: Date
    let kp: Double
    let status: String // "observed", "estimated", "predicted"

    var isObservedOrEstimated: Bool {
        let lower = status.lowercased()
        return lower == "observed" || lower == "estimated"
    }
}

/// Compact daily Kp range summary for the Aurora sheet's 3-Day Outlook in site-local time.
nonisolated struct DailyKpOutlook: Identifiable, Equatable, Sendable {
    var id: Date { dayStart }
    let dayStart: Date
    let minKp: Double
    let maxKp: Double
    let sampleCount: Int

    var peakStatus: GeomagneticActivityStatus {
        GeomagneticActivityStatus.from(kp: maxKp)
    }
}

/// Active NOAA G-class geomagnetic storm (`G1`–`G5`) combining live Kp G-scale mapping
/// (`4.67`+ = G1, etc.) and NOAA SWPC `noaa-scales.json` current `"0"` `G.Scale`.
nonisolated struct ActiveGeomagneticStorm: Equatable, Sendable {
    let scale: Int

    init?(scale: Int) {
        guard (1...5).contains(scale) else { return nil }
        self.scale = scale
    }

    var code: String {
        "G\(scale)"
    }

    func code(openEnded: Bool) -> String {
        openEnded ? "G\(scale)+" : code
    }

    var severityName: String {
        switch scale {
        case 1: return "Minor"
        case 2: return "Moderate"
        case 3: return "Strong"
        case 4: return "Severe"
        default: return "Extreme"
        }
    }

    var title: String {
        "\(code) \(severityName) Storm"
    }

    /// Official NOAA G-scale label (`G1 Minor`, `G2 Moderate`, `G3 Strong`, `G4 Severe`, `G5 Extreme`).
    var gLabel: String {
        "\(code) \(severityName)"
    }

    /// Official NOAA G-scale label supporting open-ended warnings such as `WARK07` (`G3+ Strong`).
    func gLabel(openEnded: Bool) -> String {
        "\(code(openEnded: openEnded)) \(severityName)"
    }
}

/// Official NOAA SWPC geomagnetic bulletin category (`products/alerts.json`).
nonisolated enum NoaaBulletinKind: String, Equatable, Codable, Sendable {
    case alert
    case warning
    case watch
}

/// Per-day storm level parsed from a NOAA SWPC geomagnetic watch (`Highest Storm Level Predicted by Day:`).
nonisolated struct NoaaWatchDayLevel: Equatable, Codable, Sendable {
    let utcYear: Int
    let utcMonth: Int
    let utcDay: Int
    /// `0` for `None (Below G1)`, or `1...5` for `G1`–`G5`.
    let gScale: Int

    var utcDayStart: Date? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .gmt
        return cal.date(from: DateComponents(year: utcYear, month: utcMonth, day: utcDay, hour: 0, minute: 0, second: 0))
    }

    var utcDayInterval: DateInterval? {
        guard let start = utcDayStart else { return nil }
        return DateInterval(start: start, duration: 24 * 3600)
    }

    var shortUTCDateLabel: String {
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let monthStr = (1...12).contains(utcMonth) ? months[utcMonth - 1] : "\(utcMonth)"
        return "\(monthStr) \(utcDay)"
    }
}

/// Parsed, unsuperseded NOAA SWPC geomagnetic bulletin from `products/alerts.json`
/// (`ALTK05`–`ALTK09`, `WARK05`–`WARK07`, `WATA20`/`30`/`50`/`99`, and optional `WARK04` for display).
nonisolated struct NoaaGeomagneticBulletin: Identifiable, Equatable, Codable, Sendable {
    var id: String { "\(productId)-\(messageCode)-\(serialNumber)" }
    let productId: String
    let messageCode: String
    let serialNumber: Int
    let kind: NoaaBulletinKind
    /// Official geomagnetic storm scale (`1...5` for G1–G5, `0` for below-G1 `WARK04`).
    let gScale: Int
    let issueTime: Date
    let validFrom: Date?
    let validUntil: Date?
    let watchDayLevels: [NoaaWatchDayLevel]
    let isExtended: Bool
    /// True for open-ended SWPC warnings such as `WARK07` ("K-index of 7 or greater" / `G3+`).
    let isOpenEnded: Bool

    init(
        productId: String,
        messageCode: String,
        serialNumber: Int,
        kind: NoaaBulletinKind,
        gScale: Int,
        issueTime: Date,
        validFrom: Date? = nil,
        validUntil: Date? = nil,
        watchDayLevels: [NoaaWatchDayLevel] = [],
        isExtended: Bool = false,
        isOpenEnded: Bool? = nil
    ) {
        self.productId = productId
        self.messageCode = messageCode
        self.serialNumber = serialNumber
        self.kind = kind
        self.gScale = gScale
        self.issueTime = issueTime
        self.validFrom = validFrom
        self.validUntil = validUntil
        self.watchDayLevels = watchDayLevels
        self.isExtended = isExtended
        self.isOpenEnded = isOpenEnded ?? (messageCode.uppercased() == "WARK07" && gScale == 3)
    }

    enum CodingKeys: String, CodingKey {
        case productId, messageCode, serialNumber, kind, gScale, issueTime,
             validFrom, validUntil, watchDayLevels, isExtended, isOpenEnded
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.productId = try c.decode(String.self, forKey: .productId)
        let code = try c.decode(String.self, forKey: .messageCode)
        self.messageCode = code
        self.serialNumber = try c.decode(Int.self, forKey: .serialNumber)
        self.kind = try c.decode(NoaaBulletinKind.self, forKey: .kind)
        let decodedScale = try c.decode(Int.self, forKey: .gScale)
        self.gScale = decodedScale
        self.issueTime = try c.decode(Date.self, forKey: .issueTime)
        self.validFrom = try c.decodeIfPresent(Date.self, forKey: .validFrom)
        self.validUntil = try c.decodeIfPresent(Date.self, forKey: .validUntil)
        self.watchDayLevels = try c.decodeIfPresent([NoaaWatchDayLevel].self, forKey: .watchDayLevels) ?? []
        self.isExtended = try c.decodeIfPresent(Bool.self, forKey: .isExtended) ?? false
        self.isOpenEnded = try c.decodeIfPresent(Bool.self, forKey: .isOpenEnded) ?? (code.uppercased() == "WARK07" && decodedScale == 3)
    }

    /// True while this bulletin is currently in force at `now`.
    func isInForce(at now: Date = Date()) -> Bool {
        switch kind {
        case .alert:
            guard let start = validFrom, let end = validUntil else { return false }
            return now >= start && now < end
        case .warning:
            guard let end = validUntil else { return false }
            return now < end
        case .watch:
            return watchDayLevels.contains { day in
                guard day.gScale >= 1, let interval = day.utcDayInterval else { return false }
                return interval.end > now
            }
        }
    }

    /// Highest per-day G1–G5 level in this Watch covering today's UTC date OR the active local astro night.
    /// Days marked `None (Below G1)` (`gScale == 0`) are ignored.
    func watchScale(coveringTodayOrNight astroNight: DateInterval?, now: Date = Date()) -> Int {
        guard kind == .watch else { return 0 }
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = .gmt
        let todayStartUTC = utcCal.startOfDay(for: now)
        let todayEndUTC = todayStartUTC.addingTimeInterval(24 * 3600)

        var best = 0
        for day in watchDayLevels where day.gScale >= 1 {
            guard let interval = day.utcDayInterval else { continue }
            let coversTodayUTC = interval.start < todayEndUTC && interval.end > todayStartUTC
            let coversAstroNight: Bool = {
                guard let night = astroNight else { return false }
                return interval.start < night.end && interval.end > night.start
            }()
            if coversTodayUTC || coversAstroNight {
                best = max(best, day.gScale)
            }
        }
        return min(5, best)
    }

    /// Effective G-scale across active watch days (for watches) or bulletin scale (for alerts/warnings).
    func displayScale(at now: Date = Date()) -> Int {
        if kind == .watch {
            let activeMax = watchDayLevels
                .filter { $0.gScale >= 1 && ($0.utcDayInterval.map { $0.end > now } ?? false) }
                .map(\.gScale)
                .max()
            return activeMax ?? gScale
        }
        return gScale
    }

    func badgeCode(at now: Date = Date()) -> String {
        let scale = displayScale(at: now)
        guard scale >= 1 else { return "K4" }
        return isOpenEnded ? "G\(scale)+" : "G\(scale)"
    }

    func shortTitle(at now: Date = Date()) -> String {
        let scale = displayScale(at: now)
        if let storm = ActiveGeomagneticStorm(scale: scale) {
            let label = storm.gLabel(openEnded: isOpenEnded)
            switch kind {
            case .alert: return "\(label) Storm Alert"
            case .warning: return "\(label) Storm Warning"
            case .watch: return "\(label) Storm Watch"
            }
        }
        return "Geomagnetic K-Index 4 Warning"
    }

    func validWindowLabel(timeZone: TimeZone, now: Date = Date()) -> String {
        switch kind {
        case .alert:
            if let start = validFrom, let end = validUntil {
                return "Synoptic \(AstroTimeFormat.time(start, timeZone: timeZone)) – \(AstroTimeFormat.time(end, timeZone: timeZone))"
            }
            return "Active Synoptic Period"
        case .warning:
            guard let end = validUntil else { return "Active Warning" }
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = timeZone
            if cal.isDate(end, inSameDayAs: now) {
                return "Until \(AstroTimeFormat.time(end, timeZone: timeZone))"
            }
            return "Until \(AstroTimeFormat.weekday(end, timeZone: timeZone)) \(AstroTimeFormat.time(end, timeZone: timeZone))"
        case .watch:
            let activeDays = watchDayLevels.filter { day in
                day.gScale >= 1 && (day.utcDayInterval.map { $0.end > now } ?? false)
            }
            if activeDays.isEmpty {
                return "Geomagnetic Watch"
            }
            return activeDays
                .map { "\($0.shortUTCDateLabel) (G\($0.gScale))" }
                .joined(separator: " · ")
        }
    }
}

/// Anchored, flicker-resistant G1–G5 storm banner for the top of the `Tonight` screen.
/// Uses an asymmetric floor: official SWPC bulletins / `noaa-scales.json["0"]` / current 3h storm window /
/// active watch act as a floor so transient 1-minute dips never hide or downgrade an active official storm,
/// while live estimated Kp spikes above the official floor immediately escalate the banner to `Live Est.`.
nonisolated struct TonightStormBanner: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case warningOrAlert(isAlert: Bool, validUntil: Date?)
        case liveEstimate(liveKp: Double, officialScale: Int)
        case stormWindow(windowEnd: Date, forecastKp: Double)
        case watch(peakKp: Double)
    }

    private enum OfficialDrivingSource {
        case alert(NoaaGeomagneticBulletin)
        case warning(NoaaGeomagneticBulletin)
        case noaaScaleAlert
        case stormWindow(KpForecastPoint)
        case watch
    }

    let storm: ActiveGeomagneticStorm
    let state: State
    let headline: String
    let subtitle: String
    let isOpenEnded: Bool

    var badgeCode: String {
        storm.code(openEnded: isOpenEnded)
    }

    init(
        storm: ActiveGeomagneticStorm,
        state: State,
        headline: String,
        subtitle: String,
        isOpenEnded: Bool = false
    ) {
        self.storm = storm
        self.state = state
        self.headline = headline
        self.subtitle = subtitle
        self.isOpenEnded = isOpenEnded
    }

    static func evaluate(
        spaceWeather: SpaceWeatherSnapshot?,
        visibility: LocalAuroraVisibility,
        astroNight: DateInterval?,
        now: Date = Date(),
        timeZone: TimeZone
    ) -> TonightStormBanner? {
        guard let sw = spaceWeather else { return nil }

        // 1. Official SWPC Alert (ALTK05–09), Warning (WARK05–07), and noaa-scales.json["0"].G.Scale
        let inForceAlerts = sw.bulletins.filter { $0.kind == .alert && $0.gScale >= 1 && $0.isInForce(at: now) }
        let inForceWarnings = sw.bulletins.filter { $0.kind == .warning && $0.gScale >= 1 && $0.isInForce(at: now) }

        let topAlert = inForceAlerts.max { lhs, rhs in
            if lhs.gScale != rhs.gScale { return lhs.gScale < rhs.gScale }
            return lhs.issueTime < rhs.issueTime
        }
        let topWarning = inForceWarnings.max { lhs, rhs in
            if lhs.gScale != rhs.gScale { return lhs.gScale < rhs.gScale }
            if lhs.isOpenEnded != rhs.isOpenEnded { return !lhs.isOpenEnded && rhs.isOpenEnded }
            let lhsEnd = lhs.validUntil ?? .distantPast
            let rhsEnd = rhs.validUntil ?? .distantPast
            if lhsEnd != rhsEnd { return lhsEnd < rhsEnd }
            return lhs.issueTime < rhs.issueTime
        }
        let noaaScale0 = max(0, min(5, sw.noaaGScale ?? 0))
        let activeWarningOrAlertScale = max(topAlert?.gScale ?? 0, topWarning?.gScale ?? 0, noaaScale0)

        // 2. Current 3-hour forecast/observed Kp bin containing `now` (ignores transient 1-min dips)
        let currentBin = sw.currentThreeHourBin(at: now)
        let currentWindowScale = currentBin.map { GeomagneticActivityStatus.gScale(forKp: $0.kp) } ?? 0

        // 3. Newest unsuperseded SWPC Watch covering today's UTC date or the active local astro night
        let newestWatch = sw.bulletins
            .filter { $0.kind == .watch }
            .max(by: { $0.issueTime < $1.issueTime })
        let activeWatchScale = newestWatch?.watchScale(coveringTodayOrNight: astroNight, now: now) ?? 0

        // Official floor across all official SWPC sources
        let officialScale = max(activeWarningOrAlertScale, currentWindowScale, activeWatchScale)
        let liveScale = GeomagneticActivityStatus.gScale(forKp: sw.kpIndex)

        // Hide banner completely when both official floor and live estimated Kp are below G1
        guard max(officialScale, liveScale) >= 1 else { return nil }

        // Resolve the driving official source at `officialScale`
        let drivingOfficial: OfficialDrivingSource? = {
            guard officialScale >= 1 else { return nil }
            if let alert = topAlert, alert.gScale == officialScale {
                return .alert(alert)
            }
            if let warning = topWarning, warning.gScale == officialScale {
                return .warning(warning)
            }
            if noaaScale0 == officialScale {
                return .noaaScaleAlert
            }
            if currentWindowScale == officialScale, let bin = currentBin {
                return .stormWindow(bin)
            }
            if activeWatchScale == officialScale {
                return .watch
            }
            return nil
        }()

        let officialIsOpenEndedWarning: Bool = {
            if case .warning(let warning) = drivingOfficial {
                return warning.isOpenEnded
            }
            return false
        }()

        let liveKpText = SpaceWeatherSnapshot.formattedKpValue(sw.kpIndex)
        let thirdsText = SpaceWeatherSnapshot.kpThirdsNotation(sw.kpIndex)
        let localStatus = compactLocalSkyStatus(visibility: visibility)

        // Asymmetric escalation: when live estimated Kp exceeds the official floor,
        // escalate headline and severity styling to `liveScale` while preserving official context.
        if liveScale > officialScale, let liveStorm = ActiveGeomagneticStorm(scale: liveScale) {
            let headline = "\(liveStorm.gLabel) · Live Est."
            let subtitle: String
            if officialScale >= 1,
               let officialStorm = ActiveGeomagneticStorm(scale: officialScale),
               let source = drivingOfficial {
                let officialCode = officialStorm.code(openEnded: officialIsOpenEndedWarning)
                let officialReference: String
                switch source {
                case .warning:
                    officialReference = "Active NOAA \(officialCode) Warning"
                case .alert:
                    officialReference = "Active NOAA \(officialCode) Alert"
                case .noaaScaleAlert:
                    officialReference = "Official NOAA: \(officialCode)"
                case .stormWindow:
                    officialReference = "Active NOAA \(officialCode) Window"
                case .watch:
                    officialReference = "Active NOAA \(officialCode) Watch"
                }
                subtitle = "Live Kp \(liveKpText) (\(thirdsText)) · \(officialReference) · \(localStatus)"
            } else {
                subtitle = "Live Kp \(liveKpText) (\(thirdsText)) · Below official alert · \(localStatus)"
            }
            return TonightStormBanner(
                storm: liveStorm,
                state: .liveEstimate(liveKp: sw.kpIndex, officialScale: officialScale),
                headline: headline,
                subtitle: subtitle,
                isOpenEnded: false
            )
        }

        // Official floor holds (`officialScale >= liveScale`, `officialScale >= 1`):
        // transient 1-minute dips never hide or downgrade an active official storm.
        guard let officialStorm = ActiveGeomagneticStorm(scale: officialScale),
              let source = drivingOfficial else {
            return nil
        }

        switch source {
        case .warning(let warning):
            let officialCode = officialStorm.code(openEnded: officialIsOpenEndedWarning)
            let officialLabel = officialStorm.gLabel(openEnded: officialIsOpenEndedWarning)
            let headline: String
            if officialIsOpenEndedWarning {
                if let until = warning.validUntil {
                    headline = "\(officialLabel) · Warning (Until \(AstroTimeFormat.time(until, timeZone: timeZone)))"
                } else {
                    headline = "\(officialLabel) · Warning"
                }
            } else {
                if let until = warning.validUntil {
                    headline = "\(officialStorm.gLabel) Storm · Warning · Until \(AstroTimeFormat.time(until, timeZone: timeZone))"
                } else {
                    headline = "\(officialStorm.gLabel) Storm · Warning"
                }
            }
            let liveLevelLabel = liveScale >= 1 ? "G\(liveScale)" : "Below G1"
            let subtitle: String
            if liveScale < officialScale {
                subtitle = "Live Kp \(liveKpText) (\(liveLevelLabel)) · Surges to \(officialCode) expected · \(localStatus)"
            } else {
                subtitle = "Live Kp \(liveKpText) (\(liveLevelLabel)) · Meeting warning level · \(localStatus)"
            }
            return TonightStormBanner(
                storm: officialStorm,
                state: .warningOrAlert(isAlert: false, validUntil: warning.validUntil),
                headline: headline,
                subtitle: subtitle,
                isOpenEnded: officialIsOpenEndedWarning
            )

        case .alert(let alert):
            let headline = "\(officialStorm.gLabel) Storm · Alert"
            let subtitle = sw.activeStormSubtitle(visibility: visibility)
            return TonightStormBanner(
                storm: officialStorm,
                state: .warningOrAlert(isAlert: true, validUntil: alert.validUntil),
                headline: headline,
                subtitle: subtitle
            )

        case .noaaScaleAlert:
            let headline = "\(officialStorm.gLabel) Storm · Alert"
            let subtitle = sw.activeStormSubtitle(visibility: visibility)
            return TonightStormBanner(
                storm: officialStorm,
                state: .warningOrAlert(isAlert: true, validUntil: nil),
                headline: headline,
                subtitle: subtitle
            )

        case .stormWindow(let bin):
            let windowEnd = bin.time.addingTimeInterval(3 * 3600)
            let headline = "\(officialStorm.gLabel) Storm Window · Until \(AstroTimeFormat.time(windowEnd, timeZone: timeZone))"
            let fcstText = SpaceWeatherSnapshot.formattedKpValue(bin.kp)
            let subtitle = "Live Kp \(liveKpText) · Fcst \(fcstText) · \(localStatus)"
            return TonightStormBanner(
                storm: officialStorm,
                state: .stormWindow(windowEnd: windowEnd, forecastKp: bin.kp),
                headline: headline,
                subtitle: subtitle
            )

        case .watch:
            let peakKp = sw.tonightPeakKp(relativeTo: now)
            let headline = "\(officialStorm.gLabel) Watch · Tonight"
            let peakText = SpaceWeatherSnapshot.formattedKpValue(peakKp)
            let subtitle = "Live Kp \(liveKpText) · Peak \(peakText)"
            return TonightStormBanner(
                storm: officialStorm,
                state: .watch(peakKp: peakKp),
                headline: headline,
                subtitle: subtitle
            )
        }
    }

    private static func compactLocalSkyStatus(visibility: LocalAuroraVisibility) -> String {
        if let override = visibility.overrideReason {
            switch override {
            case .daylight: return "Daylight"
            case .twilight: return "Twilight"
            case .cloudy: return "Cloudy"
            }
        }
        let poleward = GeomagneticLocationModel.shortCompassPoleward(
            geomagneticLatitude: visibility.geomagneticLatitude
        ).lowercased()
        switch visibility.potentialTier {
        case .active: return "Active overhead"
        case .likely: return "Likely \(poleward)"
        case .possible: return "Possible \(poleward)"
        case .low: return "Low \(poleward)"
        case .unlikely: return "Unlikely here"
        }
    }
}

/// Real-time L1 solar wind telemetry from NOAA SWPC RTSW 1-minute magnetometer and plasma feeds
/// (`rtsw_mag_1m.json` + `rtsw_wind_1m.json`), supporting DSCOVR, ACE, SOLAR-1, and IMAP.
nonisolated struct LiveSolarWindSnapshot: Equatable, Sendable {
    enum MetricTone: Equatable, Sendable {
        case quiet
        case mild
        case elevated
        case favorable
        case strong
    }

    let bzGsm: Double?
    let bt: Double?
    let speedKms: Double?
    let densityPcm3: Double?
    let magObservedAt: Date?
    let windObservedAt: Date?
    let magSpacecraft: String?
    let windSpacecraft: String?

    var hasAnyTelemetry: Bool {
        bzGsm != nil || bt != nil || speedKms != nil || densityPcm3 != nil
    }

    var latestObservedAt: Date? {
        switch (magObservedAt, windObservedAt) {
        case let (m?, w?): return max(m, w)
        case let (m?, nil): return m
        case let (nil, w?): return w
        case (nil, nil): return nil
        }
    }

    /// Normalizes NOAA RTSW `source` tags (`"SOLAR1"` -> `"SOLAR-1"`, `"DSCOVR"`, `"ACE"`, `"IMAP"`).
    static func normalizedSpacecraftName(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        let upper = trimmed.uppercased()
        if upper == "SOLAR1" || upper == "SOLAR-1" {
            return "SOLAR-1"
        }
        return upper
    }

    var spacecraftDisplayName: String? {
        let mag = Self.normalizedSpacecraftName(magSpacecraft)
        let wind = Self.normalizedSpacecraftName(windSpacecraft)
        if let mag, let wind {
            return mag == wind ? mag : "\(mag) / \(wind)"
        }
        return mag ?? wind
    }

    /// Estimated ballistic L1 → Earth arrival time in minutes (`1,500,000 km / speed`), clamped cleanly.
    static func estimatedL1TransitMinutes(speedKms: Double?) -> Int? {
        guard let speed = speedKms, speed.isFinite, speed > 0 else { return nil }
        let minutes = ((1_500_000.0 / speed) / 60.0).safeInt()
        return max(15, min(120, minutes))
    }

    var estimatedArrivalMinutes: Int? {
        Self.estimatedL1TransitMinutes(speedKms: speedKms)
    }

    var bzFormatted: String {
        guard let bz = bzGsm else { return "—" }
        let sign = bz >= 0 ? "+" : "−"
        return String(format: "%@%.1f nT", sign, abs(bz))
    }

    var bzStatusLabel: String {
        guard let bz = bzGsm else { return "Unavailable" }
        if bz <= -5.0 { return "Favorable" }
        if bz <= -2.0 { return "Mild South" }
        return "Northward / Quiet"
    }

    var bzTone: MetricTone {
        guard let bz = bzGsm else { return .quiet }
        if bz <= -10.0 { return .strong }
        if bz <= -5.0 { return .favorable }
        if bz <= -2.0 { return .mild }
        return .quiet
    }

    var bzProgress: Double {
        guard let bz = bzGsm else { return 0.0 }
        if bz >= 0 { return 0.08 }
        return max(0.10, min(1.0, abs(bz) / 15.0))
    }

    var btFormatted: String {
        guard let bt else { return "—" }
        return String(format: "%.1f nT", bt)
    }

    var btStatusLabel: String {
        guard let bt else { return "Unavailable" }
        if bt >= 10.0 {
            if let bz = bzGsm, bz > -5.0 {
                return "Upside Potential"
            }
            return bt >= 15.0 ? "Strong IMF" : "Elevated IMF"
        }
        if bt >= 6.0 { return "Moderate" }
        return "Quiet"
    }

    var btTone: MetricTone {
        guard let bt else { return .quiet }
        if bt >= 15.0 { return .strong }
        if bt >= 10.0 { return .elevated }
        if bt >= 6.0 { return .mild }
        return .quiet
    }

    var btProgress: Double {
        guard let bt else { return 0.0 }
        return max(0.06, min(1.0, bt / 25.0))
    }

    var speedFormatted: String {
        guard let speed = speedKms else { return "—" }
        return String(format: "%.0f km/s", speed)
    }

    var speedStatusLabel: String {
        guard let speed = speedKms else { return "Unavailable" }
        if speed > 800.0 { return "CME-Level" }
        if speed >= 600.0 { return "High-Speed" }
        if speed >= 400.0 { return "Elevated" }
        return "Quiet"
    }

    var speedTone: MetricTone {
        guard let speed = speedKms else { return .quiet }
        if speed > 800.0 { return .strong }
        if speed >= 600.0 { return .favorable }
        if speed >= 400.0 { return .elevated }
        return .quiet
    }

    var speedProgress: Double {
        guard let speed = speedKms else { return 0.0 }
        return max(0.08, min(1.0, (speed - 250.0) / 650.0))
    }

    var densityFormatted: String {
        guard let density = densityPcm3 else { return "—" }
        return String(format: "%.1f p/cm³", density)
    }

    var densityStatusLabel: String {
        guard let density = densityPcm3 else { return "Unavailable" }
        if density > 20.0 { return "Spike" }
        if density >= 10.0 { return "Elevated" }
        return "Normal"
    }

    var densityTone: MetricTone {
        guard let density = densityPcm3 else { return .quiet }
        if density > 20.0 { return .strong }
        if density >= 10.0 { return .elevated }
        return .quiet
    }

    var densityProgress: Double {
        guard let density = densityPcm3 else { return 0.0 }
        return max(0.06, min(1.0, density / 30.0))
    }

    var summaryLine: String {
        let headline: String
        if let bz = bzGsm, bz <= -8.0 {
            headline = "Strong southward Bz"
        } else if let bz = bzGsm, bz <= -5.0 {
            headline = "Favorable southward Bz"
        } else if let bt, bt >= 10.0, (bzGsm ?? 0.0) > -5.0 {
            headline = "Strong IMF (Bt \(String(format: "%.0f", bt)) nT) — upside if Bz flips south"
        } else if let bz = bzGsm, bz <= -2.0 {
            headline = "Mild southward Bz"
        } else if let speed = speedKms, speed >= 600.0 {
            headline = "High-speed solar wind stream"
        } else if let density = densityPcm3, density > 20.0 {
            headline = "Elevated solar wind density pulse"
        } else if bzGsm != nil || speedKms != nil {
            headline = "Quiet northward solar wind"
        } else {
            headline = "Partial L1 solar wind telemetry"
        }

        if let mins = estimatedArrivalMinutes {
            return "\(headline) · ~\(mins) min L1 → Earth"
        }
        return headline
    }
}

/// Official NOAA SWPC / Space Weather Canada global planetary geomagnetic status scale.
/// Strictly separates global geomagnetic conditions from local viewing probability.
nonisolated enum GeomagneticActivityStatus: String, Equatable, Codable, Sendable {
    case quiet = "Quiet"
    case unsettled = "Unsettled"
    case active = "Active"
    case g1Minor = "Stormy · G1 (Minor)"
    case g2Moderate = "Stormy · G2 (Moderate)"
    case g3Strong = "Major Storm · G3 (Strong)"
    case g4Severe = "Major Storm · G4 (Severe)"
    case g5Extreme = "Major Storm · G5 (Extreme)"

    /// Single shared NOAA SWPC G-scale (`0...5`) helper using consistent thirds-rounding boundaries:
    /// - `< 4.67` -> `0` (below G1)
    /// - `4.67..<5.67` -> `1` (`G1 Minor`, includes `5−`)
    /// - `5.67..<6.67` -> `2` (`G2 Moderate`, includes `6−` / `5.7`)
    /// - `6.67..<7.67` -> `3` (`G3 Strong`, includes `7−`)
    /// - `7.67..<9.0` -> `4` (`G4 Severe`, includes `8−` and `9−` = `8.67`)
    /// - `>= 9.0` -> `5` (`G5 Extreme`, `9o`)
    static func gScale(forKp kp: Double) -> Int {
        switch kp {
        case ..<4.665: return 0
        case 4.665..<5.665: return 1
        case 5.665..<6.665: return 2
        case 6.665..<7.665: return 3
        case 7.665..<9.0: return 4
        default: return 5
        }
    }

    /// Official NOAA SWPC fractional/thirds geomagnetic classification routed through `gScale(forKp:)`.
    static func from(kp: Double) -> GeomagneticActivityStatus {
        switch gScale(forKp: kp) {
        case 1: return .g1Minor
        case 2: return .g2Moderate
        case 3: return .g3Strong
        case 4: return .g4Severe
        case 5: return .g5Extreme
        default:
            switch kp {
            case ..<3.0: return .quiet
            case 3.0..<4.0: return .unsettled
            default: return .active
            }
        }
    }

    var shortLabel: String {
        switch self {
        case .quiet: return "Quiet"
        case .unsettled: return "Unsettled"
        case .active: return "Active"
        case .g1Minor: return "Stormy · G1"
        case .g2Moderate: return "Stormy · G2"
        case .g3Strong: return "Major Storm · G3"
        case .g4Severe: return "Major Storm · G4"
        case .g5Extreme: return "Major Storm · G5"
        }
    }

    var gScaleCode: String? {
        switch self {
        case .quiet, .unsettled, .active: return nil
        case .g1Minor: return "G1"
        case .g2Moderate: return "G2"
        case .g3Strong: return "G3"
        case .g4Severe: return "G4"
        case .g5Extreme: return "G5"
        }
    }

    /// Official NOAA G-scale integer level (`0` when quiet/unsettled/active, `1...5` for G1–G5).
    var gScaleLevel: Int {
        switch self {
        case .quiet, .unsettled, .active: return 0
        case .g1Minor: return 1
        case .g2Moderate: return 2
        case .g3Strong: return 3
        case .g4Severe: return 4
        case .g5Extreme: return 5
        }
    }

    /// Concise severity label for compact 3-day outlook rows (`Quiet`, `Unsettled`, `Active`, `G1`–`G5`).
    var outlookLabel: String {
        gScaleCode ?? shortLabel
    }
}

/// Centered dipole geomagnetic coordinate math using the IGRF-14 geomagnetic north pole
/// (80.85°N, 72.76°W — NOT the wandering magnetic dip pole).
/// Works symmetrically in both Northern and Southern hemispheres.
nonisolated enum GeomagneticLocationModel {
    /// IGRF-14 centered dipole north geomagnetic pole.
    static let northPoleLatitudeDeg: Double = 80.85
    static let northPoleLongitudeDeg: Double = -72.76
    /// Equatorward auroral oval edge baseline (`66° - 2 * Kp`) in centered dipole geomagnetic latitude.
    static let ovalBaseLatitudeDeg: Double = 66.0
    /// Equatorward oval expansion rate per Kp unit (`2° / Kp`).
    static let ovalExpansionDegPerKp: Double = 2.0
    /// Equatorward horizon viewing reach (~500 km ≈ 4.5° great-circle arc) for 110 km emission arcs.
    static let horizonViewingReachDeg: Double = 4.5

    /// Centered dipole geomagnetic latitude in degrees (`-90...+90`).
    static func geomagneticLatitude(latitude: Double, longitude: Double) -> Double {
        let phi = latitude * .pi / 180.0
        let lam = longitude * .pi / 180.0
        let phiP = northPoleLatitudeDeg * .pi / 180.0
        let lamP = northPoleLongitudeDeg * .pi / 180.0
        let sinPhiM = sin(phi) * sin(phiP) + cos(phi) * cos(phiP) * cos(lam - lamP)
        let clamped = max(-1.0, min(1.0, sinPhiM))
        return asin(clamped) * 180.0 / .pi
    }

    /// Approximate minimum Kp needed to glimpse 110 km auroral arcs low on the poleward horizon
    /// using ~4.5° equatorward viewing reach alongside the `66 - 2 * Kp` auroral oval edge formula:
    /// `Kp_horizon = (66 - 4.5 - |geomagLat|) / 2`.
    static func horizonRequiredKp(geomagneticLatitude geomagLat: Double) -> Double {
        let absMag = abs(geomagLat)
        let raw = (ovalBaseLatitudeDeg - horizonViewingReachDeg - absMag) / ovalExpansionDegPerKp
        let clamped = max(1.0, min(9.5, raw))
        return (clamped * 10.0).rounded() / 10.0
    }

    /// Approximate minimum Kp needed for the auroral oval (`66 - 2 * Kp`) to reach directly overhead:
    /// `Kp_overhead = (66 - |geomagLat|) / 2`.
    static func overheadRequiredKp(geomagneticLatitude geomagLat: Double) -> Double {
        let absMag = abs(geomagLat)
        let raw = (ovalBaseLatitudeDeg - absMag) / ovalExpansionDegPerKp
        let clamped = max(1.0, min(9.5, raw))
        return (clamped * 10.0).rounded() / 10.0
    }

    static func horizonRequiredKp(latitude: Double, longitude: Double) -> Double {
        horizonRequiredKp(geomagneticLatitude: geomagneticLatitude(latitude: latitude, longitude: longitude))
    }

    /// Viewing horizon label mirrored cleanly between Northern and Southern geomagnetic hemispheres.
    static func viewingDirectionLabel(geomagneticLatitude geomagLat: Double) -> String {
        geomagLat >= 0 ? "northern horizon" : "southern horizon"
    }

    static func shortCompassPoleward(geomagneticLatitude geomagLat: Double) -> String {
        geomagLat >= 0 ? "North" : "South"
    }

    /// Initial great-circle bearing in degrees (`0..<360`, 0 = North, 90 = East) from the observer
    /// toward the active hemisphere's geomagnetic dipole pole.
    static func bearingTowardMagneticPole(latitude: Double, longitude: Double) -> Double {
        let geomagLat = geomagneticLatitude(latitude: latitude, longitude: longitude)
        let targetLat = geomagLat >= 0 ? northPoleLatitudeDeg : -northPoleLatitudeDeg
        let targetLon = geomagLat >= 0 ? northPoleLongitudeDeg : (northPoleLongitudeDeg + 180.0)
        return initialBearingDegrees(fromLat: latitude, fromLon: longitude, toLat: targetLat, toLon: targetLon)
    }

    static func initialBearingDegrees(fromLat: Double, fromLon: Double, toLat: Double, toLon: Double) -> Double {
        let phi1 = fromLat * .pi / 180.0
        let phi2 = toLat * .pi / 180.0
        let dLam = (toLon - fromLon) * .pi / 180.0
        let y = sin(dLam) * cos(phi2)
        let x = cos(phi1) * sin(phi2) - sin(phi1) * cos(phi2) * cos(dLam)
        let deg = atan2(y, x) * 180.0 / .pi
        return (deg.truncatingRemainder(dividingBy: 360.0) + 360.0).truncatingRemainder(dividingBy: 360.0)
    }

    /// Destination coordinate moving `distanceKm` along `bearingDegrees` from `(latitude, longitude)`.
    static func destinationCoordinate(
        fromLat latitude: Double,
        fromLon longitude: Double,
        bearingDegrees: Double,
        distanceKm: Double
    ) -> (latitude: Double, longitude: Double) {
        let earthRadiusKm = 6371.0
        let angularDist = distanceKm / earthRadiusKm
        let phi1 = latitude * .pi / 180.0
        let lam1 = longitude * .pi / 180.0
        let theta = bearingDegrees * .pi / 180.0

        let sinPhi2 = sin(phi1) * cos(angularDist) + cos(phi1) * sin(angularDist) * cos(theta)
        let phi2 = asin(max(-1.0, min(1.0, sinPhi2)))
        let lam2 = lam1 + atan2(
            sin(theta) * sin(angularDist) * cos(phi1),
            cos(angularDist) - sin(phi1) * sin(phi2)
        )

        var lonDeg = lam2 * 180.0 / .pi
        lonDeg = ((lonDeg + 540.0).truncatingRemainder(dividingBy: 360.0)) - 180.0
        let latDeg = max(-89.9, min(89.9, phi2 * 180.0 / .pi))
        return (latDeg, lonDeg)
    }
}

/// Local NOAA OVATION Prime aurora probability sampled at the user's exact location and
/// along their magnetic-poleward viewing horizon (300–800 km arc).
nonisolated struct AuroraLocalSample: Equatable, Codable, Sendable {
    /// Overhead OVATION probability (0...100%) at the observer's zenith.
    let overheadProbability: Int
    /// Peak OVATION probability (0...100%) along the ~300–750 km poleward viewing horizon arc.
    let horizonPeakProbability: Int
    /// Azimuth in degrees toward the magnetic pole along which the viewing arc was sampled.
    let horizonAzimuthDegrees: Double
    /// NOAA OVATION model observation timestamp (UTC).
    let observationTime: Date?
    /// NOAA OVATION model forecast valid timestamp (UTC).
    let forecastTime: Date?

    var bestLocalProbability: Int {
        max(overheadProbability, horizonPeakProbability)
    }
}

/// Source freshness tag for the displayed planetary Kp index.
nonisolated enum KpSourceKind: String, Equatable, Codable, Sendable {
    case observed3h = "3h Observed"
    case liveEstimated = "Live Est."
    case forecast = "Forecast"
}

/// Short-range Kp momentum comparing the current/next 3-hour bin against
/// the following 6–12 hour NOAA SWPC forecast bins.
nonisolated enum KpTrend: String, Equatable, Codable, Sendable {
    case rising = "↗ Rising"
    case falling = "↘ Falling"
    case sustained = "→ Sustained"
    case steady = "→ Steady"
}

/// 5-tier local aurora visibility scale (strictly separate from global NOAA geomagnetic status).
nonisolated enum LocalAuroraTier: Int, CaseIterable, Equatable, Codable, Sendable, Comparable {
    case unlikely = 1
    case low = 2
    case possible = 3
    case likely = 4
    case active = 5

    static func < (lhs: LocalAuroraTier, rhs: LocalAuroraTier) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var label: String {
        switch self {
        case .unlikely: return "Unlikely"
        case .low: return "Low"
        case .possible: return "Possible"
        case .likely: return "Likely"
        case .active: return "Active"
        }
    }

    /// Dynamic cloud-cover cap for automatic Aurora Visibility Alerts:
    /// stricter for faint/borderline 3/5 displays (<= 50%), looser for strong storms with cloud gaps.
    var maxAlertCloudCoverPercent: Int {
        switch self {
        case .unlikely, .low: return 0
        case .possible: return 50
        case .likely: return 60
        case .active: return 70
        }
    }
}

/// Environmental visibility blocker overriding naked-eye / camera local aurora visibility
/// while still preserving the underlying geomagnetic potential for display.
nonisolated enum LocalAuroraVisibilityOverride: Equatable, Codable, Sendable {
    case daylight
    case twilight
    case cloudy(percent: Int)

    var badgeLabel: String {
        switch self {
        case .daylight: return "Not Visible · Daylight"
        case .twilight: return "Not Visible · Twilight"
        case .cloudy: return "Not Visible · Cloudy"
        }
    }

    var shortReason: String {
        switch self {
        case .daylight: return "Daylight"
        case .twilight: return "Twilight"
        case .cloudy(let pct): return "\(pct)% clouds"
        }
    }
}

/// Complete location-aware aurora assessment separating global NOAA/SWPC planetary status
/// from actual local visibility (geomagnetic dipole latitude, OVATION grid, darkness, clouds, Bortle/Moon).
nonisolated struct LocalAuroraVisibility: Equatable, Sendable {
    let potentialTier: LocalAuroraTier
    let overrideReason: LocalAuroraVisibilityOverride?
    let geomagneticLatitude: Double
    let horizonRequiredKp: Double
    let overheadRequiredKp: Double
    let viewingDirection: String
    let currentKp: Double
    let globalStatus: GeomagneticActivityStatus
    let ovationOverheadPercent: Int?
    let ovationHorizonPercent: Int?
    let cloudCoverPercent: Int?
    let solarAltitudeDeg: Double
    let summaryCaption: String
    let globalCaption: String
    let globalStatusLine: String
    let forecastPeakCaption: String?
    let kpTrend: KpTrend?

    var isBlocked: Bool {
        overrideReason != nil
    }

    var displayBadgeLabel: String {
        overrideReason?.badgeLabel ?? potentialTier.label
    }

    /// Evaluates local aurora visibility for any active location, weather, darkness, Moon, and space weather.
    static func evaluate(
        spaceWeather: SpaceWeatherSnapshot?,
        location: ObservingLocation,
        hourly: [HourlyWeatherPoint],
        moon: MoonInfo? = nil,
        now: Date = Date(),
        timeZone: TimeZone? = nil
    ) -> LocalAuroraVisibility {
        let tz = timeZone ?? location.localTimeZone
        let geomagLat = GeomagneticLocationModel.geomagneticLatitude(
            latitude: location.latitude,
            longitude: location.longitude
        )
        let horizonKp = GeomagneticLocationModel.horizonRequiredKp(geomagneticLatitude: geomagLat)
        let overheadKp = GeomagneticLocationModel.overheadRequiredKp(geomagneticLatitude: geomagLat)
        let direction = GeomagneticLocationModel.viewingDirectionLabel(geomagneticLatitude: geomagLat)
        let sunAlt = AstronomyEngine.sunPosition(
            for: now,
            latitudeDegrees: location.latitude,
            longitudeDegrees: location.longitude
        ).altitude

        let nearestHour = hourly.min { abs($0.date.timeIntervalSince(now)) < abs($1.date.timeIntervalSince(now)) }
        let matchedHour: HourlyWeatherPoint? = {
            guard let nearest = nearestHour, abs(nearest.date.timeIntervalSince(now)) <= 90 * 60 else { return nil }
            return nearest
        }()
        let cloudPct = matchedHour.map { $0.cloudCoverTotal.safeRoundedInt() }
        let lowCloudPct = matchedHour.map { $0.cloudCoverLow.safeRoundedInt() }

        let kp = spaceWeather?.kpIndex ?? 0.0
        let globalStatus = GeomagneticActivityStatus.from(kp: kp)

        // Fresh Earth-aligned solar wind coupling (Newell dPhi/dt when propagated speed + IMF are present,
        // otherwise sustained southward rolling Bz) gives a modest substorm confidence nudge.
        let bzFresh: Bool = {
            guard let sw = spaceWeather,
                  sw.effectiveRollingBzNt != nil || sw.newellCoupling != nil else { return false }
            if let obs = sw.imfObservedAt {
                return abs(now.timeIntervalSince(obs)) <= 45 * 60
            }
            return true
        }()
        let couplingBoost: Double = {
            guard bzFresh else { return 0.0 }
            if let newell = spaceWeather?.newellCoupling, newell.isFinite {
                if newell >= 12_000 { return 0.65 }
                if newell >= 6_500 { return 0.35 }
                if let bz = spaceWeather?.effectiveRollingBzNt, bz <= -5.0 { return 0.25 }
                return 0.0
            }
            guard let bz = spaceWeather?.effectiveRollingBzNt else { return 0.0 }
            if bz <= -10.0 { return 0.55 }
            if bz <= -5.0 { return 0.30 }
            return 0.0
        }()

        let effectiveKp = kp + couplingBoost
        let kpDelta = effectiveKp - horizonKp
        let kpTier: LocalAuroraTier = {
            guard spaceWeather != nil else { return .unlikely }
            if effectiveKp >= overheadKp || kpDelta >= 2.2 { return .active }
            if kpDelta >= 1.1 { return .likely }
            if kpDelta >= 0.0 { return .possible }
            if kpDelta >= -0.8 { return .low }
            return .unlikely
        }()

        let ovOverhead = spaceWeather?.ovationSample?.overheadProbability
        let ovHorizon = spaceWeather?.ovationSample?.horizonPeakProbability
        let ovationTier: LocalAuroraTier = {
            guard let ovOverhead, let ovHorizon else { return .unlikely }
            if ovOverhead >= 45 || ovHorizon >= 65 { return .active }
            if ovOverhead >= 25 || ovHorizon >= 40 { return .likely }
            if ovOverhead >= 10 || ovHorizon >= 18 { return .possible }
            if ovOverhead >= 4 || ovHorizon >= 8 { return .low }
            return .unlikely
        }()

        var combinedTier = max(kpTier, ovationTier)

        // Bright urban skyglow or bright Moon above horizon washes out faint low-horizon arcs.
        let moonWashout = (moon?.currentPosition.altitude ?? -10) > 0 && (moon?.illumination ?? 0) >= 0.70
        let heavySkyglow = location.bortleClass >= 8 || (location.bortleClass >= 7 && moonWashout)
        if heavySkyglow {
            if combinedTier == .low {
                combinedTier = .unlikely
            } else if combinedTier == .possible && kpDelta < 0.35 && (ovOverhead ?? 0) < 15 {
                combinedTier = .low
            }
        }

        // Gating override order: Daylight -> Twilight -> Heavy Cloud Cover
        let overrideReason: LocalAuroraVisibilityOverride? = {
            if sunAlt >= -6.0 {
                return .daylight
            }
            if sunAlt >= -12.0 {
                return .twilight
            }
            if let cloudPct, cloudPct >= 75 || (lowCloudPct ?? 0) >= 70 {
                return .cloudy(percent: cloudPct)
            }
            return nil
        }()

        let shortSite = location.name.split(separator: ",").first.map(String.init) ?? location.name
        let reqKpText = "~\(SpaceWeatherSnapshot.formattedKp(horizonKp))"
        let nowKpText = spaceWeather.map { SpaceWeatherSnapshot.formattedKp($0.kpIndex) } ?? "Kp —"

        let summaryCaption: String
        if let overrideReason {
            var parts = [
                "Global: \(globalStatus.shortLabel) (\(nowKpText))",
                "\(reqKpText) needed here",
                overrideReason.shortReason
            ]
            if let ovBest = spaceWeather?.ovationSample?.bestLocalProbability, ovBest > 0 {
                parts.append("OVATION \(ovBest)%")
            }
            summaryCaption = parts.joined(separator: " · ")
        } else {
            var parts = ["\(shortSite) needs \(reqKpText)"]
            if let ovOverhead, let ovHorizon {
                if ovOverhead >= 10 {
                    parts.append("OVATION \(ovOverhead)% overhead")
                } else if ovHorizon > 0 {
                    parts.append("OVATION \(ovHorizon)% \(GeomagneticLocationModel.shortCompassPoleward(geomagneticLatitude: geomagLat).lowercased())")
                } else {
                    parts.append("OVATION 0%")
                }
            } else {
                parts.append("Look \(direction)")
            }
            if let cloudPct {
                parts.append(cloudPct <= 35 ? "Clear (\(cloudPct)%)" : "\(cloudPct)% clouds")
            }
            summaryCaption = parts.joined(separator: " · ")
        }

        // Compact global NOAA/SWPC status + Earth-aligned IMF Bz / solar wind + separate Forecast Peak line
        var statusParts: [String] = []
        var forecastPeakCaption: String?
        let kpTrend = spaceWeather?.kpTrend(relativeTo: now)

        if let sw = spaceWeather {
            let statusWithThirds: String
            if globalStatus.gScaleCode != nil {
                statusWithThirds = "Global: \(globalStatus.shortLabel) (\(SpaceWeatherSnapshot.kpThirdsNotation(sw.kpIndex))) · \(SpaceWeatherSnapshot.formattedKp(sw.kpIndex))"
            } else {
                statusWithThirds = "Global: \(globalStatus.shortLabel) · \(SpaceWeatherSnapshot.formattedKp(sw.kpIndex))"
            }
            statusParts.append(statusWithThirds)

            if let bz = sw.effectiveRollingBzNt {
                let sign = bz >= 0 ? "+" : "−"
                let dir = bz <= -1.0 ? "south" : (bz >= 1.0 ? "north" : "neutral")
                statusParts.append(String(format: "Bz %@%.1f nT %@", sign, abs(bz), dir))
            }
            if let speed = sw.solarWindSpeedKms, speed.isFinite, speed > 0 {
                statusParts.append(String(format: "%.0f km/s", speed))
            }
            if let peak = sw.tonightPeakPoint(relativeTo: now) {
                let peakVal = max(sw.kpIndex, peak.kp)
                forecastPeakCaption = "Forecast Peak: \(SpaceWeatherSnapshot.formattedKp(peakVal)) (\(AstroTimeFormat.hour(peak.time, timeZone: tz)))"
            }
        } else {
            statusParts.append("Global: NOAA SWPC unavailable offline")
        }

        let globalStatusLine = statusParts.joined(separator: " · ")
        var combinedGlobalParts = statusParts
        if let forecastPeakCaption {
            combinedGlobalParts.append(forecastPeakCaption)
        }

        return LocalAuroraVisibility(
            potentialTier: combinedTier,
            overrideReason: overrideReason,
            geomagneticLatitude: geomagLat,
            horizonRequiredKp: horizonKp,
            overheadRequiredKp: overheadKp,
            viewingDirection: direction,
            currentKp: kp,
            globalStatus: globalStatus,
            ovationOverheadPercent: ovOverhead,
            ovationHorizonPercent: ovHorizon,
            cloudCoverPercent: cloudPct,
            solarAltitudeDeg: sunAlt,
            summaryCaption: summaryCaption,
            globalCaption: combinedGlobalParts.joined(separator: " · "),
            globalStatusLine: globalStatusLine,
            forecastPeakCaption: forecastPeakCaption,
            kpTrend: kpTrend
        )
    }
}

nonisolated struct SpaceWeatherSnapshot: Equatable, Codable, Sendable {
    let fetchedAt: Date
    let kpIndex: Double
    let sourceName: String
    let forecast: [KpForecastPoint]
    /// Timestamp of the displayed Kp reading (parsed from NOAA UTC `time_tag`).
    let kpObservedAt: Date?
    /// True when `kpIndex` comes from an observed or live-estimated planetary K-index; false if forecast fallback.
    let isObservedKp: Bool
    /// Explicit source classification (`3h Observed`, `Live Est.`, or `Forecast`).
    let kpSourceKind: KpSourceKind
    /// Real-time Solar Wind Interplanetary Magnetic Field Bz (GSM, nT). Negative = southward (aurora booster).
    let imfBzNt: Double?
    /// Sustained ~20-minute rolling average of IMF Bz (GSM, nT) from NOAA SWPC 1-min magnetometer feed.
    let imfBzRollingAvgNt: Double?
    /// Real-time Solar Wind total IMF Bt magnitude (nT).
    let imfBtNt: Double?
    /// Observation or Earth-arrival timestamp of the real-time/propagated solar wind reading.
    let imfObservedAt: Date?
    /// Bulk solar wind speed (km/s) from NOAA propagated L1 solar wind feed, when available.
    let solarWindSpeedKms: Double?
    /// Newell et al. (2007) magnetopause coupling indicator (`v^(4/3) * B_T^(2/3) * sin^(8/3)(theta_c/2)`).
    let newellCoupling: Double?
    /// True when solar wind telemetry is time-aligned to Earth arrival (`propagated-solar-wind-1-hour.json`).
    let isPropagatedSolarWind: Bool
    /// Optional location-sampled NOAA OVATION aurora probability (overhead + poleward horizon arc).
    let ovationSample: AuroraLocalSample?
    /// Current NOAA SWPC `noaa-scales.json` key `"0"` geomagnetic storm scale (`0...5`), when available.
    let noaaGScale: Int?
    /// Current NOAA SWPC `noaa-scales.json` key `"0"` geomagnetic storm text (e.g. `"none"`, `"minor"`).
    let noaaGScaleText: String?
    /// Unsuperseded geomagnetic SWPC bulletins parsed from `products/alerts.json` (alerts, warnings, newest watch).
    let bulletins: [NoaaGeomagneticBulletin]

    init(
        fetchedAt: Date,
        kpIndex: Double,
        sourceName: String,
        forecast: [KpForecastPoint] = [],
        kpObservedAt: Date? = nil,
        isObservedKp: Bool = true,
        kpSourceKind: KpSourceKind? = nil,
        imfBzNt: Double? = nil,
        imfBzRollingAvgNt: Double? = nil,
        imfBtNt: Double? = nil,
        imfObservedAt: Date? = nil,
        solarWindSpeedKms: Double? = nil,
        newellCoupling: Double? = nil,
        isPropagatedSolarWind: Bool = false,
        ovationSample: AuroraLocalSample? = nil,
        noaaGScale: Int? = nil,
        noaaGScaleText: String? = nil,
        bulletins: [NoaaGeomagneticBulletin] = []
    ) {
        self.fetchedAt = fetchedAt
        self.kpIndex = kpIndex
        self.sourceName = sourceName
        self.forecast = forecast
        self.kpObservedAt = kpObservedAt
        self.isObservedKp = isObservedKp
        self.kpSourceKind = kpSourceKind ?? (isObservedKp ? .observed3h : .forecast)
        self.imfBzNt = imfBzNt
        self.imfBzRollingAvgNt = imfBzRollingAvgNt
        self.imfBtNt = imfBtNt
        self.imfObservedAt = imfObservedAt
        self.solarWindSpeedKms = solarWindSpeedKms
        self.newellCoupling = newellCoupling
        self.isPropagatedSolarWind = isPropagatedSolarWind
        self.ovationSample = ovationSample
        self.noaaGScale = noaaGScale
        self.noaaGScaleText = noaaGScaleText
        self.bulletins = bulletins
    }

    enum CodingKeys: String, CodingKey {
        case fetchedAt, kpIndex, sourceName, forecast, kpObservedAt, isObservedKp, kpSourceKind,
             imfBzNt, imfBzRollingAvgNt, imfBtNt, imfObservedAt,
             solarWindSpeedKms, newellCoupling, isPropagatedSolarWind, ovationSample,
             noaaGScale, noaaGScaleText, bulletins
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.fetchedAt = try c.decode(Date.self, forKey: .fetchedAt)
        self.kpIndex = try c.decode(Double.self, forKey: .kpIndex)
        self.sourceName = try c.decode(String.self, forKey: .sourceName)
        self.forecast = try c.decodeIfPresent([KpForecastPoint].self, forKey: .forecast) ?? []
        self.kpObservedAt = try c.decodeIfPresent(Date.self, forKey: .kpObservedAt)
        let decodedObserved = try c.decodeIfPresent(Bool.self, forKey: .isObservedKp) ?? true
        self.isObservedKp = decodedObserved
        self.kpSourceKind = try c.decodeIfPresent(KpSourceKind.self, forKey: .kpSourceKind)
            ?? (decodedObserved ? .observed3h : .forecast)
        self.imfBzNt = try c.decodeIfPresent(Double.self, forKey: .imfBzNt)
        self.imfBzRollingAvgNt = try c.decodeIfPresent(Double.self, forKey: .imfBzRollingAvgNt)
        self.imfBtNt = try c.decodeIfPresent(Double.self, forKey: .imfBtNt)
        self.imfObservedAt = try c.decodeIfPresent(Date.self, forKey: .imfObservedAt)
        self.solarWindSpeedKms = try c.decodeIfPresent(Double.self, forKey: .solarWindSpeedKms)
        self.newellCoupling = try c.decodeIfPresent(Double.self, forKey: .newellCoupling)
        self.isPropagatedSolarWind = try c.decodeIfPresent(Bool.self, forKey: .isPropagatedSolarWind) ?? false
        self.ovationSample = try c.decodeIfPresent(AuroraLocalSample.self, forKey: .ovationSample)
        self.noaaGScale = try c.decodeIfPresent(Int.self, forKey: .noaaGScale)
        self.noaaGScaleText = try c.decodeIfPresent(String.self, forKey: .noaaGScaleText)
        self.bulletins = try c.decodeIfPresent([NoaaGeomagneticBulletin].self, forKey: .bulletins) ?? []
    }

    /// Returns a copy with an attached location-specific OVATION sample.
    func withOvationSample(_ sample: AuroraLocalSample?) -> SpaceWeatherSnapshot {
        SpaceWeatherSnapshot(
            fetchedAt: fetchedAt,
            kpIndex: kpIndex,
            sourceName: sourceName,
            forecast: forecast,
            kpObservedAt: kpObservedAt,
            isObservedKp: isObservedKp,
            kpSourceKind: kpSourceKind,
            imfBzNt: imfBzNt,
            imfBzRollingAvgNt: imfBzRollingAvgNt,
            imfBtNt: imfBtNt,
            imfObservedAt: imfObservedAt,
            solarWindSpeedKms: solarWindSpeedKms,
            newellCoupling: newellCoupling,
            isPropagatedSolarWind: isPropagatedSolarWind,
            ovationSample: sample,
            noaaGScale: noaaGScale,
            noaaGScaleText: noaaGScaleText,
            bulletins: bulletins
        )
    }

    /// Returns the 3-hour observed/forecast Kp bin containing `now` (`bin.time <= now < bin.time + 3h`).
    func currentThreeHourBin(at now: Date = Date()) -> KpForecastPoint? {
        forecast.last { bin in
            bin.time <= now && now < bin.time.addingTimeInterval(3 * 3600)
        }
    }

    /// Returns currently in-force geomagnetic SWPC bulletins sorted by severity and priority (alerts > warnings > watches).
    func inForceBulletins(at now: Date = Date()) -> [NoaaGeomagneticBulletin] {
        let priority: (NoaaBulletinKind) -> Int = { kind in
            switch kind {
            case .alert: return 3
            case .warning: return 2
            case .watch: return 1
            }
        }
        return bulletins
            .filter { $0.isInForce(at: now) }
            .sorted { lhs, rhs in
                let lhsScale = lhs.displayScale(at: now)
                let rhsScale = rhs.displayScale(at: now)
                if lhsScale != rhsScale { return lhsScale > rhsScale }
                if lhs.kind != rhs.kind { return priority(lhs.kind) > priority(rhs.kind) }
                return lhs.issueTime > rhs.issueTime
            }
    }

    /// Active G1–G5 geomagnetic storm, taking the higher of live Kp G-scale mapping
    /// (`4.67`+ = G1, etc.) and NOAA SWPC `noaa-scales.json` key `"0"` `G.Scale`.
    /// Returns `nil` when geomagnetic conditions are quiet (`G0` / none).
    var activeStorm: ActiveGeomagneticStorm? {
        let kpScale = GeomagneticActivityStatus.gScale(forKp: kpIndex)
        let swpcScale = max(0, min(5, noaaGScale ?? 0))
        return ActiveGeomagneticStorm(scale: max(kpScale, swpcScale))
    }

    /// Compact live local-relevance subtitle for the Tonight active G-class storm banner,
    /// e.g. `"Kp 4.7 · Cloudy here right now"` or `"Kp 5.0 · Possible looking north"`.
    func activeStormSubtitle(visibility: LocalAuroraVisibility) -> String {
        let kpText = Self.formattedKp(kpIndex)
        let poleward = GeomagneticLocationModel.shortCompassPoleward(
            geomagneticLatitude: visibility.geomagneticLatitude
        ).lowercased()

        let localNote: String
        if let override = visibility.overrideReason {
            switch override {
            case .daylight:
                localNote = "Daylight here right now"
            case .twilight:
                localNote = "Twilight here right now"
            case .cloudy:
                localNote = "Cloudy here right now"
            }
        } else {
            switch visibility.potentialTier {
            case .active:
                localNote = "Active overhead & \(poleward)"
            case .likely:
                localNote = "Likely looking \(poleward)"
            case .possible:
                localNote = "Possible looking \(poleward)"
            case .low:
                localNote = "Low chance looking \(poleward)"
            case .unlikely:
                localNote = "Unlikely at this latitude"
            }
        }
        return "\(kpText) · \(localNote)"
    }

    /// Returns 3-hour Kp bins covering recent observed context (~6h back) through the next 48 hours,
    /// reusing the already-fetched & backfilled `forecast` series without extra network calls.
    func kpTimeline48h(relativeTo now: Date = Date()) -> [KpForecastPoint] {
        guard !forecast.isEmpty else { return [] }
        let start = now.addingTimeInterval(-6 * 3600)
        let end = now.addingTimeInterval(48 * 3600)
        let sorted = forecast.sorted { $0.time < $1.time }
        let inWindow = sorted.filter { $0.time >= start && $0.time <= end }
        return inWindow.isEmpty ? Array(sorted.prefix(18)) : inWindow
    }

    /// Compact vertical scale for `KP TIMELINE (NEXT 48H)`:
    /// uses `0...6` when all bars are `<= 5.5` so `4.0` vs `4.7` heights stay clearly distinguishable,
    /// expanding smoothly to `0...9` whenever any bar exceeds `5.5`.
    static func kpTimelineYAxisMax(for points: [KpForecastPoint]) -> Double {
        let maxKp = points.map(\.kp).max() ?? 0.0
        return maxKp > 5.5 ? 9.0 : 6.0
    }

    /// Aggregates 3-hour Kp bins into 3 consecutive calendar days (today + next 2 days)
    /// in the active observing site's local timezone.
    static func threeDayOutlook(
        from points: [KpForecastPoint],
        referenceDate: Date = Date(),
        timeZone: TimeZone
    ) -> [DailyKpOutlook] {
        guard !points.isEmpty else { return [] }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone

        let todayStart = cal.startOfDay(for: referenceDate)
        var rows: [DailyKpOutlook] = []
        rows.reserveCapacity(3)

        for offset in 0..<3 {
            guard let dayStart = cal.date(byAdding: .day, value: offset, to: todayStart),
                  let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) else {
                continue
            }
            let dayPoints = points.filter { $0.time >= dayStart && $0.time < dayEnd }
            guard let minKp = dayPoints.map(\.kp).min(),
                  let maxKp = dayPoints.map(\.kp).max() else {
                continue
            }
            rows.append(DailyKpOutlook(
                dayStart: dayStart,
                minKp: minKp,
                maxKp: maxKp,
                sampleCount: dayPoints.count
            ))
        }
        return rows
    }

    func threeDayOutlook(relativeTo now: Date = Date(), timeZone: TimeZone) -> [DailyKpOutlook] {
        Self.threeDayOutlook(from: forecast, referenceDate: now, timeZone: timeZone)
    }

    /// Formats a fractional Kp value strictly to 1 decimal place (e.g. `4.33` -> `"4.3"`, `4.67` -> `"4.7"`).
    static func formattedKpValue(_ kp: Double) -> String {
        String(format: "%.1f", kp)
    }

    /// Formats a fractional Kp label strictly to 1 decimal place (e.g. `"Kp 4.3"`).
    static func formattedKp(_ kp: Double) -> String {
        "Kp \(formattedKpValue(kp))"
    }

    /// Maps decimal Kp (`0.0...9.0`) to NOAA's official thirds notation (`0o`, `4+`, `5−`, `5o`, ..., `9o`).
    static func kpThirdsNotation(_ kp: Double) -> String {
        let clamped = max(0.0, min(9.0, kp))
        let thirds = Int((clamped * 3.0).rounded())
        let remainder = thirds % 3
        let whole = thirds / 3
        switch remainder {
        case 0: return "\(whole)o"
        case 1: return "\(whole)+"
        default: return "\(whole + 1)−"
        }
    }

    var formattedKpValue: String {
        Self.formattedKpValue(kpIndex)
    }

    var formattedKp: String {
        Self.formattedKp(kpIndex)
    }

    var kpThirdsLabel: String {
        Self.kpThirdsNotation(kpIndex)
    }

    /// Computes short-range Kp momentum by comparing the current/next 3-hour bin
    /// against the following 6–12h forecast bins.
    func kpTrend(relativeTo now: Date = Date()) -> KpTrend? {
        guard !forecast.isEmpty else { return nil }
        let sorted = forecast.sorted { $0.time < $1.time }

        // Anchor on the current 3-hour bin (`now - 3h ... now`), or the next upcoming 3-hour bin.
        let currentOrNextBin = sorted.last(where: { $0.time <= now && $0.time > now.addingTimeInterval(-3 * 3600) })
            ?? sorted.first(where: { $0.time > now && $0.time <= now.addingTimeInterval(3 * 3600) })
            ?? sorted.min(by: { abs($0.time.timeIntervalSince(now)) < abs($1.time.timeIntervalSince(now)) })

        guard let anchor = currentOrNextBin else { return nil }
        let baselineKp = anchor.kp

        // Following 6–12h forecast bins after the anchor bin (typically +6h, +9h, +12h).
        var following = sorted.filter { pt in
            let dt = pt.time.timeIntervalSince(anchor.time)
            return dt >= 5.5 * 3600 && dt <= 12.5 * 3600
        }
        if following.isEmpty {
            following = sorted.filter { pt in
                let dt = pt.time.timeIntervalSince(anchor.time)
                return dt >= 2.5 * 3600 && dt <= 15.0 * 3600
            }
        }
        guard !following.isEmpty else { return nil }

        let followingAvg = following.reduce(0.0) { $0 + $1.kp } / Double(following.count)
        let followingPeak = following.map(\.kp).max() ?? followingAvg
        let delta = followingAvg - baselineKp

        if delta >= 0.5 || (followingPeak - baselineKp >= 1.0 && delta >= 0.25) {
            return .rising
        }
        if delta <= -0.5 {
            return .falling
        }
        if baselineKp >= 4.0 && followingAvg >= 4.0 {
            return .sustained
        }
        return .steady
    }

    /// Official NOAA SWPC / Space Weather Canada global geomagnetic status for the current Kp.
    var globalStatus: GeomagneticActivityStatus {
        GeomagneticActivityStatus.from(kp: kpIndex)
    }

    /// Best sustained Bz estimate: 20-minute rolling mean when available, otherwise latest instantaneous Bz.
    var effectiveRollingBzNt: Double? {
        imfBzRollingAvgNt ?? imfBzNt
    }

    /// Subtle readout caption clarifying 3h Observed, Live Est., or Forecast source.
    var kpSourceCaption: String {
        kpSourceKind.rawValue
    }

    /// True when the Kp observation timestamp is stale (> 4 hours old relative to `now`).
    func isKpStale(relativeTo now: Date = Date()) -> Bool {
        guard let obs = kpObservedAt else { return false }
        return now.timeIntervalSince(obs) > 4.0 * 3600.0
    }

    /// Site-local 12-hour AM/PM timestamp of the current Kp reading (converted from NOAA UTC).
    func kpLocalTimeLabel(timeZone: TimeZone? = nil) -> String? {
        kpObservedAt.map { AstroTimeFormat.time($0, timeZone: timeZone) }
    }

    /// Backwards-compatible default time label using system timezone.
    var kpLocalTimeLabel: String? {
        kpLocalTimeLabel(timeZone: nil)
    }

    /// True when the IMF Bz component is oriented southward enough to enhance auroral substorms.
    var isSouthwardBz: Bool {
        (effectiveRollingBzNt ?? 0) <= -3.0
    }

    /// Strong southward IMF coupling (Bz <= -5 nT) sustains auroral substorms.
    var isStronglySouthwardBz: Bool {
        (effectiveRollingBzNt ?? 0) <= -5.0
    }

    /// Compact short Bz string for pills (e.g. "Bz −5.2 nT").
    var bzShortLabel: String {
        guard let bz = effectiveRollingBzNt else { return "Bz —" }
        let sign = bz >= 0 ? "+" : "−"
        return String(format: "Bz %@%.1f nT", sign, abs(bz))
    }

    /// Peak predicted forecast point across tonight's 24-hour window (from -3h to +21h relative to `now`).
    func tonightPeakPoint(relativeTo now: Date = Date()) -> KpForecastPoint? {
        let windowStart = now.addingTimeInterval(-3 * 3600)
        let windowEnd = now.addingTimeInterval(21 * 3600)
        let tonightPoints = forecast.filter { $0.time >= windowStart && $0.time <= windowEnd }
        return tonightPoints.max(by: { $0.kp < $1.kp })
    }

    /// Peak predicted Kp across tonight's 24-hour window.
    func tonightPeakKp(relativeTo now: Date = Date()) -> Double {
        max(kpIndex, tonightPeakPoint(relativeTo: now)?.kp ?? kpIndex)
    }
}

nonisolated struct WeatherForecast: Equatable, Codable, Sendable {
    let fetchedAt: Date
    let sourceName: String
    let elevationMeters: Double?
    let hourly: [HourlyWeatherPoint]
    let daily: [DailyNightForecast]
    let spaceWeather: SpaceWeatherSnapshot?
    let sevenTimerAvailable: Bool
    let timeZoneIdentifier: String?

    init(
        fetchedAt: Date,
        sourceName: String,
        elevationMeters: Double?,
        hourly: [HourlyWeatherPoint],
        daily: [DailyNightForecast] = [],
        spaceWeather: SpaceWeatherSnapshot?,
        sevenTimerAvailable: Bool,
        timeZoneIdentifier: String? = nil
    ) {
        self.fetchedAt = fetchedAt
        self.sourceName = sourceName
        self.elevationMeters = elevationMeters
        self.hourly = hourly
        self.daily = daily
        self.spaceWeather = spaceWeather
        self.sevenTimerAvailable = sevenTimerAvailable
        self.timeZoneIdentifier = timeZoneIdentifier
    }

    enum CodingKeys: String, CodingKey {
        case fetchedAt, sourceName, elevationMeters, hourly, daily, spaceWeather, sevenTimerAvailable, timeZoneIdentifier
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.fetchedAt = try c.decode(Date.self, forKey: .fetchedAt)
        self.sourceName = try c.decode(String.self, forKey: .sourceName)
        self.elevationMeters = try c.decodeIfPresent(Double.self, forKey: .elevationMeters)
        self.hourly = try c.decode([HourlyWeatherPoint].self, forKey: .hourly)
        self.daily = try c.decodeIfPresent([DailyNightForecast].self, forKey: .daily) ?? []
        self.spaceWeather = try c.decodeIfPresent(SpaceWeatherSnapshot.self, forKey: .spaceWeather)
        self.sevenTimerAvailable = try c.decode(Bool.self, forKey: .sevenTimerAvailable)
        self.timeZoneIdentifier = try c.decodeIfPresent(String.self, forKey: .timeZoneIdentifier)
    }

    func points(in window: DateInterval) -> [HourlyWeatherPoint] {
        hourly.filter { $0.date >= window.start.addingTimeInterval(-1800) && $0.date <= window.end.addingTimeInterval(1800) }
    }

    func closest(to date: Date) -> HourlyWeatherPoint? {
        hourly.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }

    func withSpaceWeather(_ spaceWeather: SpaceWeatherSnapshot?) -> WeatherForecast {
        WeatherForecast(
            fetchedAt: fetchedAt,
            sourceName: sourceName,
            elevationMeters: elevationMeters,
            hourly: hourly,
            daily: daily,
            spaceWeather: spaceWeather,
            sevenTimerAvailable: sevenTimerAvailable,
            timeZoneIdentifier: timeZoneIdentifier
        )
    }
}

nonisolated struct CachedLocationForecast: Codable, Sendable {
    let locationId: String
    let cachedAt: Date
    let forecast: WeatherForecast
    /// End of the astro night (morning dawn UTC) active when this snapshot was cached.
    /// Once `now >= astroNightEndUTC`, last night's hero score/window is expired and must roll forward.
    let astroNightEndUTC: Date?
    /// Geographic coordinates when cached so a moving `"current-gps"` site never reuses another city's weather.
    let latitude: Double?
    let longitude: Double?

    init(
        locationId: String,
        cachedAt: Date,
        forecast: WeatherForecast,
        astroNightEndUTC: Date? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil
    ) {
        self.locationId = locationId
        self.cachedAt = cachedAt
        self.forecast = forecast
        self.astroNightEndUTC = astroNightEndUTC
        self.latitude = latitude
        self.longitude = longitude
    }

    enum CodingKeys: String, CodingKey {
        case locationId, cachedAt, forecast, astroNightEndUTC, latitude, longitude
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.locationId = try c.decode(String.self, forKey: .locationId)
        self.cachedAt = try c.decode(Date.self, forKey: .cachedAt)
        self.forecast = try c.decode(WeatherForecast.self, forKey: .forecast)
        self.astroNightEndUTC = try c.decodeIfPresent(Date.self, forKey: .astroNightEndUTC)
        self.latitude = try c.decodeIfPresent(Double.self, forKey: .latitude)
        self.longitude = try c.decodeIfPresent(Double.self, forKey: .longitude)
    }

    /// Returns false if this cached forecast belongs to a noticeably different coordinate (> ~5 km away).
    func matches(location: ObservingLocation, maxDistanceKm: Double = 5.0) -> Bool {
        guard let lat = latitude, let lon = longitude else {
            // Legacy cache entries without coordinates are still valid for named fixed sites,
            // but not trusted for the mutable `"current-gps"` key.
            return !location.isCurrentLocation
        }
        let dLatKm = (lat - location.latitude) * 111.0
        let avgLatRad = ((lat + location.latitude) * 0.5) * .pi / 180.0
        let dLonKm = (lon - location.longitude) * 111.0 * cos(avgLatRad)
        return hypot(dLatKm, dLonKm) <= maxDistanceKm
    }

    /// Returns true when the astro night active at `cachedAt` has already passed its morning dawn.
    func isAstroNightExpired(for location: ObservingLocation, at now: Date = Date()) -> Bool {
        if let end = astroNightEndUTC {
            return now >= end
        }
        // Legacy cache entry without `astroNightEndUTC`: compute the dawn of the night active when cached.
        var calendar = location.localCalendar
        if let tzID = forecast.timeZoneIdentifier, let tz = TimeZone(identifier: tzID) {
            calendar.timeZone = tz
        }
        let cachedNight = AstronomyEngine.activeAstroNight(
            for: cachedAt,
            latitudeDegrees: location.latitude,
            longitudeDegrees: location.longitude,
            calendar: calendar
        )
        return now >= cachedNight.astroNightEndUTC
    }
}
