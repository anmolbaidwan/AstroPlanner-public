import Foundation
import Observation
import SwiftUI
import UIKit

enum MissionControlTab: String, CaseIterable, Identifiable, Hashable {
    case tonight
    case aurora
    case sevenDay
    case sites

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tonight: "Tonight"
        case .aurora: "Aurora"
        case .sevenDay: "7-Day"
        case .sites: "Sites"
        }
    }

    var systemImage: String {
        switch self {
        case .tonight: "moon.stars.fill"
        case .aurora: "sparkles"
        case .sevenDay: "calendar"
        case .sites: "mappin.and.ellipse"
        }
    }
}

enum AuroraHemisphere: String, CaseIterable, Identifiable, Hashable {
    case north
    case south

    var id: String { rawValue }

    var isNorth: Bool {
        self == .north
    }

    var buttonTitle: String {
        switch self {
        case .north: "Live North"
        case .south: "Live South"
        }
    }

    var subtitle: String {
        switch self {
        case .north: "Northern Hemisphere"
        case .south: "Southern Hemisphere"
        }
    }
}

nonisolated struct TVNightHourlySample: Identifiable, Equatable, Sendable {
    var id: Date { date }
    let date: Date
    let score: Int
    let cloudCoverPercent: Double
    let windSpeedKph: Double
    let dewSpreadC: Double
    let seeingIndex: Int?
    let cloudSpread: Double?

    init(
        date: Date,
        score: Int,
        cloudCoverPercent: Double,
        windSpeedKph: Double,
        dewSpreadC: Double,
        seeingIndex: Int?,
        cloudSpread: Double? = nil
    ) {
        self.date = date
        self.score = score
        self.cloudCoverPercent = cloudCoverPercent
        self.windSpeedKph = windSpeedKph
        self.dewSpreadC = dewSpreadC
        self.seeingIndex = seeingIndex
        self.cloudSpread = cloudSpread
    }

    var hasCloudModelDisagreement: Bool {
        guard let cloudSpread else { return false }
        return cloudSpread >= HourlyWeatherPoint.modelDisagreementSpreadThreshold
    }
}

enum TVSpaceWeatherPalette {
    static func statusColor(for status: GeomagneticActivityStatus, nightVision nv: Bool) -> Color {
        if nv {
            switch status {
            case .g1Minor, .g2Moderate, .g3Strong, .g4Severe, .g5Extreme:
                return AstroTheme.redPrimary
            case .active, .unsettled:
                return AstroTheme.redSecondary
            case .quiet:
                return AstroTheme.redTertiary
            }
        }
        switch status {
        case .quiet: return AstroTheme.mutedSlate
        case .unsettled: return AstroTheme.secondaryText(nightVision: false)
        case .active: return AstroTheme.instrumentCyan
        case .g1Minor: return AstroTheme.amberMarginal
        case .g2Moderate: return AstroTheme.tierPoor
        case .g3Strong, .g4Severe, .g5Extreme: return AstroTheme.tierTerrible
        }
    }

    static func gScaleColor(_ scale: Int, nightVision nv: Bool) -> Color {
        if nv {
            return scale >= 1 ? AstroTheme.redPrimary : AstroTheme.redSecondary
        }
        switch scale {
        case 1: return AstroTheme.amberMarginal
        case 2: return AstroTheme.tierPoor
        case 3: return AstroTheme.tierTerrible
        case 4: return Color(red: 0.94, green: 0.22, blue: 0.34)
        case 5...: return Color(red: 0.92, green: 0.24, blue: 0.62)
        default: return AstroTheme.instrumentCyan
        }
    }

    static func localAuroraColor(for visibility: LocalAuroraVisibility, nightVision nv: Bool) -> Color {
        if nv {
            if visibility.isBlocked { return AstroTheme.redTertiary }
            switch visibility.potentialTier {
            case .active, .likely: return AstroTheme.redPrimary
            case .possible: return AstroTheme.redSecondary
            case .low, .unlikely: return AstroTheme.redTertiary
            }
        }
        if visibility.isBlocked {
            return AstroTheme.mutedSlate
        }
        switch visibility.potentialTier {
        case .active: return AstroTheme.tierExcellent
        case .likely: return AstroTheme.tierGood
        case .possible: return AstroTheme.instrumentCyan
        case .low: return AstroTheme.amberMarginal
        case .unlikely: return AstroTheme.mutedSlate
        }
    }

