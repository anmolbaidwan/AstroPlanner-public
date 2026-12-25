import CoreLocation
import Foundation

nonisolated protocol WeatherProviding: Sendable {
    func fetchForecast(for coordinate: CLLocationCoordinate2D) async throws -> WeatherForecast
    func fetchForecast(
        for coordinate: CLLocationCoordinate2D,
        forceRefreshSpaceWeather: Bool
    ) async throws -> WeatherForecast
}

extension WeatherProviding {
    func fetchForecast(
        for coordinate: CLLocationCoordinate2D,
        forceRefreshSpaceWeather: Bool
    ) async throws -> WeatherForecast {
        try await fetchForecast(for: coordinate)
    }
}

nonisolated enum WeatherServiceError: LocalizedError {
    case invalidURL
    case badResponse(Int)
    case decodingFailed

    var errorDescription: String? {
        switch self {
        case .invalidURL: "Invalid forecast URL."
        case .badResponse(let code): "Weather service HTTP \(code)."
        case .decodingFailed: "Unable to decode forecast response."
        }
    }
}

/// Coordinates concurrent `async/await` calls to Open-Meteo (14-day hourly + nightly forecasts),
/// 7Timer! ASTRO (seeing & transparency), and NOAA SWPC (live planetary Kp & aurora forecast).
nonisolated struct CombinedAstroWeatherService: WeatherProviding {
    private let openMeteo = OpenMeteoClient()
    private let sevenTimer = SevenTimerService()
    private let spaceWeather: any SpaceWeatherProviding
    private let auroraOval: AuroraOvalService

    init(
        spaceWeather: any SpaceWeatherProviding = SpaceWeatherService(),
        auroraOval: AuroraOvalService = .shared
    ) {
        self.spaceWeather = spaceWeather
        self.auroraOval = auroraOval
    }

    @concurrent
    func fetchForecast(for coordinate: CLLocationCoordinate2D) async throws -> WeatherForecast {
        try await fetchForecast(for: coordinate, forceRefreshSpaceWeather: false)
    }

    @concurrent
    func fetchForecast(
        for coordinate: CLLocationCoordinate2D,
        forceRefreshSpaceWeather: Bool
    ) async throws -> WeatherForecast {
        let requestTime = Date()
        async let openMeteoTask = openMeteo.fetch(for: coordinate)
        async let sevenTimerTask: [SevenTimerSample]? = try? await sevenTimer.fetchAstroForecast(for: coordinate)
        async let kpTask: SpaceWeatherSnapshot? = try? await spaceWeather.fetchCurrentKp(
            forceRefresh: forceRefreshSpaceWeather,
            now: requestTime
        )
        async let ovationTask: AuroraLocalSample? = try? await auroraOval.fetchLocalSample(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            forceRefresh: forceRefreshSpaceWeather,
            now: requestTime
        )

        let base = try await openMeteoTask
        try Task.checkCancellation()
        let astroSamples = await sevenTimerTask ?? []
        let rawKpSnapshot = await kpTask
        let ovationSample = await ovationTask
        let kpSnapshot = rawKpSnapshot?.withOvationSample(ovationSample)
        if let kpSnapshot {
            spaceWeather.storeCachedSnapshot(kpSnapshot)
        }
        try Task.checkCancellation()

        let mergedHourly = base.hourly.map { point -> HourlyWeatherPoint in
            var copy = point
            if let nearest = astroSamples.min(by: {
                abs($0.date.timeIntervalSince(point.date)) < abs($1.date.timeIntervalSince(point.date))
            }), abs(nearest.date.timeIntervalSince(point.date)) <= 3 * 3600 {
                copy.seeingIndex = nearest.seeing
                copy.transparencyIndex = nearest.transparency
            }
            return copy
        }

        try Task.checkCancellation()
        var siteCalendar = Calendar(identifier: .gregorian)
        if let tzID = base.timeZoneIdentifier, let tz = TimeZone(identifier: tzID) {
            siteCalendar.timeZone = tz
        } else {
            let approxOffset = (ObservingLocation.normalizeLongitude(coordinate.longitude) / 15.0).safeRoundedInt() * 3600
            siteCalendar.timeZone = TimeZone(secondsFromGMT: approxOffset) ?? .current
        }
        let now = Date()
        let dailyNights = Self.buildDailyNights(
            from: mergedHourly,
            coordinate: coordinate,
            referenceDate: now,
            calendar: siteCalendar
        )
        let source = astroSamples.isEmpty ? "Open-Meteo" : "Open-Meteo · 7Timer!"
        return WeatherForecast(
            fetchedAt: now,
            sourceName: source,
            elevationMeters: base.elevationMeters,
            hourly: mergedHourly,
            daily: dailyNights,
            spaceWeather: kpSnapshot,
            sevenTimerAvailable: !astroSamples.isEmpty,
            timeZoneIdentifier: base.timeZoneIdentifier
        )
    }

    /// Aggregates hourly samples strictly by astronomical night (evening dusk through
    /// following morning dawn, Sun < -18° with high-latitude fallback to Nautical Twilight < -12°)
    /// for up to 14 upcoming nights anchored in the observing location's local timezone.
    static func buildDailyNights(
        from hourly: [HourlyWeatherPoint],
        coordinate: CLLocationCoordinate2D,
        maxDays: Int = 14,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [DailyNightForecast] {
        guard !hourly.isEmpty else { return [] }
        let activeNight = AstronomyEngine.activeAstroNight(
            for: referenceDate,
            latitudeDegrees: coordinate.latitude,
            longitudeDegrees: coordinate.longitude,
            calendar: calendar
        )
        let baseEveningDay = activeNight.eveningDay

        var nights: [DailyNightForecast] = []

        for offset in 0..<maxDays {
            guard let eveningDay = calendar.date(byAdding: .day, value: offset, to: baseEveningDay) else {
                continue
            }

            let twilight = AstronomyEngine.twilightSchedule(
                forNightStartingOn: eveningDay,
                latitudeDegrees: coordinate.latitude,
                longitudeDegrees: coordinate.longitude,
                calendar: calendar
            )

            guard let darkWindow = twilight.effectiveImagingWindow else {
                continue
            }

            let samples = NightScorer.darkWindowPoints(
                from: hourly,
                twilight: twilight,
                latitudeDegrees: coordinate.latitude,
                longitudeDegrees: coordinate.longitude
            )
            guard !samples.isEmpty else {
                continue
            }

            let minTemp = samples.map(\.temperatureC).min() ?? 0
            let midpoint = darkWindow.start.addingTimeInterval(darkWindow.duration / 2.0)
            let moon = AstronomyEngine.moonInfo(
                for: midpoint,
                latitudeDegrees: coordinate.latitude,
                longitudeDegrees: coordinate.longitude,
                calendar: calendar
            )
            let breakdown = NightScorer.scoreDarkWindow(
                points: samples,
                twilight: twilight,
                moonIllumination: moon.illumination,
                latitudeDegrees: coordinate.latitude,
                longitudeDegrees: coordinate.longitude
            )

            // Peak seeing from 7Timer! when available; calm-air stability fallback for extended days 4–14.
            let measuredSeeing = samples.compactMap(\.seeingIndex).max()
            let resolvedSeeing: Int
            let isEstimated: Bool
            if let measuredSeeing {
                resolvedSeeing = measuredSeeing
                isEstimated = false
            } else {
                resolvedSeeing = NightScorer.estimatedSeeingIndex(
                    avgWindKph: breakdown.averageWindKph,
                    avgCloudPercent: breakdown.averageCloudCover
                )
                isEstimated = true
            }

            nights.append(
                DailyNightForecast(
                    nightDate: eveningDay,
                    cloudCoverPercent: breakdown.averageCloudCover,
                    avgWindKph: breakdown.averageWindKph,
                    minTempC: minTemp,
                    minDewSpreadC: breakdown.minDewSpreadC,
                    precipitationChance: breakdown.maxPrecipChance,
                    moonIllumination: moon.illumination,
                    moonPhaseName: moon.phaseName,
                    moonSystemImage: moon.systemImage,
                    peakSeeingIndex: resolvedSeeing,
                    isSeeingEstimated: isEstimated,
                    score: breakdown.totalScore,
                    usesNauticalFallback: twilight.usesNauticalFallback,
                    darknessStart: darkWindow.start,
                    darknessEnd: darkWindow.end
                )
            )
        }

        return nights
    }
}

nonisolated struct CloudModelSample: Equatable, Sendable {
    let total: Double?
    let low: Double?
    let mid: Double?
    let high: Double?

    var hasValidTotal: Bool {
        guard let total else { return false }
        return total.isFinite
    }
}

nonisolated struct CloudConsensusResult: Equatable, Sendable {
    let total: Double
    let low: Double
    let mid: Double
    let high: Double
    /// `max - min` across contributing non-nil models; `nil` when fewer than 2 models contributed.
    let spread: Double?
    /// Number of independent models contributing to `total`.
    let modelCount: Int?
}

/// Conservative multi-model median cloud-cover consensus aggregator.
/// Rejects single-model outliers (such as NOAA HRRR coastal stratus clear-outs) while
/// never coercing `nil` values beyond regional model horizons to `0%`.
nonisolated enum CloudConsensus {
    static let consensusModels: [String] = [
        "ecmwf_ifs",
        "icon_seamless",
        "gem_seamless",
        "gem_regional"
    ]

    static func aggregate(
        explicitSamples: [CloudModelSample],
        bestMatchFallback: CloudModelSample? = nil
    ) -> CloudConsensusResult {
        let validExplicit = explicitSamples.compactMap(Self.sanitizedSample)
        let validBestMatch = bestMatchFallback.flatMap(Self.sanitizedSample)

        let candidates: [CloudModelSample]
        if validExplicit.count >= 2 {
            // Drop `best_match` when >= 2 explicit models have data so we never double-weight
            // a model already in the explicit list or inject a single-model HRRR outlier.
            candidates = validExplicit
        } else if validExplicit.count == 1 {
            if let bm = validBestMatch, bm != validExplicit[0] {
                candidates = [validExplicit[0], bm]
            } else {
                candidates = validExplicit
            }
        } else if let bm = validBestMatch {
            candidates = [bm]
        } else {
            // Neither explicit models nor `best_match` provided a total cloud value for this hour.
            return CloudConsensusResult(
                total: 0,
                low: clampPercent(bestMatchFallback?.low) ?? 0,
                mid: clampPercent(bestMatchFallback?.mid) ?? 0,
                high: clampPercent(bestMatchFallback?.high) ?? 0,
                spread: nil,
                modelCount: nil
            )
        }

        let sortedTotals = candidates.compactMap(\.total).sorted()
        guard let minTotal = sortedTotals.first, let maxTotal = sortedTotals.last else {
            return CloudConsensusResult(total: 0, low: 0, mid: 0, high: 0, spread: nil, modelCount: nil)
        }

        let medianTotal = median(ofSorted: sortedTotals)
        let spread: Double? = sortedTotals.count >= 2 ? (maxTotal - minTotal) : nil

        // Choose the model whose total cloud cover is closest to the median so low/mid/high
        // layers stay physically consistent with the consensus total. Break exact ties conservatively
        // (preferring fuller layer coverage, then higher cloud total).
        let closest = candidates.min { lhs, rhs in
            let lTotal = lhs.total ?? medianTotal
            let rTotal = rhs.total ?? medianTotal
            let lDist = abs(lTotal - medianTotal)
            let rDist = abs(rTotal - medianTotal)
            if abs(lDist - rDist) > 1e-9 {
                return lDist < rDist
            }
            let lLayers = [lhs.low, lhs.mid, lhs.high].compactMap { $0 }.count
            let rLayers = [rhs.low, rhs.mid, rhs.high].compactMap { $0 }.count
            if lLayers != rLayers {
                return lLayers > rLayers
            }
            return lTotal > rTotal
        }

        let low = resolveLayer(
            preferred: closest?.low,
            candidates: candidates.compactMap(\.low),
            fallback: validBestMatch?.low
        )
        let mid = resolveLayer(
            preferred: closest?.mid,
            candidates: candidates.compactMap(\.mid),
            fallback: validBestMatch?.mid
        )
        let high = resolveLayer(
            preferred: closest?.high,
            candidates: candidates.compactMap(\.high),
            fallback: validBestMatch?.high
        )

        return CloudConsensusResult(
            total: medianTotal,
            low: low,
            mid: mid,
            high: high,
            spread: spread,
            modelCount: sortedTotals.count
        )
    }

    static func median(ofSorted sorted: [Double]) -> Double {
        let count = sorted.count
        guard count > 0 else { return 0 }
        let mid = count / 2
        if count % 2 == 1 {
            return sorted[mid]
        }
        return (sorted[mid - 1] + sorted[mid]) / 2.0
    }

    private static func resolveLayer(
        preferred: Double?,
        candidates: [Double],
        fallback: Double?
    ) -> Double {
        if let preferred {
            return preferred
        }
        if !candidates.isEmpty {
            return median(ofSorted: candidates.sorted())
        }
        return fallback ?? 0
    }

    private static func sanitizedSample(_ raw: CloudModelSample) -> CloudModelSample? {
        guard let total = clampPercent(raw.total) else { return nil }
        return CloudModelSample(
            total: total,
            low: clampPercent(raw.low),
            mid: clampPercent(raw.mid),
            high: clampPercent(raw.high)
        )
    }

    private static func clampPercent(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return max(0, min(100, value))
    }
}

nonisolated struct OpenMeteoClient: Sendable {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    static func backboneURL(for coordinate: CLLocationCoordinate2D) -> URL? {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", coordinate.longitude)),
            URLQueryItem(
                name: "hourly",
                value: [
                    "temperature_2m",
                    "relative_humidity_2m",
                    "dew_point_2m",
                    "precipitation_probability",
                    "cloud_cover",
                    "cloud_cover_low",
                    "cloud_cover_mid",
                    "cloud_cover_high",
                    "visibility",
                    "wind_speed_10m",
                    "wind_gusts_10m"
                ].joined(separator: ",")
            ),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "timeformat", value: "unixtime"),
            URLQueryItem(name: "forecast_days", value: "14"),
            URLQueryItem(name: "wind_speed_unit", value: "kmh")
        ]
        return components?.url
    }

    static func cloudConsensusURL(for coordinate: CLLocationCoordinate2D) -> URL? {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", coordinate.longitude)),
            URLQueryItem(
                name: "hourly",
                value: [
                    "cloud_cover",
                    "cloud_cover_low",
                    "cloud_cover_mid",
                    "cloud_cover_high"
                ].joined(separator: ",")
            ),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "timeformat", value: "unixtime"),
            URLQueryItem(name: "forecast_days", value: "14"),
            URLQueryItem(name: "models", value: CloudConsensus.consensusModels.joined(separator: ","))
        ]
        return components?.url
    }

    @concurrent
    func fetch(for coordinate: CLLocationCoordinate2D) async throws -> (elevationMeters: Double?, timeZoneIdentifier: String?, hourly: [HourlyWeatherPoint]) {
        guard let backboneURL = Self.backboneURL(for: coordinate) else {
            throw WeatherServiceError.invalidURL
        }
        let consensusURL = Self.cloudConsensusURL(for: coordinate)

        async let backboneDataTask = fetchData(url: backboneURL, timeout: 16)
        async let consensusDataTask: Data? = {
            guard let consensusURL else { return nil }
            return try? await fetchData(url: consensusURL, timeout: 10)
        }()

        let backboneData = try await backboneDataTask
        try Task.checkCancellation()
        let consensusData = await consensusDataTask
        try Task.checkCancellation()

        return try Self.decodeAndMerge(backboneData: backboneData, consensusData: consensusData)
    }

    @concurrent
    private func fetchData(url: URL, timeout: TimeInterval) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw WeatherServiceError.badResponse(http.statusCode)
        }
        return data
    }

    /// Decodes the 14-day `best_match` backbone and optionally merges the multi-model cloud consensus.
    /// Any failure to decode `consensusData` degrades cleanly to `best_match` cloud cover.
    static func decodeAndMerge(
        backboneData: Data,
        consensusData: Data?
    ) throws -> (elevationMeters: Double?, timeZoneIdentifier: String?, hourly: [HourlyWeatherPoint]) {
        let decoded: OpenMeteoResponse
        do {
            decoded = try JSONDecoder().decode(OpenMeteoResponse.self, from: backboneData)
        } catch {
            throw WeatherServiceError.decodingFailed
        }

        let consensus: OpenMeteoCloudConsensusResponse? = consensusData.flatMap { data in
            try? JSONDecoder().decode(OpenMeteoCloudConsensusResponse.self, from: data)
        }
        let consensusIndexByTime: [TimeInterval: Int] = {
            guard let times = consensus?.hourly.time else { return [:] }
            var map: [TimeInterval: Int] = [:]
            map.reserveCapacity(times.count)
            for (idx, timestamp) in times.enumerated() {
                map[timestamp] = idx
            }
            return map
        }()

        let h = decoded.hourly
        let points = h.time.indices.map { i -> HourlyWeatherPoint in
            let timestamp = h.time[i]
            let bestMatchSample = CloudModelSample(
                total: h.cloudCover.optionalFiniteValue(at: i),
                low: h.cloudCoverLow.optionalFiniteValue(at: i),
                mid: h.cloudCoverMid.optionalFiniteValue(at: i),
                high: h.cloudCoverHigh.optionalFiniteValue(at: i)
            )
            let explicitSamples: [CloudModelSample] = {
                guard let consensus, let cIdx = consensusIndexByTime[timestamp] else {
                    return []
                }
                return consensus.hourly.samples(at: cIdx)
            }()
            let cloud = CloudConsensus.aggregate(
                explicitSamples: explicitSamples,
                bestMatchFallback: bestMatchSample
            )

            return HourlyWeatherPoint(
                date: Date(timeIntervalSince1970: timestamp),
                cloudCoverTotal: cloud.total,
                cloudCoverLow: cloud.low,
                cloudCoverMid: cloud.mid,
                cloudCoverHigh: cloud.high,
                temperatureC: h.temperature2m.safeValue(at: i, default: 10),
                relativeHumidity: h.relativeHumidity2m.safeValue(at: i, default: 50),
                dewPointC: h.dewPoint2m.safeValue(at: i, default: 4),
                windSpeedKph: h.windSpeed10m.safeValue(at: i, default: 5),
                windGustsKph: h.windGusts10m.safeValue(at: i, default: 10),
                visibilityMeters: h.visibility.safeValue(at: i, default: 20000),
                precipitationProbability: h.precipitationProbability.safeValue(at: i, default: 0),
                seeingIndex: nil,
                transparencyIndex: nil,
                cloudSpread: cloud.spread,
                cloudModelCount: cloud.modelCount
            )
        }

        return (decoded.elevation, decoded.timezone, points)
    }
}

