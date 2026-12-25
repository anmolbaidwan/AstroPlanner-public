import Foundation
import os
import UIKit

/// Lightweight metadata for NOAA SWPC's live hemisphere Polar Oval forecast image sheet
/// (observation timestamp, forecast valid timestamp, and live relative validity).
nonisolated struct AuroraOvalMetadata: Equatable, Sendable {
    let observationTime: Date?
    let forecastTime: Date?
    let fetchedAt: Date

    /// Model forecast horizon in minutes (`Forecast Time − Observation Time`, typically ~30 min).
    var leadTimeMinutes: Int? {
        guard let obs = observationTime, let fcst = forecastTime else { return nil }
        let minutes = (fcst.timeIntervalSince(obs) / 60.0).safeRoundedInt()
        return minutes > 0 ? minutes : nil
    }

    /// Live relative forecast validity compared to `now` (`Forecast Valid − Now`),
    /// preventing misleading "+30 min" labels when a forecast is already valid or aging.
    func relativeValidityLabel(relativeTo now: Date = Date()) -> String? {
        guard let fcst = forecastTime else { return nil }
        let deltaMinutes = (fcst.timeIntervalSince(now) / 60.0).safeRoundedInt()
        if deltaMinutes > 1 {
            return "in ~\(deltaMinutes) min"
        } else if deltaMinutes >= -5 {
            return "Valid now"
        } else {
            return "\(abs(deltaMinutes)) min ago"
        }
    }

    /// Official NOAA SWPC live polar projection auroral oval image URL.
    static func polarOvalImageURL(northernHemisphere: Bool) -> URL {
        let path = northernHemisphere
            ? "https://services.swpc.noaa.gov/images/aurora-forecast-northern-hemisphere.jpg"
            : "https://services.swpc.noaa.gov/images/aurora-forecast-southern-hemisphere.jpg"
        return URL(string: path) ?? URL(fileURLWithPath: "/")
    }
}

/// Compact parsed representation of NOAA SWPC's OVATION Prime 360×181 aurora probability grid (65 KB).
nonisolated struct OvationGridSnapshot: Sendable {
    let metadata: AuroraOvalMetadata
    /// Flat row-major 360 (lon 0...359) × 181 (lat -90...90) byte grid of probability percentages (0...100).
    let probabilities: [UInt8]
}

/// In-memory cached decoded NOAA Polar Oval hemisphere projection image + fetch timestamp.
nonisolated struct CachedPolarOvalImage: Sendable {
    let image: UIImage
    let fetchedAt: Date
}