    static func kpTimelineBarColor(for kp: Double, isPeak: Bool, nightVision nv: Bool) -> Color {
        let status = GeomagneticActivityStatus.from(kp: kp)
        if nv {
            return (status.gScaleLevel >= 1 || isPeak) ? AstroTheme.redPrimary : AstroTheme.redSecondary
        }
        if status.gScaleLevel >= 1 {
            return statusColor(for: status, nightVision: false)
        }
        if isPeak {
            return AstroTheme.amberMarginal
        }
        return AstroTheme.instrumentCyan
    }

    static func bzToneColor(_ tone: LiveSolarWindSnapshot.MetricTone, nightVision nv: Bool) -> Color {
        if nv {
            switch tone {
            case .strong, .favorable: return AstroTheme.redPrimary
            case .elevated, .mild: return AstroTheme.redSecondary
            case .quiet: return AstroTheme.redTertiary
            }
        }
        switch tone {
        case .strong: return AstroTheme.tierExcellent
        case .favorable: return AstroTheme.tierGood
        case .elevated, .mild: return AstroTheme.instrumentCyan
        case .quiet: return AstroTheme.mutedSlate
        }
    }

    static func solarWindToneColor(_ tone: LiveSolarWindSnapshot.MetricTone, nightVision nv: Bool) -> Color {
        if nv {
            switch tone {
            case .strong, .favorable: return AstroTheme.redPrimary
            case .elevated, .mild: return AstroTheme.redSecondary
            case .quiet: return AstroTheme.redTertiary
            }
        }
        switch tone {
        case .strong: return AstroTheme.amberMarginal
        case .favorable: return AstroTheme.tierGood
        case .elevated: return AstroTheme.instrumentCyan
        case .mild: return AstroTheme.secondaryText(nightVision: false)
        case .quiet: return AstroTheme.mutedSlate
        }
    }
}

/// Direct tvOS view model calling shared weather, astronomy, and space-weather services.
/// Preserves NOAA cooldowns (3 min fast / 10 min slow), unified dark-window Moon illumination,
/// canonical NightScorer scoring, and TonightStormBanner / kpTimelineYAxisMax parity.
@Observable
final class MissionControlViewModel {
    private let weatherService: any WeatherProviding
    private let spaceWeatherService: any SpaceWeatherProviding
    private let auroraOvalService: AuroraOvalService

    private var activeLocationID: String?
    private var activeRequestToken = UUID()
    private var hemisphereRequestToken = UUID()

    private(set) var forecast: WeatherForecast?
    private(set) var spaceWeather: SpaceWeatherSnapshot?
    private(set) var solarWind: LiveSolarWindSnapshot?
    private(set) var ovalMetadata: AuroraOvalMetadata?
    private(set) var ovalImage: UIImage?
    private(set) var selectedHemisphere: AuroraHemisphere = .north

    private(set) var activeNight: AstroNightContext?
    private(set) var moon: MoonInfo?
    /// Canonical lunar illumination (0...1) evaluated at tonight's dark-window midpoint via
    /// `NightScorer.darkWindowMoonIllumination` so Hero, Tonight factors, Darkness strip,
    /// and the 7-Day `Tonight` card always report the exact same percentage.
    private(set) var tonightMoonIllumination: Double?
    private(set) var moonlessDarkHours: Double = 0
    private(set) var nightSummary: NightConditionsSummary?
    private(set) var tonightHourlySamples: [TVNightHourlySample] = []
    private(set) var localAurora: LocalAuroraVisibility?
    private(set) var stormBanner: TonightStormBanner?
    private(set) var kpTimeline48h: [KpForecastPoint] = []
    private(set) var kpYAxisMax: Double = 6.0
    private(set) var threeDayKpOutlook: [DailyKpOutlook] = []
    private(set) var inForceBulletins: [NoaaGeomagneticBulletin] = []
    private(set) var dailyNights: [DailyNightForecast] = []

    private(set) var lastWeatherUpdatedAt: Date?
    private(set) var lastSpaceWeatherUpdatedAt: Date?
    private(set) var isRefreshing = false
    private(set) var isSwitchingHemisphere = false
    private(set) var errorMessage: String?

    init(
        spaceWeatherService: any SpaceWeatherProviding = SpaceWeatherService(),
        auroraOvalService: AuroraOvalService = .shared,
        weatherService: (any WeatherProviding)? = nil
    ) {
        self.spaceWeatherService = spaceWeatherService
        self.auroraOvalService = auroraOvalService
        self.weatherService = weatherService ?? CombinedAstroWeatherService(
            spaceWeather: spaceWeatherService,
            auroraOval: auroraOvalService
        )
    }