private nonisolated struct OpenMeteoResponse: Decodable {
    let elevation: Double?
    let timezone: String?
    let hourly: HourlyData

    struct HourlyData: Decodable {
        let time: [TimeInterval]
        let temperature2m: [Double?]
        let relativeHumidity2m: [Double?]
        let dewPoint2m: [Double?]
        let precipitationProbability: [Double?]
        let cloudCover: [Double?]
        let cloudCoverLow: [Double?]
        let cloudCoverMid: [Double?]
        let cloudCoverHigh: [Double?]
        let visibility: [Double?]
        let windSpeed10m: [Double?]
        let windGusts10m: [Double?]

        enum CodingKeys: String, CodingKey {
            case time
            case temperature2m = "temperature_2m"
            case relativeHumidity2m = "relative_humidity_2m"
            case dewPoint2m = "dew_point_2m"
            case precipitationProbability = "precipitation_probability"
            case cloudCover = "cloud_cover"
            case cloudCoverLow = "cloud_cover_low"
            case cloudCoverMid = "cloud_cover_mid"
            case cloudCoverHigh = "cloud_cover_high"
            case visibility
            case windSpeed10m = "wind_speed_10m"
            case windGusts10m = "wind_gusts_10m"
        }
    }
}

/// Dynamic decoder for Open-Meteo multi-model cloud responses (`cloud_cover_<model>`,
/// `cloud_cover_low_<model>`, etc.). Gracefully ignores regional models omitted outside their domain.
private nonisolated struct OpenMeteoCloudConsensusResponse: Decodable {
    let hourly: HourlyConsensus

    struct DynamicKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }

        init?(stringValue: String) {
            self.stringValue = stringValue
        }

        init?(intValue: Int) {
            nil
        }
    }

    struct ModelSeries {
        let modelID: String
        let total: [Double?]
        let low: [Double?]
        let mid: [Double?]
        let high: [Double?]
    }

    struct HourlyConsensus: Decodable {
        let time: [TimeInterval]
        let models: [ModelSeries]

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: DynamicKey.self)
            guard let timeKey = DynamicKey(stringValue: "time") else {
                throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Invalid time key"))
            }
            self.time = try container.decode([TimeInterval].self, forKey: timeKey)

            var totalByModel: [String: [Double?]] = [:]
            var lowByModel: [String: [Double?]] = [:]
            var midByModel: [String: [Double?]] = [:]
            var highByModel: [String: [Double?]] = [:]

            for key in container.allKeys {
                let name = key.stringValue
                if name == "time" { continue }

                if name.hasPrefix("cloud_cover_low_") {
                    let modelID = String(name.dropFirst("cloud_cover_low_".count))
                    if let arr = try? container.decode([Double?].self, forKey: key) {
                        lowByModel[modelID] = arr
                    }
                } else if name.hasPrefix("cloud_cover_mid_") {
                    let modelID = String(name.dropFirst("cloud_cover_mid_".count))
                    if let arr = try? container.decode([Double?].self, forKey: key) {
                        midByModel[modelID] = arr
                    }
                } else if name.hasPrefix("cloud_cover_high_") {
                    let modelID = String(name.dropFirst("cloud_cover_high_".count))
                    if let arr = try? container.decode([Double?].self, forKey: key) {
                        highByModel[modelID] = arr
                    }
                } else if name.hasPrefix("cloud_cover_") {
                    let modelID = String(name.dropFirst("cloud_cover_".count))
                    if let arr = try? container.decode([Double?].self, forKey: key) {
                        totalByModel[modelID] = arr
                    }
                } else if name == "cloud_cover" {
                    if let arr = try? container.decode([Double?].self, forKey: key) {
                        totalByModel["__default__"] = arr
                    }
                } else if name == "cloud_cover_low" {
                    if let arr = try? container.decode([Double?].self, forKey: key) {
                        lowByModel["__default__"] = arr
                    }
                } else if name == "cloud_cover_mid" {
                    if let arr = try? container.decode([Double?].self, forKey: key) {
                        midByModel["__default__"] = arr
                    }
                } else if name == "cloud_cover_high" {
                    if let arr = try? container.decode([Double?].self, forKey: key) {
                        highByModel["__default__"] = arr
                    }
                }
            }

            // Preserve deterministic model order: known consensus models first, then any extra models alphabetically.
            let discovered = Set(totalByModel.keys)
            let preferred = CloudConsensus.consensusModels.filter { discovered.contains($0) }
            let remaining = discovered.subtracting(preferred).sorted()
            let orderedModelIDs = preferred + remaining

            self.models = orderedModelIDs.map { modelID in
                ModelSeries(
                    modelID: modelID,
                    total: totalByModel[modelID] ?? [],
                    low: lowByModel[modelID] ?? [],
                    mid: midByModel[modelID] ?? [],
                    high: highByModel[modelID] ?? []
                )
            }
        }

        func samples(at index: Int) -> [CloudModelSample] {
            models.map { series in
                CloudModelSample(
                    total: series.total.optionalFiniteValue(at: index),
                    low: series.low.optionalFiniteValue(at: index),
                    mid: series.mid.optionalFiniteValue(at: index),
                    high: series.high.optionalFiniteValue(at: index)
                )
            }
        }
    }
}