/// Background actor fetching and caching NOAA SWPC's OVATION Prime JSON (`ovation_aurora_latest.json`)
/// and per-hemisphere Polar Oval projection images (`aurora-forecast-northern/southern-hemisphere.jpg`).
/// Provides synchronous in-memory cache reads for instant sheet open, 3-minute freshness cooldowns,
/// and concurrent in-flight task deduplication. Never renders map tile overlays.
actor AuroraOvalService {
    static let shared = AuroraOvalService()

    /// 3-minute freshness cooldown for OVATION grid + visible Polar Oval hemisphere image.
    nonisolated static let fastCooldown: TimeInterval = 3 * 60

    typealias DataFetcher = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private struct SyncCacheState: Sendable {
        var grid: OvationGridSnapshot?
        var northImage: CachedPolarOvalImage?
        var southImage: CachedPolarOvalImage?
    }

    private let dataFetcher: DataFetcher
    private let cacheTTL: TimeInterval
    private nonisolated let syncCache = OSAllocatedUnfairLock(initialState: SyncCacheState())

    private var cachedGrid: OvationGridSnapshot?
    private var cachedNorthImage: CachedPolarOvalImage?
    private var cachedSouthImage: CachedPolarOvalImage?

    private var inFlightGridTask: Task<OvationGridSnapshot, Error>?
    private var inFlightNorthImageTask: Task<UIImage, Error>?
    private var inFlightSouthImageTask: Task<UIImage, Error>?

    init(
        session: URLSession = .shared,
        cacheTTL: TimeInterval = AuroraOvalService.fastCooldown,
        dataFetcher: DataFetcher? = nil
    ) {
        self.cacheTTL = cacheTTL
        self.dataFetcher = dataFetcher ?? { request in
            try await session.data(for: request)
        }
    }

    // MARK: - Synchronous In-Memory Cache Reads (Instant Frame-0 Sheet Render)

    nonisolated func cachedMetadata() -> AuroraOvalMetadata? {
        syncCache.withLock { $0.grid?.metadata }
    }

    /// Non-throwing convenience sample from cached grid if already loaded, or nil.
    nonisolated func cachedLocalSample(latitude: Double, longitude: Double) -> AuroraLocalSample? {
        guard let cached = syncCache.withLock({ $0.grid }) else { return nil }
        return Self.sampleLocalAurora(
            grid: cached.probabilities,
            latitude: latitude,
            longitude: longitude,
            observationTime: cached.metadata.observationTime,
            forecastTime: cached.metadata.forecastTime
        )
    }

    nonisolated func cachedPolarOvalImage(northernHemisphere: Bool) -> UIImage? {
        syncCache.withLock { state in
            northernHemisphere ? state.northImage?.image : state.southImage?.image
        }
    }

    // MARK: - OVATION Grid & Metadata (3-Minute Cooldown + In-Flight Deduplication)

    func fetchMetadata(forceRefresh: Bool = false, now: Date = Date()) async throws -> AuroraOvalMetadata {
        let snapshot = try await fetchGridSnapshot(forceRefresh: forceRefresh, now: now)
        return snapshot.metadata
    }

    /// Samples NOAA OVATION Prime overhead and magnetic-poleward horizon probabilities for any location.
    func fetchLocalSample(
        latitude: Double,
        longitude: Double,
        forceRefresh: Bool = false,
        now: Date = Date()
    ) async throws -> AuroraLocalSample {
        let snapshot = try await fetchGridSnapshot(forceRefresh: forceRefresh, now: now)
        return Self.sampleLocalAurora(
            grid: snapshot.probabilities,
            latitude: latitude,
            longitude: longitude,
            observationTime: snapshot.metadata.observationTime,
            forecastTime: snapshot.metadata.forecastTime
        )
    }

    /// Fetches OVATION metadata and location-specific local sample together from a single grid snapshot.
    func fetchMetadataAndLocalSample(
        latitude: Double,
        longitude: Double,
        forceRefresh: Bool = false,
        now: Date = Date()
    ) async throws -> (metadata: AuroraOvalMetadata, sample: AuroraLocalSample) {
        let snapshot = try await fetchGridSnapshot(forceRefresh: forceRefresh, now: now)
        let sample = Self.sampleLocalAurora(
            grid: snapshot.probabilities,
            latitude: latitude,
            longitude: longitude,
            observationTime: snapshot.metadata.observationTime,
            forecastTime: snapshot.metadata.forecastTime
        )
        return (snapshot.metadata, sample)
    }

    private func fetchGridSnapshot(forceRefresh: Bool, now: Date = Date()) async throws -> OvationGridSnapshot {
        if !forceRefresh,
           let cached = cachedGrid,
           now.timeIntervalSince(cached.metadata.fetchedAt) < cacheTTL {
            return cached
        }

        if let existing = inFlightGridTask {
            return try await existing.value
        }

        let fetcher = self.dataFetcher
        let task = Task<OvationGridSnapshot, Error> {
            guard let url = URL(string: "https://services.swpc.noaa.gov/json/ovation_aurora_latest.json") else {
                throw URLError(.badURL)
            }

            var request = URLRequest(
                url: url,
                cachePolicy: .reloadIgnoringLocalCacheData,
                timeoutInterval: 10
            )
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

            let (data, response) = try await fetcher(request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }

            return try Self.parseGridSnapshot(data: data, fetchedAt: now)
        }

        inFlightGridTask = task
        do {
            let parsed = try await task.value
            inFlightGridTask = nil
            cachedGrid = parsed
            syncCache.withLock { $0.grid = parsed }
            return parsed
        } catch {
            inFlightGridTask = nil
            throw error
        }
    }

    // MARK: - Polar Oval Hemisphere Image (Lazy Per-Hemisphere, 3-Minute Cooldown, Off-Main Decode)

    /// Fetches and caches ONLY the requested hemisphere's Polar Oval projection `UIImage`
    /// (never pre-downloads the hidden hemisphere), respecting the 3-minute cooldown unless
    /// `forceRefresh` is true, and deduplicating concurrent requests for the same hemisphere.
    func fetchPolarOvalImage(
        northernHemisphere: Bool,
        forceRefresh: Bool = false,
        now: Date = Date()
    ) async throws -> UIImage {
        let existingEntry = northernHemisphere ? cachedNorthImage : cachedSouthImage
        if !forceRefresh,
           let existingEntry,
           now.timeIntervalSince(existingEntry.fetchedAt) < cacheTTL {
            return existingEntry.image
        }

        if let inFlight = northernHemisphere ? inFlightNorthImageTask : inFlightSouthImageTask {
            return try await inFlight.value
        }

        let fetcher = self.dataFetcher
        let url = AuroraOvalMetadata.polarOvalImageURL(northernHemisphere: northernHemisphere)

        let task = Task<UIImage, Error> {
            var request = URLRequest(
                url: url,
                cachePolicy: .reloadIgnoringLocalCacheData,
                timeoutInterval: 10
            )
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

            let (data, response) = try await fetcher(request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }

            guard let decoded = UIImage(data: data) else {
                throw URLError(.cannotDecodeContentData)
            }
            // Decompress off the main thread so SwiftUI draws frame 0 smoothly without hitching.
            return decoded.preparingForDisplay() ?? decoded
        }

        if northernHemisphere {
            inFlightNorthImageTask = task
        } else {
            inFlightSouthImageTask = task
        }

        do {
            let image = try await task.value
            let entry = CachedPolarOvalImage(image: image, fetchedAt: now)
            if northernHemisphere {
                inFlightNorthImageTask = nil
                cachedNorthImage = entry
                syncCache.withLock { $0.northImage = entry }
            } else {
                inFlightSouthImageTask = nil
                cachedSouthImage = entry
                syncCache.withLock { $0.southImage = entry }
            }
            return image
        } catch {
            if northernHemisphere {
                inFlightNorthImageTask = nil
            } else {
                inFlightSouthImageTask = nil
            }
            throw error
        }
    }

    /// Parses only `Observation Time` and `Forecast Time` from NOAA OVATION JSON.
    nonisolated static func parseMetadata(data: Data) throws -> AuroraOvalMetadata {
        struct RawOvationHeader: Decodable {
            let observationTime: String?
            let forecastTime: String?

            enum CodingKeys: String, CodingKey {
                case observationTime = "Observation Time"
                case forecastTime = "Forecast Time"
            }
        }

        let decoded = try JSONDecoder().decode(RawOvationHeader.self, from: data)
        let obsDate = decoded.observationTime.flatMap { SpaceWeatherService.parseUTCDate($0) }
        let fcstDate = decoded.forecastTime.flatMap { SpaceWeatherService.parseUTCDate($0) }

        return AuroraOvalMetadata(
            observationTime: obsDate,
            forecastTime: fcstDate,
            fetchedAt: Date()
        )
    }

    /// OVATION Prime global background floor: values `<= 2%` are treated as `0%` noise
    /// so quiet mid/low-latitude sites are never inflated by the model's ~2% floor.
    nonisolated static let backgroundNoiseFloorPercent: Int = 2

    /// Parses NOAA OVATION timestamps AND packs the `coordinates` array (`[[lon, lat, prob]]`)
    /// directly into a compact 360×181 byte grid (`65,160` bytes) off the main thread without
    /// allocating an intermediate `[[Double]]` array.
    nonisolated static func parseGridSnapshot(data: Data, fetchedAt: Date = Date()) throws -> OvationGridSnapshot {
        struct IgnoredJSONValue: Decodable {
            init(from decoder: Decoder) throws {
                if var unkeyed = try? decoder.unkeyedContainer() {
                    while !unkeyed.isAtEnd {
                        _ = try? unkeyed.decode(IgnoredJSONValue.self)
                    }
                } else if let keyed = try? decoder.container(keyedBy: DynamicKey.self) {
                    for key in keyed.allKeys {
                        _ = try? keyed.decode(IgnoredJSONValue.self, forKey: key)
                    }
                } else {
                    _ = try? decoder.singleValueContainer()
                }
            }

            private struct DynamicKey: CodingKey {
                var stringValue: String
                var intValue: Int?
                init?(stringValue: String) { self.stringValue = stringValue; self.intValue = nil }
                init?(intValue: Int) { self.stringValue = String(intValue); self.intValue = intValue }
            }
        }

        enum FlexibleDouble: Decodable {
            case number(Double)
            case invalid

            init(from decoder: Decoder) throws {
                if let single = try? decoder.singleValueContainer(),
                   let value = try? single.decode(Double.self) {
                    self = .number(value)
                } else {
                    _ = try? IgnoredJSONValue(from: decoder)
                    self = .invalid
                }
            }
        }

        struct StreamingOvationPayload: Decodable {
            let observationTime: String?
            let forecastTime: String?
            let grid: [UInt8]

            enum CodingKeys: String, CodingKey {
                case observationTime = "Observation Time"
                case forecastTime = "Forecast Time"
                case coordinates
            }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                self.observationTime = try container.decodeIfPresent(String.self, forKey: .observationTime)
                self.forecastTime = try container.decodeIfPresent(String.self, forKey: .forecastTime)

                var grid = [UInt8](repeating: 0, count: 360 * 181)
                if container.contains(.coordinates),
                   (try? container.decodeNil(forKey: .coordinates)) != true,
                   var rows = try? container.nestedUnkeyedContainer(forKey: .coordinates) {
                    while !rows.isAtEnd {
                        guard var row = try? rows.nestedUnkeyedContainer() else {
                            _ = try? rows.decode(IgnoredJSONValue.self)
                            continue
                        }
                        var lonVal: Double?
                        var latVal: Double?
                        var probVal: Double?
                        var index = 0
                        while !row.isAtEnd {
                            if index < 3 {
                                let item = (try? row.decode(FlexibleDouble.self)) ?? .invalid
                                if case .number(let v) = item {
                                    switch index {
                                    case 0: lonVal = v
                                    case 1: latVal = v
                                    case 2: probVal = v
                                    default: break
                                    }
                                }
                            } else {
                                _ = try? row.decode(IgnoredJSONValue.self)
                            }
                            index += 1
                        }

                        guard let rawLon = lonVal, let rawLat = latVal, let rawProbVal = probVal,
                              rawLon.isFinite, rawLat.isFinite, rawProbVal.isFinite else {
                            continue
                        }
                        var lon = rawLon.safeRoundedInt() % 360
                        if lon < 0 { lon += 360 }
                        let lat = max(-90, min(90, rawLat.safeRoundedInt()))
                        let rawProb = max(0, min(100, rawProbVal.safeRoundedInt()))
                        let prob = UInt8(rawProb <= AuroraOvalService.backgroundNoiseFloorPercent ? 0 : rawProb)
                        grid[lon * 181 + (lat + 90)] = prob
                    }
                }
                self.grid = grid
            }
        }

        let decoded = try JSONDecoder().decode(StreamingOvationPayload.self, from: data)
        let obsDate = decoded.observationTime.flatMap { SpaceWeatherService.parseUTCDate($0) }
        let fcstDate = decoded.forecastTime.flatMap { SpaceWeatherService.parseUTCDate($0) }
        let metadata = AuroraOvalMetadata(
            observationTime: obsDate,
            forecastTime: fcstDate,
            fetchedAt: fetchedAt
        )

        return OvationGridSnapshot(metadata: metadata, probabilities: decoded.grid)
    }

    /// Bilinearly samples a 360×181 OVATION grid at any `(latitude, longitude)`,
    /// wrapping longitude cleanly into `0..<360` (handling negative western longitudes & antimeridian)
    /// and flooring background noise `<= 2%` to `0%`.
    nonisolated static func sampleProbability(
        grid: [UInt8],
        latitude: Double,
        longitude: Double
    ) -> Int {
        guard grid.count == 360 * 181, latitude.isFinite, longitude.isFinite else { return 0 }

        let clampedLat = max(-90.0, min(90.0, latitude))
        var lon360 = longitude.truncatingRemainder(dividingBy: 360.0)
        if lon360 < 0 { lon360 += 360.0 }

        let lon0 = ((lon360.safeRoundedInt(rule: .down) % 360) + 360) % 360
        let lon1 = (lon0 + 1) % 360
        let lonFrac = lon360 - floor(lon360)

        let latFloat = clampedLat + 90.0 // 0...180
        let lat0 = max(0, min(180, latFloat.safeRoundedInt(rule: .down)))
        let lat1 = min(180, lat0 + 1)
        let latFrac = latFloat - floor(latFloat)

        let p00 = Double(grid[lon0 * 181 + lat0])
        let p10 = Double(grid[lon1 * 181 + lat0])
        let p01 = Double(grid[lon0 * 181 + lat1])
        let p11 = Double(grid[lon1 * 181 + lat1])

        let p0 = p00 + (p10 - p00) * lonFrac
        let p1 = p01 + (p11 - p01) * lonFrac
        let value = p0 + (p1 - p0) * latFrac
        let rounded = max(0, min(100, value.safeRoundedInt()))
        return rounded <= backgroundNoiseFloorPercent ? 0 : rounded
    }

    /// Samples BOTH exact overhead aurora probability and peak probability along the observer's
    /// magnetic-poleward viewing horizon arc (300–750 km toward the hemisphere's geomagnetic pole).
    nonisolated static func sampleLocalAurora(
        grid: [UInt8],
        latitude: Double,
        longitude: Double,
        observationTime: Date? = nil,
        forecastTime: Date? = nil
    ) -> AuroraLocalSample {
        let overhead = sampleProbability(grid: grid, latitude: latitude, longitude: longitude)
        let poleBearing = GeomagneticLocationModel.bearingTowardMagneticPole(
            latitude: latitude,
            longitude: longitude
        )

        let distancesKm: [Double] = [300, 450, 600, 750]
        let fanOffsetsDeg: [Double] = [-15, 0, 15]
        var horizonPeak = overhead

        for dist in distancesKm {
            for offset in fanOffsetsDeg {
                let bearing = ((poleBearing + offset).truncatingRemainder(dividingBy: 360.0) + 360.0)
                    .truncatingRemainder(dividingBy: 360.0)
                let pt = GeomagneticLocationModel.destinationCoordinate(
                    fromLat: latitude,
                    fromLon: longitude,
                    bearingDegrees: bearing,
                    distanceKm: dist
                )
                let sample = sampleProbability(grid: grid, latitude: pt.latitude, longitude: pt.longitude)
                if sample > horizonPeak {
                    horizonPeak = sample
                }
            }
        }

        return AuroraLocalSample(
            overheadProbability: overhead,
            horizonPeakProbability: horizonPeak,
            horizonAzimuthDegrees: poleBearing,
            observationTime: observationTime,
            forecastTime: forecastTime
        )
    }
}