    var tonightMoonIlluminationPercent: Int? {
        if let tonightMoonIllumination {
            return (tonightMoonIllumination * 100).safeRoundedInt()
        }
        return moon?.illuminationPercent
    }

    var selectedSiteTimeZone: TimeZone {
        if let tzID = forecast?.timeZoneIdentifier, let tz = TimeZone(identifier: tzID) {
            return tz
        }
        return .current
    }

    func siteTimeZone(for location: ObservingLocation?) -> TimeZone {
        if let tzID = forecast?.timeZoneIdentifier, let tz = TimeZone(identifier: tzID) {
            return tz
        }
        return location?.localTimeZone ?? .current
    }

    func clearSiteSpecificData() {
        activeRequestToken = UUID()
        activeLocationID = nil
        forecast = nil
        activeNight = nil
        moon = nil
        tonightMoonIllumination = nil
        moonlessDarkHours = 0
        nightSummary = nil
        tonightHourlySamples = []
        localAurora = nil
        stormBanner = nil
        dailyNights = []
        lastWeatherUpdatedAt = nil
        errorMessage = nil
        recomputeGlobalSpaceWeatherDerived(timeZone: .current, now: Date())
    }

    func refreshGlobalSpaceWeather(force: Bool, now: Date = Date()) async {
        let token = UUID()
        activeRequestToken = token
        let targetHemisphere = selectedHemisphere

        if ovalImage == nil,
           let cachedImage = auroraOvalService.cachedPolarOvalImage(northernHemisphere: targetHemisphere.isNorth) {
            ovalImage = cachedImage
        }
        if ovalMetadata == nil, let cachedMeta = auroraOvalService.cachedMetadata() {
            ovalMetadata = cachedMeta
        }
        if spaceWeather == nil, let cachedSW = spaceWeatherService.cachedSnapshot() {
            spaceWeather = cachedSW
            recomputeGlobalSpaceWeatherDerived(timeZone: .current, now: now)
        }

        isRefreshing = true
        errorMessage = nil
        defer {
            if activeRequestToken == token {
                isRefreshing = false
            }
        }

        async let swTask: SpaceWeatherSnapshot? = try? await spaceWeatherService.fetchCurrentKp(forceRefresh: force, now: now)
        async let solarWindTask = spaceWeatherService.fetchLiveSolarWindL1(forceRefresh: force, now: now)
        async let ovalMetaTask: AuroraOvalMetadata? = try? await auroraOvalService.fetchMetadata(forceRefresh: force, now: now)
        async let ovalImageTask: UIImage? = try? await auroraOvalService.fetchPolarOvalImage(
            northernHemisphere: targetHemisphere.isNorth,
            forceRefresh: force,
            now: now
        )

        let fetchedSW = await swTask
        let fetchedSolarWind = await solarWindTask
        let fetchedOvalMeta = await ovalMetaTask
        let fetchedOvalImage = await ovalImageTask

        guard !Task.isCancelled, activeRequestToken == token else { return }

        if let fetchedSW {
            spaceWeather = fetchedSW
            spaceWeatherService.storeCachedSnapshot(fetchedSW)
            lastSpaceWeatherUpdatedAt = fetchedSW.fetchedAt
        }
        if let fetchedSolarWind {
            solarWind = fetchedSolarWind
        }
        if let fetchedOvalMeta {
            ovalMetadata = fetchedOvalMeta
        }
        if let fetchedOvalImage, selectedHemisphere == targetHemisphere {
            ovalImage = fetchedOvalImage
        }

        recomputeGlobalSpaceWeatherDerived(timeZone: .current, now: Date())
    }