private extension Array where Element == Double? {
    nonisolated func safeValue(at index: Int, default fallback: Double) -> Double {
        guard indices.contains(index), let value = self[index], value.isFinite else { return fallback }
        return value
    }

    nonisolated func optionalFiniteValue(at index: Int) -> Double? {
        guard indices.contains(index), let value = self[index], value.isFinite else { return nil }
        return value
    }
}

/// Deterministic mock weather provider for SwiftUI Previews and unit tests.
nonisolated struct MockWeatherService: WeatherProviding {
    let profile: Profile

    enum Profile: Sendable {
        case clearNight
        case marginalNight
    }

    @concurrent
    func fetchForecast(for coordinate: CLLocationCoordinate2D) async throws -> WeatherForecast {
        let now = Date()
        let base = Calendar.current.date(byAdding: .hour, value: -6, to: now) ?? now
        let hourly = (0..<(14 * 24)).map { offset -> HourlyWeatherPoint in
            let date = base.addingTimeInterval(Double(offset) * 3600)
            switch profile {
            case .clearNight:
                let wave = max(2, sin(Double(offset) * 0.18) * 14 + 14)
                return HourlyWeatherPoint(
                    date: date,
                    cloudCoverTotal: wave,
                    cloudCoverLow: wave * 0.2,
                    cloudCoverMid: wave * 0.4,
                    cloudCoverHigh: wave * 0.7,
                    temperatureC: 5.5 - Double(offset % 10) * 0.45,
                    relativeHumidity: 48,
                    dewPointC: offset % 7 == 0 ? 3.8 : -0.5,
                    windSpeedKph: 6 + abs(sin(Double(offset) * 0.25)) * 8,
                    windGustsKph: 11 + abs(sin(Double(offset) * 0.25)) * 10,
                    visibilityMeters: 24000,
                    precipitationProbability: offset > 120 && offset % 48 < 8 ? 30 : 0,
                    seeingIndex: offset < 72 ? (offset % 3 == 0 ? 5 : 4) : nil,
                    transparencyIndex: offset < 72 ? 5 : nil
                )
            case .marginalNight:
                let clouds = min(100, max(30, 54 + sin(Double(offset) * 0.25) * 30))
                return HourlyWeatherPoint(
                    date: date,
                    cloudCoverTotal: clouds,
                    cloudCoverLow: clouds * 0.55,
                    cloudCoverMid: clouds * 0.70,
                    cloudCoverHigh: clouds * 0.85,
                    temperatureC: 8.0,
                    relativeHumidity: 86,
                    dewPointC: 6.8,
                    windSpeedKph: 20,
                    windGustsKph: 31,
                    visibilityMeters: 12000,
                    precipitationProbability: 25,
                    seeingIndex: offset < 72 ? 2 : nil,
                    transparencyIndex: offset < 72 ? 3 : nil
                )
            }
        }

        let kpForecast = (0..<16).map { i in
            KpForecastPoint(
                time: now.addingTimeInterval(Double(i) * 3 * 3600),
                kp: profile == .clearNight ? (2.3 + sin(Double(i) * 0.6) * 1.4) : 4.6,
                status: i == 0 ? "observed" : "predicted"
            )
        }

        var siteCalendar = Calendar(identifier: .gregorian)
        let approxOffset = (ObservingLocation.normalizeLongitude(coordinate.longitude) / 15.0).safeRoundedInt() * 3600
        siteCalendar.timeZone = TimeZone(secondsFromGMT: approxOffset) ?? .current
        let daily = CombinedAstroWeatherService.buildDailyNights(
            from: hourly,
            coordinate: coordinate,
            referenceDate: now,
            calendar: siteCalendar
        )

        return WeatherForecast(
            fetchedAt: now,
            sourceName: "Open-Meteo · 7Timer!",
            elevationMeters: 2106,
            hourly: hourly,
            daily: daily,
            spaceWeather: SpaceWeatherSnapshot(
                fetchedAt: now,
                kpIndex: profile == .clearNight ? 2.67 : 4.33,
                sourceName: "NOAA SWPC",
                forecast: kpForecast,
                kpObservedAt: now.addingTimeInterval(-3600),
                isObservedKp: true,
                imfBzNt: profile == .clearNight ? -1.4 : -5.8,
                imfBtNt: profile == .clearNight ? 4.2 : 9.6,
                imfObservedAt: now.addingTimeInterval(-120)
            ),
            sevenTimerAvailable: true
        )
    }
}