    func refresh(for location: ObservingLocation, force: Bool, now: Date = Date()) async {
        let token = UUID()
        activeRequestToken = token

        let locationChanged = activeLocationID != location.id
        if locationChanged {
            activeLocationID = location.id
            selectedHemisphere = location.latitude >= 0 ? .north : .south
            // Clear stale site-specific weather while keeping cached space weather/oval warm.
            forecast = nil
            nightSummary = nil
            tonightHourlySamples = []
            dailyNights = []
            recomputeAstronomy(for: location, now: now)
            if let cachedImage = auroraOvalService.cachedPolarOvalImage(northernHemisphere: selectedHemisphere.isNorth) {
                ovalImage = cachedImage
            }
            if let cachedMeta = auroraOvalService.cachedMetadata() {
                ovalMetadata = cachedMeta
            }
            if let cachedSW = spaceWeather ?? spaceWeatherService.cachedSnapshot() {
                spaceWeather = cachedSW
                recomputeSpaceWeatherDerived(for: location, now: now)
            }
        }

        let targetHemisphere = selectedHemisphere
        isRefreshing = true
        errorMessage = nil

        defer {
            if activeRequestToken == token {
                isRefreshing = false
            }
        }

        let coord = location.coordinate
        async let weatherResult: Result<WeatherForecast, Error> = {
            do {
                let value = try await weatherService.fetchForecast(
                    for: coord,
                    forceRefreshSpaceWeather: force
                )
                return .success(value)
            } catch {
                return .failure(error)
            }
        }()
        async let solarWindTask = spaceWeatherService.fetchLiveSolarWindL1(forceRefresh: force, now: now)
        async let ovalMetaTask: (metadata: AuroraOvalMetadata, sample: AuroraLocalSample)? = try? await auroraOvalService.fetchMetadataAndLocalSample(
            latitude: location.latitude,
            longitude: location.longitude,
            forceRefresh: force,
            now: now
        )
        async let ovalImageTask: UIImage? = try? await auroraOvalService.fetchPolarOvalImage(
            northernHemisphere: targetHemisphere.isNorth,
            forceRefresh: force,
            now: now
        )

        let fetchedWeather = await weatherResult
        let fetchedSolarWind = await solarWindTask
        let fetchedOvalMeta = await ovalMetaTask
        let fetchedOvalImage = await ovalImageTask

        guard !Task.isCancelled, activeRequestToken == token else { return }

        var latestError: String?

        switch fetchedWeather {
        case .success(let newForecast):
            forecast = newForecast
            lastWeatherUpdatedAt = newForecast.fetchedAt
            if var sw = newForecast.spaceWeather {
                if let sample = fetchedOvalMeta?.sample {
                    sw = sw.withOvationSample(sample)
                }
                spaceWeather = sw
                spaceWeatherService.storeCachedSnapshot(sw)
                lastSpaceWeatherUpdatedAt = sw.fetchedAt
            }
        case .failure(let error):
            latestError = error.localizedDescription
            // Fall back to direct space weather refresh so Aurora stays live even if weather times out.
            if let fallbackSW = try? await spaceWeatherService.fetchCurrentKp(forceRefresh: force, now: now) {
                let enriched = fetchedOvalMeta.map { fallbackSW.withOvationSample($0.sample) } ?? fallbackSW
                spaceWeather = enriched
                spaceWeatherService.storeCachedSnapshot(enriched)
                lastSpaceWeatherUpdatedAt = enriched.fetchedAt
            }
        }

        if let fetchedSolarWind {
            solarWind = fetchedSolarWind
        }
        if let fetchedOvalMeta {
            ovalMetadata = fetchedOvalMeta.metadata
            if let currentSW = spaceWeather {
                spaceWeather = currentSW.withOvationSample(fetchedOvalMeta.sample)
            }
        }
        if let fetchedOvalImage, selectedHemisphere == targetHemisphere {
            ovalImage = fetchedOvalImage
        }

        errorMessage = latestError
        recomputeAllDerived(for: location, now: Date())
    }

    func switchHemisphere(
        _ hemisphere: AuroraHemisphere,
        for location: ObservingLocation? = nil,
        now: Date = Date()
    ) async {
        selectedHemisphere = hemisphere
        if let cached = auroraOvalService.cachedPolarOvalImage(northernHemisphere: hemisphere.isNorth) {
            ovalImage = cached
        }

        let token = UUID()
        hemisphereRequestToken = token
        isSwitchingHemisphere = true
        defer {
            if hemisphereRequestToken == token {
                isSwitchingHemisphere = false
            }
        }

        if let fetched = try? await auroraOvalService.fetchPolarOvalImage(
            northernHemisphere: hemisphere.isNorth,
            forceRefresh: false,
            now: now
        ) {
            guard !Task.isCancelled, hemisphereRequestToken == token, selectedHemisphere == hemisphere else { return }
            ovalImage = fetched
        }
    }

    /// Computes canonical dark-window hourly scores for a focused 7-day night card.
    func hourlyBreakdown(
        for night: DailyNightForecast,
        location: ObservingLocation
    ) -> [TVNightHourlySample] {
        guard let forecast else { return [] }
        let tz = siteTimeZone(for: location)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz

        let twilight = AstronomyEngine.twilightSchedule(
            forNightStartingOn: night.nightDate,
            latitudeDegrees: location.latitude,
            longitudeDegrees: location.longitude,
            calendar: cal
        )
        return buildHourlySamples(
            from: forecast.hourly,
            twilight: twilight,
            fallbackMoonIllumination: night.moonIllumination,
            location: location
        )
    }

    /// Computes derived night/aurora/storm state directly using shared models (also used by unit tests).
    func applySnapshotForTesting(
        location: ObservingLocation,
        forecast: WeatherForecast?,
        spaceWeather: SpaceWeatherSnapshot?,
        now: Date = Date()
    ) {
        self.activeLocationID = location.id
        self.forecast = forecast
        self.spaceWeather = spaceWeather ?? forecast?.spaceWeather
        self.lastWeatherUpdatedAt = forecast?.fetchedAt
        self.lastSpaceWeatherUpdatedAt = self.spaceWeather?.fetchedAt
        recomputeAllDerived(for: location, now: now)
    }

    static func currentKpSlotID(in points: [KpForecastPoint], now: Date) -> Date? {
        if let active = points.last(where: { $0.time <= now && $0.time.addingTimeInterval(3 * 3600) > now }) {
            return active.id
        }
        if let nearest = points.min(by: { abs($0.time.timeIntervalSince(now)) < abs($1.time.timeIntervalSince(now)) }),
           abs(nearest.time.timeIntervalSince(now)) <= 3 * 3600 {
            return nearest.id
        }
        return nil
    }

    // MARK: - Derived Telemetry Computations

    private func recomputeAllDerived(for location: ObservingLocation, now: Date) {
        recomputeAstronomy(for: location, now: now)
        recomputeNightConditions(for: location, now: now)
        recomputeSpaceWeatherDerived(for: location, now: now)
    }

    private func recomputeAstronomy(for location: ObservingLocation, now: Date) {
        let tz = siteTimeZone(for: location)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz

        let night = AstronomyEngine.activeAstroNight(
            for: now,
            latitudeDegrees: location.latitude,
            longitudeDegrees: location.longitude,
            calendar: cal
        )
        let moonInfo = AstronomyEngine.moonInfo(
            for: now,
            latitudeDegrees: location.latitude,
            longitudeDegrees: location.longitude,
            twilight: night.twilight,
            calendar: cal
        )
        activeNight = night
        moon = moonInfo
        tonightMoonIllumination = NightScorer.darkWindowMoonIllumination(
            for: night.twilight,
            fallback: moonInfo.illumination
        )
        moonlessDarkHours = estimateMoonlessDarkHours(
            twilight: night.twilight,
            location: location
        )
    }

    private func recomputeNightConditions(for location: ObservingLocation, now: Date) {
        guard let forecast, let night = activeNight, let moonInfo = moon else {
            nightSummary = nil
            tonightHourlySamples = []
            dailyNights = []
            return
        }

        let canonicalMoon = tonightMoonIllumination
            ?? NightScorer.darkWindowMoonIllumination(for: night.twilight, fallback: moonInfo.illumination)
        tonightMoonIllumination = canonicalMoon

        nightSummary = NightScorer.evaluate(
            twilight: night.twilight,
            moon: moonInfo,
            weather: forecast,
            moonlessDarkHours: moonlessDarkHours,
            latitudeDegrees: location.latitude,
            longitudeDegrees: location.longitude
        )

        tonightHourlySamples = buildHourlySamples(
            from: forecast.hourly,
            twilight: night.twilight,
            fallbackMoonIllumination: canonicalMoon,
            location: location
        )

        let tz = siteTimeZone(for: location)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz

        // Normalize Tonight's entry in the 7-day list to use the exact same canonical dark-window
        // moon illumination so Hero, Tonight factors, Darkness strip, and 7-Day `Tonight` match 100%.
        var nights = Array(forecast.daily.prefix(7))
        if let first = nights.first, cal.isDate(first.nightDate, inSameDayAs: night.eveningDay) {
            nights[0] = DailyNightForecast(
                nightDate: first.nightDate,
                cloudCoverPercent: first.cloudCoverPercent,
                avgWindKph: first.avgWindKph,
                minTempC: first.minTempC,
                minDewSpreadC: first.minDewSpreadC,
                precipitationChance: first.precipitationChance,
                moonIllumination: canonicalMoon,
                moonPhaseName: first.moonPhaseName,
                moonSystemImage: first.moonSystemImage,
                peakSeeingIndex: first.peakSeeingIndex,
                isSeeingEstimated: first.isSeeingEstimated,
                score: first.score,
                usesNauticalFallback: first.usesNauticalFallback,
                darknessStart: first.darknessStart,
                darknessEnd: first.darknessEnd
            )
        }
        dailyNights = nights
    }

    private func recomputeSpaceWeatherDerived(for location: ObservingLocation, now: Date) {
        let tz = siteTimeZone(for: location)
        let hourly = forecast?.hourly ?? []
        let visibility = LocalAuroraVisibility.evaluate(
            spaceWeather: spaceWeather,
            location: location,
            hourly: hourly,
            moon: moon,
            now: now,
            timeZone: tz
        )
        localAurora = visibility

        let nightInterval: DateInterval? = activeNight.map {
            DateInterval(start: $0.astroNightStartUTC, end: max($0.astroNightStartUTC, $0.astroNightEndUTC))
        }
        stormBanner = TonightStormBanner.evaluate(
            spaceWeather: spaceWeather,
            visibility: visibility,
            astroNight: nightInterval,
            now: now,
            timeZone: tz
        )

        recomputeGlobalSpaceWeatherDerived(timeZone: tz, now: now)
    }

    private func recomputeGlobalSpaceWeatherDerived(timeZone: TimeZone, now: Date) {
        let points = spaceWeather?.kpTimeline48h(relativeTo: now) ?? []
        kpTimeline48h = points
        kpYAxisMax = SpaceWeatherSnapshot.kpTimelineYAxisMax(for: points)
        threeDayKpOutlook = spaceWeather?.threeDayOutlook(relativeTo: now, timeZone: timeZone) ?? []
        inForceBulletins = spaceWeather?.inForceBulletins(at: now) ?? []
    }

    private func buildHourlySamples(
        from hourly: [HourlyWeatherPoint],
        twilight: TwilightSchedule,
        fallbackMoonIllumination: Double,
        location: ObservingLocation
    ) -> [TVNightHourlySample] {
        let points = NightScorer.darkWindowPoints(
            from: hourly,
            twilight: twilight,
            latitudeDegrees: location.latitude,
            longitudeDegrees: location.longitude
        )
        guard !points.isEmpty else { return [] }

        let scoringMoon = NightScorer.darkWindowMoonIllumination(
            for: twilight,
            fallback: fallbackMoonIllumination
        )

        return points
            .sorted { $0.date < $1.date }
            .map { pt in
                let score = NightScorer.scoreHour(
                    pt,
                    twilight: twilight,
                    moonIllumination: scoringMoon,
                    latitudeDegrees: location.latitude,
                    longitudeDegrees: location.longitude
                )
                return TVNightHourlySample(
                    date: pt.date,
                    score: score,
                    cloudCoverPercent: pt.cloudCoverTotal,
                    windSpeedKph: pt.windSpeedKph,
                    dewSpreadC: pt.dewSpreadC,
                    seeingIndex: pt.seeingIndex,
                    cloudSpread: pt.cloudSpread
                )
            }
    }

    private func estimateMoonlessDarkHours(
        twilight: TwilightSchedule,
        location: ObservingLocation
    ) -> Double {
        guard let window = twilight.effectiveImagingWindow, window.duration > 0 else { return 0 }
        let stepSeconds: TimeInterval = 15 * 60
        var darkMoonlessSeconds: TimeInterval = 0
        var cursor = window.start
        while cursor < window.end {
            let chunkEnd = min(window.end, cursor.addingTimeInterval(stepSeconds))
            let mid = cursor.addingTimeInterval(chunkEnd.timeIntervalSince(cursor) / 2.0)
            let moonAlt = AstronomyEngine.moonPosition(
                for: mid,
                latitudeDegrees: location.latitude,
                longitudeDegrees: location.longitude
            ).altitude
            if moonAlt <= 0 {
                darkMoonlessSeconds += chunkEnd.timeIntervalSince(cursor)
            }
            cursor = chunkEnd
        }
        return darkMoonlessSeconds / 3600.0
    }
}
