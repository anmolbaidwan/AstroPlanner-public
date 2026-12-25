import Foundation
import os

/// Per-source in-memory freshness cooldowns for NOAA SWPC telemetry feeds.
nonisolated enum SpaceWeatherCooldown {
    /// 3-minute cooldown for fast live feeds (RTSW 1m mag/wind, 1m estimated Kp, OVATION, Polar Oval image).
    static let fast: TimeInterval = 3 * 60
    /// 10-minute cooldown for slower 3-hour Kp, 3-day forecast, SWPC alerts, and NOAA scales.
    static let slow: TimeInterval = 10 * 60
}

/// Lightweight per-source in-memory cache with freshness cooldown and concurrent in-flight deduplication.
/// Independent slots run as separate actors so concurrent `async let` requests never serialize on one another.
actor CachedFeedSlot<Value: Sendable> {
    struct Entry: Sendable {
        let value: Value
        let fetchedAt: Date
    }

    private let ttl: TimeInterval
    private var cached: Entry?
    private var inFlight: Task<Value?, Never>?
    private let onUpdate: (@Sendable (Value) -> Void)?

    init(ttl: TimeInterval, onUpdate: (@Sendable (Value) -> Void)? = nil) {
        self.ttl = ttl
        self.onUpdate = onUpdate
    }

    func fetch(
        forceRefresh: Bool = false,
        now: Date = Date(),
        operation: @escaping @Sendable () async -> Value?
    ) async -> Value? {
        if !forceRefresh,
           let cached,
           now.timeIntervalSince(cached.fetchedAt) < ttl {
            return cached.value
        }

        if let existing = inFlight {
            return await existing.value
        }

        let task = Task<Value?, Never> {
            await operation()
        }
        inFlight = task
        let result = await task.value
        inFlight = nil

        if let result {
            cached = Entry(value: result, fetchedAt: now)
            onUpdate?(result)
            return result
        }
        return cached?.value
    }

    func peek() -> Entry? {
        cached
    }

    func reset() {
        inFlight?.cancel()
        inFlight = nil
        cached = nil
    }
}

/// Shared in-memory per-source cache backing `SpaceWeatherService` so reopening the Aurora sheet
/// or switching views renders immediately and respects 3-minute (fast) / 10-minute (slow) cooldowns.
nonisolated final class SpaceWeatherFeedCache: Sendable {
    static let shared = SpaceWeatherFeedCache()

    private struct SyncState: Sendable {
        var latestSnapshot: SpaceWeatherSnapshot?
        var latestSolarWindL1: LiveSolarWindSnapshot?
    }

    private let syncState: OSAllocatedUnfairLock<SyncState>

    // Fast feeds (3-minute cooldown)
    let liveEstimatedKp: CachedFeedSlot<SpaceWeatherService.ObservedKpReading>
    let solarWindMag: CachedFeedSlot<SpaceWeatherService.SolarWindMagReading>
    let liveSolarWindL1: CachedFeedSlot<LiveSolarWindSnapshot>

    // Slow feeds (10-minute cooldown)
    let observed3hKp: CachedFeedSlot<SpaceWeatherService.ObservedKpReading>
    let forecastPoints: CachedFeedSlot<[KpForecastPoint]>
    let noaaGScale: CachedFeedSlot<SpaceWeatherService.NoaaGScaleReading>
    let bulletins: CachedFeedSlot<[NoaaGeomagneticBulletin]>

    init(
        fastTTL: TimeInterval = SpaceWeatherCooldown.fast,
        slowTTL: TimeInterval = SpaceWeatherCooldown.slow
    ) {
        let syncBox = OSAllocatedUnfairLock(initialState: SyncState())
        self.syncState = syncBox
        self.liveEstimatedKp = CachedFeedSlot(ttl: fastTTL)
        self.solarWindMag = CachedFeedSlot(ttl: fastTTL)
        self.liveSolarWindL1 = CachedFeedSlot(ttl: fastTTL) { wind in
            syncBox.withLock { $0.latestSolarWindL1 = wind }
        }
        self.observed3hKp = CachedFeedSlot(ttl: slowTTL)
        self.forecastPoints = CachedFeedSlot(ttl: slowTTL)
        self.noaaGScale = CachedFeedSlot(ttl: slowTTL)
        self.bulletins = CachedFeedSlot(ttl: slowTTL)
    }

    func cachedSnapshot() -> SpaceWeatherSnapshot? {
        syncState.withLock { $0.latestSnapshot }
    }

    func cachedLiveSolarWindL1() -> LiveSolarWindSnapshot? {
        syncState.withLock { $0.latestSolarWindL1 }
    }

    func storeSnapshot(_ snapshot: SpaceWeatherSnapshot) {
        syncState.withLock { $0.latestSnapshot = snapshot }
    }

    func fastFeedLastSyncedAt() async -> Date? {
        let dates = [
            await liveEstimatedKp.peek()?.fetchedAt,
            await solarWindMag.peek()?.fetchedAt,
            await liveSolarWindL1.peek()?.fetchedAt
        ].compactMap { $0 }
        return dates.max()
    }

    func slowFeedLastSyncedAt() async -> Date? {
        let dates = [
            await observed3hKp.peek()?.fetchedAt,
            await forecastPoints.peek()?.fetchedAt,
            await noaaGScale.peek()?.fetchedAt,
            await bulletins.peek()?.fetchedAt
        ].compactMap { $0 }
        return dates.max()
    }
}

/// Abstraction over NOAA SWPC space-weather telemetry so `DashboardViewModel` serves as the
/// single source of truth in production and can be deterministically tested offline.
nonisolated protocol SpaceWeatherProviding: Sendable {
    func fetchCurrentKp(forceRefresh: Bool, now: Date) async throws -> SpaceWeatherSnapshot
    func fetchLiveSolarWindL1(forceRefresh: Bool, now: Date) async -> LiveSolarWindSnapshot?
    func cachedSnapshot() -> SpaceWeatherSnapshot?
    func cachedLiveSolarWindL1() -> LiveSolarWindSnapshot?
    func storeCachedSnapshot(_ snapshot: SpaceWeatherSnapshot)
    func fastFeedLastSyncedAt() async -> Date?
    func slowFeedLastSyncedAt() async -> Date?
}

/// Fetches NOAA SWPC's official 3-hour observed planetary K-index (`noaa-planetary-k-index.json`),
/// 1-minute live estimated planetary K-index (`planetary_k_index_1m.json`),
/// 3-day planetary K-index forecast (`noaa-planetary-k-index-forecast.json` with `3-day-forecast.txt`
/// end-of-day-3 backfill), and Earth-propagated L1 solar wind (`propagated-solar-wind-1-hour.json`)
/// with DSCOVR/ACE RTSW magnetometer (`rtsw_mag_1m.json`) fallback.
nonisolated struct SpaceWeatherService: SpaceWeatherProviding, Sendable {
    struct ObservedKpReading: Equatable, Sendable {
        let time: Date?
        let kp: Double
    }

    struct NoaaGScaleReading: Equatable, Sendable {
        let scale: Int
        let text: String?
        let observedAt: Date?
    }

    struct RTSWMagLatest: Equatable, Sendable {
        let time: Date
        let bzGsm: Double?
        let bt: Double?
        let spacecraft: String?
    }

    struct RTSWWindLatest: Equatable, Sendable {
        let time: Date
        let speedKms: Double?
        let densityPcm3: Double?
        let spacecraft: String?
    }

    struct SolarWindMagReading: Equatable, Sendable {
        let time: Date?
        /// Latest instantaneous IMF Bz (GSM, nT).
        let bzGsm: Double
        /// Sustained ~20-minute rolling average of IMF Bz (GSM, nT) aligned to `time`.
        let bzRollingAvg: Double
        let bt: Double?
        /// Bulk solar wind speed (km/s), available from propagated L1 solar wind.
        let speedKms: Double?
        /// Newell et al. (2007) magnetopause coupling indicator (`v^(4/3) * B_T^(2/3) * sin^(8/3)(theta_c/2)`).
        let newellCoupling: Double?
        /// True when sourced from `propagated-solar-wind-1-hour.json` (Earth-arrival time-aligned).
        let isPropagated: Bool
        let sampleCount: Int

        init(
            time: Date?,
            bzGsm: Double,
            bzRollingAvg: Double? = nil,
            bt: Double?,
            speedKms: Double? = nil,
            newellCoupling: Double? = nil,
            isPropagated: Bool = false,
            sampleCount: Int = 1
        ) {
            self.time = time
            self.bzGsm = bzGsm
            self.bzRollingAvg = bzRollingAvg ?? bzGsm
            self.bt = bt
            self.speedKms = speedKms
            self.newellCoupling = newellCoupling
            self.isPropagated = isPropagated
            self.sampleCount = sampleCount
        }
    }

    private let session: URLSession
    private let cache: SpaceWeatherFeedCache

    init(
        session: URLSession = .shared,
        cache: SpaceWeatherFeedCache = .shared
    ) {
        self.session = session
        self.cache = cache
    }

    func cachedSnapshot() -> SpaceWeatherSnapshot? {
        cache.cachedSnapshot()
    }

    func cachedLiveSolarWindL1() -> LiveSolarWindSnapshot? {
        cache.cachedLiveSolarWindL1()
    }

    func storeCachedSnapshot(_ snapshot: SpaceWeatherSnapshot) {
        cache.storeSnapshot(snapshot)
    }

    func fastFeedLastSyncedAt() async -> Date? {
        await cache.fastFeedLastSyncedAt()
    }

    func slowFeedLastSyncedAt() async -> Date? {
        await cache.slowFeedLastSyncedAt()
    }

    private func liveFeedRequest(url: URL, timeout: TimeInterval = 8) -> URLRequest {
        var request = URLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: timeout
        )
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        return request
    }

    @concurrent
    func fetchCurrentKp(forceRefresh: Bool = false, now: Date = Date()) async throws -> SpaceWeatherSnapshot {
        // Fetch live 3h observed Kp, 1-minute estimated planetary Kp, 3-day forecast,
        // Earth-propagated solar wind, official NOAA scales ("0" current G-scale),
        // and official SWPC alerts/warnings/watches (`products/alerts.json`) concurrently
        // with independent per-source cooldowns (3 min fast / 10 min slow) and in-flight dedup.
        async let observedTask = cache.observed3hKp.fetch(forceRefresh: forceRefresh, now: now) {
            try? await self.fetchObservedKpReading()
        }
        async let liveEstTask = cache.liveEstimatedKp.fetch(forceRefresh: forceRefresh, now: now) {
            try? await self.fetchLiveEstimatedKpReading()
        }
        async let forecastTask = cache.forecastPoints.fetch(forceRefresh: forceRefresh, now: now) {
            try? await self.fetchForecastPoints()
        }
        async let solarWindTask = cache.solarWindMag.fetch(forceRefresh: forceRefresh, now: now) {
            try? await self.fetchSolarWindMag()
        }
        async let noaaScaleTask = cache.noaaGScale.fetch(forceRefresh: forceRefresh, now: now) {
            try? await self.fetchNoaaCurrentGScale()
        }
        async let bulletinsTask = cache.bulletins.fetch(forceRefresh: forceRefresh, now: now) {
            await self.fetchActiveGeomagneticBulletinsResult(now: now)
        }

        let observedReading = await observedTask
        let liveEstReading = await liveEstTask
        let forecastPoints = await forecastTask ?? []
        let solarWind = await solarWindTask
        let noaaScale = await noaaScaleTask
        let bulletins = (await bulletinsTask ?? []).filter { $0.isInForce(at: now) }

        let upcoming = forecastPoints
            .filter { $0.time >= now.addingTimeInterval(-6 * 3600) }
            .sorted { $0.time < $1.time }
        // Retain up to 24h of recent observed bins alongside the full 3-day forecast so
        // local-timezone 3-Day Outlook ("Today") and the 48h timeline have complete coverage
        // without issuing duplicate Kp network requests.
        let retainedForecast = forecastPoints
            .filter { $0.time >= now.addingTimeInterval(-24 * 3600) }
            .sorted { $0.time < $1.time }

        // Never treat a future-stamped 3h forecast bin as an observed/live reading.
        let latestObservedInForecast = forecastPoints
            .filter {
                let status = $0.status.lowercased()
                return (status == "observed" || status == "estimated")
                    && $0.time <= now
            }
            .max(by: { $0.time < $1.time })

        // Compare candidate Kp sources by timestamp so we never display an older reading
        // when a fresher 1-minute live estimated or 3h observed planetary Kp is available.
        let chosen: (kp: Double, time: Date?, kind: KpSourceKind, isObserved: Bool)? = Self.selectFreshestKp(
            observed3h: observedReading,
            liveEstimated1m: liveEstReading,
            forecastObserved: latestObservedInForecast,
            upcoming: upcoming,
            allForecast: forecastPoints,
            now: now
        )

        if let chosen {
            let snapshot = SpaceWeatherSnapshot(
                fetchedAt: now,
                kpIndex: chosen.kp,
                sourceName: "NOAA SWPC",
                forecast: Array(retainedForecast.prefix(40)),
                kpObservedAt: chosen.time,
                isObservedKp: chosen.isObserved,
                kpSourceKind: chosen.kind,
                imfBzNt: solarWind?.bzGsm,
                imfBzRollingAvgNt: solarWind?.bzRollingAvg,
                imfBtNt: solarWind?.bt,
                imfObservedAt: solarWind?.time,
                solarWindSpeedKms: solarWind?.speedKms,
                newellCoupling: solarWind?.newellCoupling,
                isPropagatedSolarWind: solarWind?.isPropagated ?? false,
                noaaGScale: noaaScale?.scale,
                noaaGScaleText: noaaScale?.text,
                bulletins: bulletins
            )
            cache.storeSnapshot(snapshot)
            return snapshot
        }

        throw URLError(.cannotParseResponse)
    }

    /// Fetches NOAA SWPC live L1 real-time solar wind magnetometer (`rtsw_mag_1m.json`)
    /// and plasma (`rtsw_wind_1m.json`) feeds concurrently, respecting the 3-minute cooldown
    /// and deduplicating concurrent fetches unless `forceRefresh` is true.
    @concurrent
    func fetchLiveSolarWindL1(forceRefresh: Bool = false, now: Date = Date()) async -> LiveSolarWindSnapshot? {
        await cache.liveSolarWindL1.fetch(forceRefresh: forceRefresh, now: now) {
            async let magTask: RTSWMagLatest? = try? await self.fetchRTSWMagLatest()
            async let windTask: RTSWWindLatest? = try? await self.fetchRTSWWindLatest()

            let mag = await magTask
            let wind = await windTask
            guard mag != nil || wind != nil else { return nil }

            let snapshot = LiveSolarWindSnapshot(
                bzGsm: mag?.bzGsm,
                bt: mag?.bt,
                speedKms: wind?.speedKms,
                densityPcm3: wind?.densityPcm3,
                magObservedAt: mag?.time,
                windObservedAt: wind?.time,
                magSpacecraft: mag?.spacecraft,
                windSpacecraft: wind?.spacecraft
            )
            return snapshot.hasAnyTelemetry ? snapshot : nil
        }
    }

    /// Selects the freshest valid Kp reading across NOAA's 1m live estimated, 3h observed,
    /// and 3-day forecast feeds without hiding staleness.
    static func selectFreshestKp(
        observed3h: ObservedKpReading?,
        liveEstimated1m: ObservedKpReading?,
        forecastObserved: KpForecastPoint?,
        upcoming: [KpForecastPoint],
        allForecast: [KpForecastPoint],
        now: Date = Date()
    ) -> (kp: Double, time: Date?, kind: KpSourceKind, isObserved: Bool)? {
        struct Candidate {
            let kp: Double
            let time: Date
            let kind: KpSourceKind
            let isObserved: Bool
            /// Higher rank breaks exact timestamp ties (1m live > 3h observed > forecast-derived).
            let tieRank: Int
        }

        var candidates: [Candidate] = []
        if let live = liveEstimated1m, let t = live.time {
            candidates.append(Candidate(kp: live.kp, time: t, kind: .liveEstimated, isObserved: true, tieRank: 3))
        }
        if let obs = observed3h, let t = obs.time {
            candidates.append(Candidate(kp: obs.kp, time: t, kind: .observed3h, isObserved: true, tieRank: 2))
        }
        if let fcstObs = forecastObserved, fcstObs.time <= now {
            let isEst = fcstObs.status.lowercased() == "estimated"
            candidates.append(Candidate(
                kp: fcstObs.kp,
                time: fcstObs.time,
                kind: isEst ? .liveEstimated : .observed3h,
                isObserved: true,
                tieRank: 1
            ))
        }

        if let best = candidates.max(by: { lhs, rhs in
            if lhs.time != rhs.time {
                return lhs.time < rhs.time
            }
            return lhs.tieRank < rhs.tieRank
        }) {
            return (best.kp, best.time, best.kind, best.isObserved)
        }

        if let live = liveEstimated1m {
            return (live.kp, live.time, .liveEstimated, true)
        }
        if let obs = observed3h {
            return (obs.kp, obs.time, .observed3h, true)
        }
        if let nearestPredicted = upcoming.min(by: {
            abs($0.time.timeIntervalSince(now)) < abs($1.time.timeIntervalSince(now))
        }) ?? allForecast.last {
            return (nearestPredicted.kp, nearestPredicted.time, .forecast, false)
        }
        return nil
    }

    struct ParsedLiveKpRow: Equatable, Sendable {
        let rawTimeTag: String
        let time: Date
        let kp: Double
        let estimatedKp: Double?
        let kpIndex: Double?
        let rawKpString: String?
    }

    struct ParsedObservedKpRow: Equatable, Sendable {
        let rawTimeTag: String
        let time: Date
        let kp: Double
    }

    /// Parses NOAA Kp decimal or thirds notation strings into a fractional Double in `0.0...9.0`.
    /// Supports decimal strings (`"4.33"`, `"3.67"`), standard thirds (`"4+"` = `4.33`, `"5-"` / `"5−"` = `4.67`,
    /// `"4o"` / `"4"` = `4.00`), and NOAA 1-minute letter thirds (`"4P"` = `4.33`, `"5M"` = `4.67`, `"4Z"` = `4.00`).
    static func parseKpThirds(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Direct decimal / integer numeric string (e.g., "4.33", "3.67", "5.00", "4")
        if let numeric = Double(trimmed), numeric.isFinite {
            return (numeric >= 0.0 && numeric <= 9.0) ? numeric : nil
        }

        // Thirds notation: single leading digit `0...9` followed by `-`/`−`/`M`, `o`/`O`/`°`/`Z`, or `+`/`P`
        let chars = Array(trimmed)
        guard chars.count == 2,
              let baseDigit = chars[0].wholeNumberValue,
              (0...9).contains(baseDigit) else {
            return nil
        }

        let offset: Double
        switch chars[1] {
        case "-", "−", "m", "M":
            offset = -0.33
        case "o", "O", "°", "z", "Z":
            offset = 0.0
        case "+", "p", "P":
            offset = 0.33
        default:
            return nil
        }

        let resolved = ((Double(baseDigit) + offset) * 100.0).rounded() / 100.0
        return (resolved >= 0.0 && resolved <= 9.0) ? resolved : nil
    }

    /// Safely extracts a finite Double in `0.0...9.0` from JSON numbers (excluding booleans),
    /// numeric strings, or NOAA thirds notation strings (`4+`, `5-`, `5M`, `4P`, `4o`, `4Z`).
    private static func parseKpNumber(_ raw: Any?) -> Double? {
        guard let raw, !(raw is NSNull) else { return nil }
        if let number = raw as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
            let val = number.doubleValue
            return (val.isFinite && val >= 0.0 && val <= 9.0) ? val : nil
        }
        if let str = raw as? String {
            return parseKpThirds(str)
        }
        return nil
    }

    /// Safely extracts any finite Double from a JSON number (excluding booleans) or numeric string.
    private static func parseFiniteDouble(_ raw: Any?) -> Double? {
        guard let raw, !(raw is NSNull) else { return nil }
        if let number = raw as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
            let val = number.doubleValue
            return val.isFinite ? val : nil
        }
        if let str = raw as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let val = Double(trimmed), val.isFinite else { return nil }
            return val
        }
        return nil
    }

    /// Official NOAA SWPC 1-minute live estimated planetary K-index JSON endpoint (`planetary_k_index_1m.json`).
    private func fetchLiveEstimatedKpReading() async throws -> ObservedKpReading {
        guard let url = URL(string: "https://services.swpc.noaa.gov/json/planetary_k_index_1m.json") else {
            throw URLError(.badURL)
        }

        let request = liveFeedRequest(url: url, timeout: 8)
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }

        let rows = Self.parseLiveEstimatedKpRows(from: data)

        if let latest = rows.last {
            return ObservedKpReading(time: latest.time, kp: latest.kp)
        }
        throw URLError(.cannotParseResponse)
    }

    /// Parses all valid rows from NOAA SWPC's 1-minute estimated planetary K-index JSON
    /// (`planetary_k_index_1m.json`), explicitly parsing `time_tag` as UTC, ALWAYS preferring
    /// decimal `estimated_kp` over integer `kp_index`, falling back to thirds-notation `kp` string
    /// (e.g. `4+` = `4.33`, `5-` = `4.67`, `5M` = `4.67`, `4P` = `4.33`) and then `kp_index`
    /// only when `estimated_kp` is missing or null, filtering invalid/out-of-range (`0...9`) rows,
    /// and sorting ascending by `time_tag`.
    static func parseLiveEstimatedKpRows(from data: Data) -> [ParsedLiveKpRow] {
        guard let rawArray = try? JSONSerialization.jsonObject(with: data) as? [Any], !rawArray.isEmpty else {
            return []
        }

        var valid: [ParsedLiveKpRow] = []
        valid.reserveCapacity(rawArray.count)

        for element in rawArray {
            guard let dict = element as? [String: Any],
                  let rawTimeTag = dict["time_tag"] as? String,
                  let parsedTime = parseUTCDate(rawTimeTag) else {
                continue
            }

            let rawEstimated = dict["estimated_kp"]
            let estimatedIsExplicitNull = rawEstimated is NSNull
            let hasEstimatedField = rawEstimated != nil && !estimatedIsExplicitNull
            let estimatedKp = parseKpNumber(rawEstimated)
            let kpIndexIsExplicitNull = dict["kp_index"] is NSNull
            let kpIndex = parseKpNumber(dict["kp_index"])
            let rawKpString = dict["kp"] as? String

            let kp: Double?
            if hasEstimatedField {
                // `estimated_kp` is present and non-null: require it to be valid (reject corrupted/out-of-range rows).
                kp = estimatedKp
            } else if estimatedIsExplicitNull && kpIndexIsExplicitNull
                        && (rawKpString?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "0Z" || rawKpString == nil) {
                // NOAA's trailing unpopulated 1-minute placeholder row (`estimated_kp: null, kp_index: null, kp: "0Z"`).
                kp = nil
            } else {
                // Fall back to thirds notation `kp` string first (preserving fractional thirds), then integer `kp_index`.
                kp = rawKpString.flatMap(parseKpThirds) ?? kpIndex
            }

            guard let resolvedKp = kp else {
                continue
            }

            valid.append(
                ParsedLiveKpRow(
                    rawTimeTag: rawTimeTag,
                    time: parsedTime,
                    kp: resolvedKp,
                    estimatedKp: estimatedKp,
                    kpIndex: kpIndex,
                    rawKpString: rawKpString
                )
            )
        }

        valid.sort { $0.time < $1.time }
        return valid
    }

    /// Parses NOAA SWPC's 1-minute estimated planetary K-index JSON (`planetary_k_index_1m.json`),
    /// returning the newest valid reading (`.last` after sorting ascending by UTC `time_tag`).
    static func parseLiveEstimatedKp(from data: Data) -> ObservedKpReading? {
        guard let latest = parseLiveEstimatedKpRows(from: data).last else { return nil }
        return ObservedKpReading(time: latest.time, kp: latest.kp)
    }

    /// Official NOAA SWPC 3-hour observed planetary K-index JSON endpoint (`noaa-planetary-k-index.json`).
    private func fetchObservedKpReading() async throws -> ObservedKpReading {
        guard let url = URL(string: "https://services.swpc.noaa.gov/products/noaa-planetary-k-index.json") else {
            throw URLError(.badURL)
        }

        let request = liveFeedRequest(url: url, timeout: 8)
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }

        let rows = Self.parseObservedKpRows(from: data)

        if let latest = rows.last {
            return ObservedKpReading(time: latest.time, kp: latest.kp)
        }
        throw URLError(.cannotParseResponse)
    }

    /// Official NOAA SWPC 3-day planetary K-index forecast JSON endpoint, with automatic
    /// `3-day-forecast.txt` backfill when end-of-day-3 slots are missing.
    private func fetchForecastPoints() async throws -> [KpForecastPoint] {
        guard let url = URL(string: "https://services.swpc.noaa.gov/products/noaa-planetary-k-index-forecast.json") else {
            throw URLError(.badURL)
        }

        var points: [KpForecastPoint] = []
        do {
            let request = liveFeedRequest(url: url, timeout: 10)
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                points = Self.parseForecastRows(from: data)
            }
        } catch {
            // Allow `3-day-forecast.txt` fallback below if the JSON endpoint failed.
        }

        let now = Date()
        if Self.needsDay3Backfill(points: points, now: now),
           let backfill = try? await fetchThreeDayForecastTextPoints(referenceDate: now),
           !backfill.isEmpty {
            points = Self.mergeForecastPoints(primary: points, backfill: backfill)
        }

        if points.isEmpty {
            throw URLError(.cannotParseResponse)
        }
        return points
    }

    /// Official NOAA SWPC `3-day-forecast.txt` endpoint used to backfill missing end-of-day-3 Kp slots.
    private func fetchThreeDayForecastTextPoints(referenceDate: Date = Date()) async throws -> [KpForecastPoint] {
        guard let url = URL(string: "https://services.swpc.noaa.gov/text/3-day-forecast.txt") else {
            throw URLError(.badURL)
        }

        let request = liveFeedRequest(url: url, timeout: 8)
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw URLError(.cannotDecodeContentData)
        }
        return Self.parseThreeDayForecastText(text, referenceDate: referenceDate)
    }

    /// Returns true when the forecast array is empty, ends before the final 21–00 UT slot of Day 3 (UTC),
    /// or has any missing 3-hour UTC slot between the current 3-hour bin and the end of Day 3
    /// (e.g. NOAA SWPC occasionally omits the current UTC day's predicted slots between observed and Day 2).
    static func needsDay3Backfill(points: [KpForecastPoint], now: Date = Date()) -> Bool {
        guard !points.isEmpty else { return true }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .gmt
        let startOfDayUTC = cal.startOfDay(for: now)
        let currentHourUTC = cal.component(.hour, from: now)
        let currentBinHour = (currentHourUTC / 3) * 3
        guard let currentBinStart = cal.date(byAdding: .hour, value: currentBinHour, to: startOfDayUTC),
              let expectedDay3LastSlot = cal.date(byAdding: .hour, value: 48 + 21, to: startOfDayUTC) else {
            return false
        }

        let presentKeys = Set(points.map { Int($0.time.timeIntervalSince1970.rounded()) })
        var cursor = currentBinStart
        while cursor <= expectedDay3LastSlot {
            let key = Int(cursor.timeIntervalSince1970.rounded())
            if !presentKeys.contains(key) {
                return true
            }
            guard let next = cal.date(byAdding: .hour, value: 3, to: cursor) else { break }
            cursor = next
        }
        return false
    }

    /// Merges backfill forecast slots into primary forecast points without overwriting any existing
    /// timestamp present in `primary`, returning ascending UTC-sorted points.
    static func mergeForecastPoints(
        primary: [KpForecastPoint],
        backfill: [KpForecastPoint]
    ) -> [KpForecastPoint] {
        var byTimestamp: [Int: KpForecastPoint] = [:]
        byTimestamp.reserveCapacity(primary.count + backfill.count)
        for pt in backfill {
            let key = Int(pt.time.timeIntervalSince1970.rounded())
            byTimestamp[key] = pt
        }
        for pt in primary {
            let key = Int(pt.time.timeIntervalSince1970.rounded())
            byTimestamp[key] = pt
        }
        return byTimestamp.values.sorted { $0.time < $1.time }
    }

    /// Parses NOAA SWPC's `3-day-forecast.txt` "NOAA Kp index breakdown" table into UTC `KpForecastPoint` bins.
    static func parseThreeDayForecastText(
        _ text: String,
        referenceDate: Date = Date()
    ) -> [KpForecastPoint] {
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = .gmt

        let monthMap: [String: Int] = [
            "jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6,
            "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12
        ]

        let lines = text.components(separatedBy: .newlines)

        // Extract issued year & month from `:Issued: 2026 Dec 23 1230 UTC` when present.
        var issuedYear = utcCal.component(.year, from: referenceDate)
        var issuedMonth = utcCal.component(.month, from: referenceDate)
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix(":issued:") {
                let tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                if tokens.count >= 3, let y = Int(tokens[1]), (1990...2100).contains(y) {
                    issuedYear = y
                    if let m = monthMap[tokens[2].lowercased().prefix(3).description] {
                        issuedMonth = m
                    }
                }
                break
            }
        }

        // Locate the "NOAA Kp index breakdown" section header and the 3-column date header line.
        guard let breakdownIdx = lines.firstIndex(where: {
            $0.lowercased().contains("noaa kp index breakdown")
        }) else {
            return []
        }

        var columnDates: [Date] = []
        var tableStartIdx = breakdownIdx + 1

        for idx in (breakdownIdx + 1)..<min(lines.count, breakdownIdx + 8) {
            let line = lines[idx].trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let tokens = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            var parsedCols: [Date] = []
            var i = 0
            while i + 1 < tokens.count {
                let mKey = String(tokens[i].lowercased().prefix(3))
                if let month = monthMap[mKey], let day = Int(tokens[i + 1]), (1...31).contains(day) {
                    var year = issuedYear
                    if issuedMonth == 12 && month == 1 {
                        year += 1
                    } else if issuedMonth == 1 && month == 12 {
                        year -= 1
                    }
                    if let d = utcCal.date(from: DateComponents(year: year, month: month, day: day, hour: 0, minute: 0, second: 0)) {
                        parsedCols.append(d)
                    }
                    i += 2
                } else {
                    i += 1
                }
            }
            if parsedCols.count == 3 {
                columnDates = parsedCols
                tableStartIdx = idx + 1
                break
            }
        }

        guard columnDates.count == 3 else { return [] }

        var results: [KpForecastPoint] = []
        results.reserveCapacity(24)

        for idx in tableStartIdx..<lines.count {
            let line = lines[idx].trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                if !results.isEmpty { break }
                continue
            }

            // Expect rows starting with e.g. `00-03UT`, `03-06UT`, ..., `21-00UT`.
            let upper = line.uppercased()
            guard upper.contains("UT") else {
                if !results.isEmpty { break }
                continue
            }

            // Strip parenthetical NOAA storm labels like `(G1)` so 3 Kp tokens split cleanly.
            let stripped = line.replacingOccurrences(
                of: #"\(\s*G[1-5]\s*\)"#,
                with: "",
                options: .regularExpression
            )
            let tokens = stripped.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard tokens.count >= 4 else { continue }

            let slotToken = tokens[0].uppercased()
            guard slotToken.hasSuffix("UT"),
                  let dashIdx = slotToken.firstIndex(of: "-"),
                  let startHour = Int(slotToken[..<dashIdx]),
                  (0...21).contains(startHour),
                  startHour % 3 == 0 else {
                continue
            }

            for col in 0..<3 {
                guard let kp = parseKpThirds(tokens[col + 1]),
                      let slotDate = utcCal.date(byAdding: .hour, value: startHour, to: columnDates[col]) else {
                    continue
                }
                results.append(KpForecastPoint(time: slotDate, kp: kp, status: "predicted"))
            }
        }

        return results.sorted { $0.time < $1.time }
    }

    /// Official NOAA SWPC solar wind telemetry: prefers Earth-arrival time-aligned propagated L1
    /// solar wind (`products/geospace/propagated-solar-wind-1-hour.json`) with automatic fallback
    /// to DSCOVR/ACE RTSW 1-minute magnetometer (`json/rtsw/rtsw_mag_1m.json`).
    private func fetchSolarWindMag() async throws -> SolarWindMagReading {
        if let propURL = URL(string: "https://services.swpc.noaa.gov/products/geospace/propagated-solar-wind-1-hour.json") {
            let propRequest = liveFeedRequest(url: propURL, timeout: 8)
            if let (data, response) = try? await session.data(for: propRequest),
               let http = response as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let reading = Self.parsePropagatedSolarWind(from: data) {
                return reading
            }
        }

        guard let url = URL(string: "https://services.swpc.noaa.gov/json/rtsw/rtsw_mag_1m.json") else {
            throw URLError(.badURL)
        }

        let request = liveFeedRequest(url: url, timeout: 8)
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }

        if let reading = Self.parseSolarWindMag(from: data) {
            return reading
        }
        throw URLError(.cannotParseResponse)
    }

    /// Computes the Newell et al. (2007) magnetopause coupling function:
    /// `dPhi/dt = v^(4/3) * B_T^(2/3) * sin^(8/3)(theta_c / 2)` (with `v` in km/s and `B` in nT).
    /// Quiet conditions are typically < 3,000; moderate substorms ~6,500–12,000; strong storms >= 12,000.
    static func computeNewellCoupling(
        speedKms: Double,
        byNt: Double?,
        bzNt: Double,
        btNt: Double? = nil
    ) -> Double? {
        guard speedKms.isFinite, speedKms > 50, speedKms < 3000,
              bzNt.isFinite, abs(bzNt) < 200 else {
            return nil
        }

        let resolvedBy: Double
        if let byNt, byNt.isFinite, abs(byNt) < 200 {
            resolvedBy = byNt
        } else if let btNt, btNt.isFinite, btNt > abs(bzNt), btNt < 250 {
            resolvedBy = sqrt(max(0.0, btNt * btNt - bzNt * bzNt))
        } else {
            resolvedBy = 0.0
        }

        let bTransverse = hypot(resolvedBy, bzNt)
        guard bTransverse > 0.0 else { return 0.0 }

        let clockAngle = atan2(abs(resolvedBy), bzNt)
        let sinHalf = max(0.0, sin(clockAngle / 2.0))
        let coupling = pow(speedKms, 4.0 / 3.0) * pow(bTransverse, 2.0 / 3.0) * pow(sinHalf, 8.0 / 3.0)
        return coupling.isFinite ? coupling : nil
    }

    /// Parses NOAA SWPC's Earth-arrival propagated L1 solar wind JSON
    /// (`products/geospace/propagated-solar-wind-1-hour.json`), time-aligning `Bz`, `Bt`, `By`, and
    /// bulk speed `v` to `propagated_time_tag` (Earth arrival), computing a 20-minute rolling mean
    /// and internal Newell coupling indicator.
    static func parsePropagatedSolarWind(
        from data: Data,
        now: Date = Date(),
        rollingWindowMinutes: Double = 20.0
    ) -> SolarWindMagReading? {
        guard let rawArray = try? JSONSerialization.jsonObject(with: data) as? [Any], !rawArray.isEmpty else {
            return nil
        }

        struct Sample {
            let arrivalTime: Date
            let bz: Double
            let by: Double?
            let bt: Double?
            let speed: Double?
        }

        var valid: [Sample] = []
        valid.reserveCapacity(rawArray.count)

        // 1. Standard NOAA 2D array:
        //    ["time_tag","speed","density","temperature","bx","by","bz","bt","vx","vy","vz","propagated_time_tag"]
        if let firstRow = rawArray.first as? [Any] {
            let header = firstRow.map { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "" }
            let propTimeIdx = header.firstIndex(of: "propagated_time_tag")
            let rawTimeIdx = header.firstIndex(of: "time_tag") ?? 0
            let speedIdx = header.firstIndex(of: "speed")
            let byIdx = header.firstIndex(where: { $0 == "by" || $0 == "by_gsm" })
            let bzIdx = header.firstIndex(where: { $0 == "bz" || $0 == "bz_gsm" })
            let btIdx = header.firstIndex(of: "bt")

            if let bzIdx {
                for element in rawArray.dropFirst() {
                    guard let row = element as? [Any], row.count > bzIdx else { continue }
                    guard let bz = parseFiniteDouble(row[bzIdx]), abs(bz) < 200 else { continue }

                    let propDate: Date? = {
                        guard let idx = propTimeIdx, row.count > idx, let str = row[idx] as? String else { return nil }
                        return parseUTCDate(str)
                    }()
                    let obsDate: Date? = {
                        guard row.count > rawTimeIdx, let str = row[rawTimeIdx] as? String else { return nil }
                        return parseUTCDate(str)
                    }()
                    guard let arrivalTime = propDate ?? obsDate else { continue }

                    let speed = speedIdx.flatMap { row.count > $0 ? parseFiniteDouble(row[$0]) : nil }
                        .flatMap { ($0 > 50 && $0 < 3000) ? $0 : nil }
                    let by = byIdx.flatMap { row.count > $0 ? parseFiniteDouble(row[$0]) : nil }
                        .flatMap { abs($0) < 200 ? $0 : nil }
                    let bt = btIdx.flatMap { row.count > $0 ? parseFiniteDouble(row[$0]) : nil }
                        .flatMap { ($0 >= 0 && $0 < 250) ? $0 : nil }

                    valid.append(Sample(arrivalTime: arrivalTime, bz: bz, by: by, bt: bt, speed: speed))
                }
            }
        }

        // 2. Object-array fallback
        if valid.isEmpty {
            for element in rawArray {
                guard let dict = element as? [String: Any] else { continue }
                guard let bz = parseFiniteDouble(dict["bz"] ?? dict["bz_gsm"]), abs(bz) < 200 else { continue }
                let propDate = (dict["propagated_time_tag"] as? String).flatMap(parseUTCDate)
                let obsDate = (dict["time_tag"] as? String).flatMap(parseUTCDate)
                guard let arrivalTime = propDate ?? obsDate else { continue }

                let speed = parseFiniteDouble(dict["speed"]).flatMap { ($0 > 50 && $0 < 3000) ? $0 : nil }
                let by = parseFiniteDouble(dict["by"] ?? dict["by_gsm"]).flatMap { abs($0) < 200 ? $0 : nil }
                let bt = parseFiniteDouble(dict["bt"]).flatMap { ($0 >= 0 && $0 < 250) ? $0 : nil }
                valid.append(Sample(arrivalTime: arrivalTime, bz: bz, by: by, bt: bt, speed: speed))
            }
        }

        guard !valid.isEmpty else { return nil }
        valid.sort { $0.arrivalTime < $1.arrivalTime }

        // Select the Earth-arriving sample: latest parcel arriving at or before `now + 10 min`,
        // or if all parcels are still >10 min in transit, the parcel arriving soonest relative to `now`.
        let arrivalHorizon = now.addingTimeInterval(10 * 60)
        let arrivedPool = valid.filter { $0.arrivalTime <= arrivalHorizon }
        let anchor: Sample
        let windowSamples: [Sample]
        let windowSecs = max(1.0, rollingWindowMinutes) * 60.0

        if let latestArrived = arrivedPool.last {
            anchor = latestArrived
            let cutoff = latestArrived.arrivalTime.addingTimeInterval(-windowSecs)
            let inWindow = arrivedPool.filter { $0.arrivalTime >= cutoff && $0.arrivalTime <= latestArrived.arrivalTime }
            windowSamples = inWindow.isEmpty ? [latestArrived] : inWindow
        } else if let soonest = valid.min(by: { abs($0.arrivalTime.timeIntervalSince(now)) < abs($1.arrivalTime.timeIntervalSince(now)) }) {
            anchor = soonest
            let endCutoff = soonest.arrivalTime.addingTimeInterval(windowSecs)
            let inWindow = valid.filter { $0.arrivalTime >= soonest.arrivalTime && $0.arrivalTime <= endCutoff }
            windowSamples = inWindow.isEmpty ? [soonest] : inWindow
        } else {
            return nil
        }

        let rollingBz = windowSamples.reduce(0.0) { $0 + $1.bz } / Double(windowSamples.count)
        let speeds = windowSamples.compactMap(\.speed)
        let avgSpeed = speeds.isEmpty ? anchor.speed : (speeds.reduce(0.0, +) / Double(speeds.count))
        let bts = windowSamples.compactMap(\.bt)
        let avgBt = bts.isEmpty ? anchor.bt : (bts.reduce(0.0, +) / Double(bts.count))
        let newellSamples = windowSamples.compactMap { s -> Double? in
            guard let v = s.speed ?? avgSpeed else { return nil }
            return computeNewellCoupling(speedKms: v, byNt: s.by, bzNt: s.bz, btNt: s.bt)
        }
        let avgNewell = newellSamples.isEmpty ? nil : (newellSamples.reduce(0.0, +) / Double(newellSamples.count))

        return SolarWindMagReading(
            time: anchor.arrivalTime,
            bzGsm: anchor.bz,
            bzRollingAvg: rollingBz,
            bt: avgBt,
            speedKms: avgSpeed,
            newellCoupling: avgNewell,
            isPropagated: true,
            sampleCount: windowSamples.count
        )
    }

    /// Parses NOAA SWPC RTSW 1-minute magnetometer JSON (`rtsw_mag_1m.json`), preferring the active
    /// L1 spacecraft, and computes both the latest Bz (GSM, with GSE fallback) and the sustained
    /// 20-minute rolling average Bz to reject brief transient magnetometer spikes.
    static func parseSolarWindMag(
        from data: Data,
        rollingWindowMinutes: Double = 20.0
    ) -> SolarWindMagReading? {
        struct RTSWRow: Decodable {
            let timeTag: String?
            let active: Bool?
            let bt: Double?
            let bzGsm: Double?
            let bzGse: Double?

            enum CodingKeys: String, CodingKey {
                case timeTag = "time_tag"
                case active
                case bt
                case bzGsm = "bz_gsm"
                case bzGse = "bz_gse"
            }
        }

        guard let rows = try? JSONDecoder().decode([RTSWRow].self, from: data) else {
            return nil
        }

        struct Sample {
            let time: Date?
            let bz: Double
            let bt: Double?
            let isActive: Bool
        }

        let valid: [Sample] = rows.compactMap { row in
            guard let bz = row.bzGsm ?? row.bzGse, bz.isFinite, abs(bz) < 200 else {
                return nil
            }
            let bt = row.bt.flatMap { $0.isFinite && $0 >= 0 && $0 < 250 ? $0 : nil }
            let time = row.timeTag.flatMap(parseUTCDate)
            return Sample(time: time, bz: bz, bt: bt, isActive: row.active ?? true)
        }

        guard !valid.isEmpty else { return nil }

        // Prefer active spacecraft readings, falling back to all valid rows if none flagged active.
        let activeOnly = valid.filter(\.isActive)
        let pool = activeOnly.isEmpty ? valid : activeOnly

        guard let latest = pool.max(by: { ($0.time ?? .distantPast) < ($1.time ?? .distantPast) }) ?? pool.first else {
            return nil
        }

        let windowSamples: [Sample]
        if let latestTime = latest.time {
            let cutoff = latestTime.addingTimeInterval(-max(1.0, rollingWindowMinutes) * 60.0)
            let inWindow = pool.filter { sample in
                guard let t = sample.time else { return false }
                return t >= cutoff && t <= latestTime
            }
            windowSamples = inWindow.isEmpty ? [latest] : inWindow
        } else {
            windowSamples = Array(pool.prefix(max(1, Int(rollingWindowMinutes))))
        }

        let rollingAvg = windowSamples.reduce(0.0) { $0 + $1.bz } / Double(windowSamples.count)
        return SolarWindMagReading(
            time: latest.time,
            bzGsm: latest.bz,
            bzRollingAvg: rollingAvg,
            bt: latest.bt,
            sampleCount: windowSamples.count
        )
    }

    /// Fetches NOAA SWPC `products/noaa-scales.json` bypassing `URLCache` and extracts key `"0"`'s G-scale.
    private func fetchNoaaCurrentGScale() async throws -> NoaaGScaleReading {
        guard let url = URL(string: "https://services.swpc.noaa.gov/products/noaa-scales.json") else {
            throw URLError(.badURL)
        }
        let request = liveFeedRequest(url: url, timeout: 8)
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        guard let parsed = Self.parseNoaaCurrentGScale(from: data) else {
            throw URLError(.cannotParseResponse)
        }
        return parsed
    }

    /// Parses NOAA SWPC `products/noaa-scales.json` key `"0"` (`G.Scale` `"0"..."5"` and `G.Text`),
    /// safely tolerating null/missing `R` and `S` fields on any day entry (`"-1"`, `"0"`, `"1"..."3"`).
    static func parseNoaaCurrentGScale(from data: Data) -> NoaaGScaleReading? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = root["0"] as? [String: Any],
              let gDict = current["G"] as? [String: Any] else {
            return nil
        }

        let rawScale = gDict["Scale"]
        let parsedScale: Int? = {
            if let str = rawScale as? String {
                return Int(str.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if let num = rawScale as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() {
                return num.intValue
            }
            return nil
        }()

        guard let scale = parsedScale, (0...5).contains(scale) else {
            return nil
        }

        let text: String? = (gDict["Text"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty

        let observedAt: Date? = {
            guard let dateStamp = current["DateStamp"] as? String,
                  let timeStamp = current["TimeStamp"] as? String else {
                return nil
            }
            return parseUTCDate("\(dateStamp) \(timeStamp)")
        }()

        return NoaaGScaleReading(scale: scale, text: text, observedAt: observedAt)
    }

    /// Fetches NOAA SWPC official bulletins (`products/alerts.json`) bypassing `URLCache`.
    /// Returns `nil` on network/HTTP failure (so `CachedFeedSlot` preserves the last known good list)
    /// and `[]` on HTTP 200 with no active geomagnetic bulletins.
    private func fetchActiveGeomagneticBulletinsResult(now: Date = Date()) async -> [NoaaGeomagneticBulletin]? {
        guard let url = URL(string: "https://services.swpc.noaa.gov/products/alerts.json") else {
            return nil
        }
        do {
            let request = liveFeedRequest(url: url, timeout: 8)
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return nil
            }
            return Self.parseActiveGeomagneticBulletins(from: data, now: now)
        } catch {
            return nil
        }
    }

    /// Parses NOAA SWPC `products/alerts.json` (~30 days of newest-first bulletins with no `"active"` flag)
    /// and returns only currently in-force, unsuperseded geomagnetic bulletins:
    /// - Resolves composite `(product_id, serialNumber)` deduplication, `CANCEL WARNING`/`CANCEL WATCH`,
    ///   and `EXTENDED WARNING` (`Extension to Serial Number:` + `Now Valid Until:`).
    /// - Drops `SUM*` summaries and `ALTK04`; keeps `WARK04` at `gScale = 0` for optional Aurora sheet display.
    /// - Alerts (`ALTK05`–`ALTK09`): active only during their 3-hour UTC `Synoptic Period:` (supporting `2400` and optional `UTC`).
    /// - Warnings (`WARK05`–`WARK07`, plus optional `WARK04`): active only while `now < validUntil`, checking body `NOAA Scale:` for G4/G5.
    /// - Watches (`WATA20`/`30`/`50`/`99`): keeps only the newest unsuperseded watch and parses per-day
    ///   `Highest Storm Level Predicted by Day:` entries, ignoring `None (Below G1)` days.
    static func parseActiveGeomagneticBulletins(
        from data: Data,
        now: Date = Date()
    ) -> [NoaaGeomagneticBulletin] {
        struct RawAlertItem: Decodable {
            let productId: String?
            let issueDatetime: String?
            let message: String?

            enum CodingKeys: String, CodingKey {
                case productId = "product_id"
                case issueDatetime = "issue_datetime"
                case message
            }
        }

        struct CompositeKey: Hashable {
            let group: String
            let serial: Int
        }

        struct IntermediateBulletin {
            let productId: String
            let messageCode: String
            let serialNumber: Int
            let kind: NoaaBulletinKind
            let issueTime: Date
            let isCancel: Bool
            let cancelSerial: Int?
            let isExtended: Bool
            let extensionToSerial: Int?
            let bodyLines: [String]
        }

        guard let items = try? JSONDecoder().decode([RawAlertItem].self, from: data), !items.isEmpty else {
            return []
        }

        let allowedAlertCodes: [String: Int] = [
            "ALTK05": 1, "ALTK06": 2, "ALTK07": 3, "ALTK08": 4, "ALTK09": 5
        ]
        let allowedWarningCodes: [String: Int] = [
            "WARK04": 0, "WARK05": 1, "WARK06": 2, "WARK07": 3
        ]
        let allowedWatchCodes: [String: Int] = [
            "WATA20": 1, "WATA30": 2, "WATA50": 3, "WATA99": 4
        ]

        var parsedRecords: [IntermediateBulletin] = []
        parsedRecords.reserveCapacity(items.count)

        for item in items {
            guard let rawMsg = item.message, !rawMsg.isEmpty else { continue }
            let normalized = rawMsg
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
            let lines = normalized.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }

            guard let messageCode = extractHeaderValue(prefix: "Space Weather Message Code:", in: lines)?
                .uppercased()
                .split(whereSeparator: { $0.isWhitespace })
                .first
                .map(String.init) else {
                continue
            }

            // Drop all summary messages and non-geomagnetic / ALTK04 entries
            if messageCode.hasPrefix("SUM") || lines.contains(where: { $0.uppercased().hasPrefix("SUMMARY:") }) {
                continue
            }
            let kind: NoaaBulletinKind
            if allowedAlertCodes[messageCode] != nil {
                kind = .alert
            } else if allowedWarningCodes[messageCode] != nil {
                kind = .warning
            } else if allowedWatchCodes[messageCode] != nil {
                kind = .watch
            } else {
                continue
            }

            guard let serialStr = extractHeaderValue(prefix: "Serial Number:", in: lines),
                  let serial = Int(serialStr.split(whereSeparator: { !$0.isNumber }).first.map(String.init) ?? "") else {
                continue
            }

            let productId = (item.productId?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()).flatMap(\.nilIfEmpty)
                ?? messageCode

            let issueTime = extractHeaderValue(prefix: "Issue Time:", in: lines).flatMap(parseBulletinUTCDate)
                ?? item.issueDatetime.flatMap(parseUTCDate)
                ?? Date.distantPast

            let cancelSerial = extractHeaderValue(prefix: "Cancel Serial Number:", in: lines)
                .flatMap { Int($0.split(whereSeparator: { !$0.isNumber }).first.map(String.init) ?? "") }
            let isCancel = cancelSerial != nil || lines.contains(where: { line in
                let upper = line.uppercased()
                return upper.hasPrefix("CANCEL WARNING") || upper.hasPrefix("CANCEL WATCH")
            })

            let extensionToSerial = extractHeaderValue(prefix: "Extension to Serial Number:", in: lines)
                .flatMap { Int($0.split(whereSeparator: { !$0.isNumber }).first.map(String.init) ?? "") }
            let isExtended = extensionToSerial != nil || lines.contains(where: {
                $0.uppercased().hasPrefix("EXTENDED WARNING")
            })

            parsedRecords.append(IntermediateBulletin(
                productId: productId,
                messageCode: messageCode,
                serialNumber: serial,
                kind: kind,
                issueTime: issueTime,
                isCancel: isCancel,
                cancelSerial: cancelSerial,
                isExtended: isExtended,
                extensionToSerial: extensionToSerial,
                bodyLines: lines
            ))
        }

        guard !parsedRecords.isEmpty else { return [] }

        // Sort newest-first and deduplicate by composite (product_id, serialNumber) keeping the latest correction.
        parsedRecords.sort { lhs, rhs in
            if lhs.issueTime != rhs.issueTime { return lhs.issueTime > rhs.issueTime }
            return lhs.serialNumber > rhs.serialNumber
        }

        var seenKeys = Set<CompositeKey>()
        var deduped: [IntermediateBulletin] = []
        deduped.reserveCapacity(parsedRecords.count)
        for rec in parsedRecords {
            let key = CompositeKey(group: rec.productId, serial: rec.serialNumber)
            if seenKeys.insert(key).inserted {
                deduped.append(rec)
            }
        }

        // Collect cancelled and superseded serial numbers across composite keys.
        var cancelledKeys = Set<CompositeKey>()
        var supersededKeys = Set<CompositeKey>()
        for rec in deduped {
            if rec.isCancel, let target = rec.cancelSerial {
                cancelledKeys.insert(CompositeKey(group: rec.productId, serial: target))
                cancelledKeys.insert(CompositeKey(group: rec.messageCode, serial: target))
            }
            if let extTarget = rec.extensionToSerial {
                supersededKeys.insert(CompositeKey(group: rec.productId, serial: extTarget))
                supersededKeys.insert(CompositeKey(group: rec.messageCode, serial: extTarget))
            }
        }

        let activeCandidates = deduped.filter { rec in
            guard !rec.isCancel else { return false }
            let prodKey = CompositeKey(group: rec.productId, serial: rec.serialNumber)
            let codeKey = CompositeKey(group: rec.messageCode, serial: rec.serialNumber)
            return !cancelledKeys.contains(prodKey)
                && !cancelledKeys.contains(codeKey)
                && !supersededKeys.contains(prodKey)
                && !supersededKeys.contains(codeKey)
        }

        var inForce: [NoaaGeomagneticBulletin] = []
        var newestWatchCandidate: IntermediateBulletin?

        for rec in activeCandidates {
            switch rec.kind {
            case .alert:
                let baseScale = allowedAlertCodes[rec.messageCode] ?? 0
                let bodyScale = extractBodyNoaaGScale(in: rec.bodyLines)
                let scale = max(baseScale, bodyScale ?? 0)
                guard scale >= 1,
                      let periodStr = extractHeaderValue(prefix: "Synoptic Period:", in: rec.bodyLines) else {
                    continue
                }
                let thresholdDate = extractHeaderValue(prefix: "Threshold Reached:", in: rec.bodyLines)
                    .flatMap(parseBulletinUTCDate)
                let anchorDate = thresholdDate ?? rec.issueTime
                guard let interval = parseSynopticPeriod(
                    periodStr,
                    anchorUTCDate: anchorDate,
                    isAnchorThreshold: thresholdDate != nil
                ) else {
                    continue
                }
                let bulletin = NoaaGeomagneticBulletin(
                    productId: rec.productId,
                    messageCode: rec.messageCode,
                    serialNumber: rec.serialNumber,
                    kind: .alert,
                    gScale: scale,
                    issueTime: rec.issueTime,
                    validFrom: interval.start,
                    validUntil: interval.end
                )
                if bulletin.isInForce(at: now) {
                    inForce.append(bulletin)
                }

            case .warning:
                let baseScale = allowedWarningCodes[rec.messageCode] ?? 0
                let bodyScale = rec.messageCode == "WARK04" ? nil : extractBodyNoaaGScale(in: rec.bodyLines)
                let scale = rec.messageCode == "WARK04" ? 0 : max(baseScale, bodyScale ?? 0)
                let noaaScaleLineHasOrGreater = rec.bodyLines.contains { line in
                    let lower = line.lowercased()
                    return lower.hasPrefix("noaa scale:") && lower.contains("or greater")
                }
                let bodyHasOrGreater = rec.bodyLines.contains { $0.lowercased().contains("or greater") }
                let bodyExplicitlyEscalatedWithoutOpenEnd = (bodyScale ?? 0) > baseScale && !noaaScaleLineHasOrGreater
                let isOpenEnded: Bool = {
                    guard scale >= 1 && scale < 5 else { return false }
                    if noaaScaleLineHasOrGreater { return true }
                    if bodyExplicitlyEscalatedWithoutOpenEnd { return false }
                    return rec.messageCode == "WARK07" || bodyHasOrGreater
                }()
                let validFrom = extractHeaderValue(prefix: "Valid From:", in: rec.bodyLines)
                    .flatMap(parseBulletinUTCDate)
                let validUntil = (extractHeaderValue(prefix: "Now Valid Until:", in: rec.bodyLines)
                    ?? extractHeaderValue(prefix: "Valid To:", in: rec.bodyLines))
                    .flatMap(parseBulletinUTCDate)
                guard let validUntil else { continue }
                let bulletin = NoaaGeomagneticBulletin(
                    productId: rec.productId,
                    messageCode: rec.messageCode,
                    serialNumber: rec.serialNumber,
                    kind: .warning,
                    gScale: scale,
                    issueTime: rec.issueTime,
                    validFrom: validFrom,
                    validUntil: validUntil,
                    isExtended: rec.isExtended,
                    isOpenEnded: isOpenEnded
                )
                if bulletin.isInForce(at: now) {
                    inForce.append(bulletin)
                }

            case .watch:
                // Newest unsuperseded watch supersedes all earlier watches.
                if newestWatchCandidate == nil {
                    newestWatchCandidate = rec
                }
            }
        }

        if let watchRec = newestWatchCandidate {
            let dayLevels = parseWatchDayLevels(in: watchRec.bodyLines, issueTimeUTC: watchRec.issueTime)
            let maxActiveDayScale = dayLevels
                .filter { $0.gScale >= 1 && ($0.utcDayInterval.map { $0.end > now } ?? false) }
                .map(\.gScale)
                .max() ?? 0
            let latestValidUntil = dayLevels
                .filter { $0.gScale >= 1 }
                .compactMap { $0.utcDayInterval?.end }
                .max()

            if maxActiveDayScale >= 1 {
                let watchBulletin = NoaaGeomagneticBulletin(
                    productId: watchRec.productId,
                    messageCode: watchRec.messageCode,
                    serialNumber: watchRec.serialNumber,
                    kind: .watch,
                    gScale: maxActiveDayScale,
                    issueTime: watchRec.issueTime,
                    validFrom: watchRec.issueTime,
                    validUntil: latestValidUntil,
                    watchDayLevels: dayLevels
                )
                if watchBulletin.isInForce(at: now) {
                    inForce.append(watchBulletin)
                }
            }
        }

        let priority: (NoaaBulletinKind) -> Int = { kind in
            switch kind {
            case .alert: return 3
            case .warning: return 2
            case .watch: return 1
            }
        }
        return inForce.sorted { lhs, rhs in
            let lhsScale = lhs.displayScale(at: now)
            let rhsScale = rhs.displayScale(at: now)
            if lhsScale != rhsScale { return lhsScale > rhsScale }
            if lhs.kind != rhs.kind { return priority(lhs.kind) > priority(rhs.kind) }
            return lhs.issueTime > rhs.issueTime
        }
    }

    private static func extractHeaderValue(prefix: String, in lines: [String]) -> String? {
        let lowerPrefix = prefix.lowercased()
        for line in lines {
            if line.lowercased().hasPrefix(lowerPrefix) {
                let startIdx = line.index(line.startIndex, offsetBy: prefix.count)
                let val = line[startIdx...].trimmingCharacters(in: .whitespacesAndNewlines)
                if !val.isEmpty {
                    return val
                }
            }
        }
        return nil
    }

    /// Scans bulletin body lines for `NOAA Scale: G1 - Minor` .. `G5 - Extreme` (case-insensitive).
    private static func extractBodyNoaaGScale(in lines: [String]) -> Int? {
        var highest: Int?
        for line in lines {
            let lower = line.lowercased()
            guard lower.hasPrefix("noaa scale:") else { continue }
            if let match = line.range(of: #"G([1-5])"#, options: [.regularExpression, .caseInsensitive]) {
                let token = String(line[match]).dropFirst()
                if let level = Int(token), (1...5).contains(level) {
                    highest = max(highest ?? 0, level)
                }
            }
        }
        return highest
    }

    /// Parses SWPC bulletin UTC dates such as `2026 Dec 24 2359 UTC` or `2026 Dec 24 2400 UTC`.
    static func parseBulletinUTCDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let monthMap: [String: Int] = [
            "jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6,
            "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12
        ]
        let tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard tokens.count >= 4,
              let year = Int(tokens[0]), (1990...2100).contains(year),
              let month = monthMap[String(tokens[1].lowercased().prefix(3))],
              let day = Int(tokens[2]), (1...31).contains(day) else {
            return nil
        }
        let hhmmDigits = tokens[3].filter(\.isNumber)
        guard hhmmDigits.count == 4,
              let hour = Int(hhmmDigits.prefix(2)),
              let minute = Int(hhmmDigits.suffix(2)),
              (0...59).contains(minute),
              (0...24).contains(hour) else {
            return nil
        }

        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = .gmt
        if hour == 24 && minute == 0 {
            guard let base = utcCal.date(from: DateComponents(year: year, month: month, day: day, hour: 0, minute: 0, second: 0)) else {
                return nil
            }
            return utcCal.date(byAdding: .day, value: 1, to: base)
        }
        guard hour < 24 else { return nil }
        return utcCal.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: 0))
    }

    /// Parses a 3-hour UTC `Synoptic Period:` (`1800-2100`, `2100-2400 UTC`, etc.),
    /// converting `2400` to `00:00` of the next UTC calendar day.
    static func parseSynopticPeriod(
        _ raw: String,
        anchorUTCDate: Date,
        isAnchorThreshold: Bool = true
    ) -> DateInterval? {
        let cleaned = raw
            .uppercased()
            .replacingOccurrences(of: "UTC", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = cleaned.split(separator: "-").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2 else { return nil }

        let startDigits = parts[0].filter(\.isNumber)
        let endDigits = parts[1].filter(\.isNumber)
        guard startDigits.count == 4, endDigits.count == 4,
              let startH = Int(startDigits.prefix(2)), let startM = Int(startDigits.suffix(2)),
              let endH = Int(endDigits.prefix(2)), let endM = Int(endDigits.suffix(2)),
              (0...23).contains(startH), (0...59).contains(startM),
              (0...24).contains(endH), (0...59).contains(endM) else {
            return nil
        }

        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = .gmt
        var dayStart = utcCal.startOfDay(for: anchorUTCDate)

        func buildInterval(for baseDay: Date) -> DateInterval? {
            guard let start = utcCal.date(byAdding: DateComponents(hour: startH, minute: startM), to: baseDay) else {
                return nil
            }
            let end: Date?
            if endH == 24 && endM == 0 {
                end = utcCal.date(byAdding: .day, value: 1, to: baseDay)
            } else if endH < 24 {
                if let candidate = utcCal.date(byAdding: DateComponents(hour: endH, minute: endM), to: baseDay) {
                    end = candidate > start ? candidate : utcCal.date(byAdding: .day, value: 1, to: candidate)
                } else {
                    end = nil
                }
            } else {
                end = nil
            }
            guard let resolvedEnd = end, resolvedEnd > start else { return nil }
            return DateInterval(start: start, end: resolvedEnd)
        }

        guard var interval = buildInterval(for: dayStart) else { return nil }
        // Guard midnight rollover when Threshold Reached is absent and Issue Time lands just past 00:00 UTC for 2100-2400.
        if !isAnchorThreshold && interval.start.timeIntervalSince(anchorUTCDate) > 12 * 3600 {
            if let prevDay = utcCal.date(byAdding: .day, value: -1, to: dayStart),
               let shifted = buildInterval(for: prevDay) {
                dayStart = prevDay
                interval = shifted
            }
        }
        return interval
    }

    /// Parses per-day storm levels under `Highest Storm Level Predicted by Day:` (`MMM dd: ...`),
    /// explicitly mapping `None (Below G1)` to `0` and reading exact `G1`–`G5` values.
    static func parseWatchDayLevels(in lines: [String], issueTimeUTC: Date) -> [NoaaWatchDayLevel] {
        guard let headerIdx = lines.firstIndex(where: {
            $0.lowercased().contains("highest storm level predicted by day")
        }) else {
            return []
        }

        var blockParts: [String] = []
        for idx in (headerIdx + 1)..<min(lines.count, headerIdx + 10) {
            let line = lines[idx]
            let lower = line.lowercased()
            if line.isEmpty || lower.hasPrefix("this supersedes") || lower.hasPrefix("comment:") || lower.hasPrefix("noaa ") {
                if !blockParts.isEmpty { break }
                continue
            }
            blockParts.append(line)
        }

        let block = blockParts.joined(separator: "   ")
        guard !block.isEmpty else { return [] }

        let monthMap: [String: Int] = [
            "jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6,
            "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12
        ]

        guard let regex = try? NSRegularExpression(
            pattern: #"\b(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+(\d{1,2})\s*:\s*"#,
            options: [.caseInsensitive]
        ) else {
            return []
        }

        let nsBlock = block as NSString
        let matches = regex.matches(in: block, range: NSRange(location: 0, length: nsBlock.length))
        guard !matches.isEmpty else { return [] }

        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = .gmt
        let issueYear = utcCal.component(.year, from: issueTimeUTC)
        let issueMonth = utcCal.component(.month, from: issueTimeUTC)

        var results: [NoaaWatchDayLevel] = []
        results.reserveCapacity(matches.count)

        for (idx, match) in matches.enumerated() {
            let monthStr = nsBlock.substring(with: match.range(at: 1)).lowercased()
            let dayStr = nsBlock.substring(with: match.range(at: 2))
            guard let month = monthMap[monthStr], let day = Int(dayStr), (1...31).contains(day) else {
                continue
            }

            let valStart = match.range.location + match.range.length
            let valEnd = (idx + 1 < matches.count) ? matches[idx + 1].range.location : nsBlock.length
            let valueText = nsBlock.substring(with: NSRange(location: valStart, length: max(0, valEnd - valStart)))
                .trimmingCharacters(in: .whitespacesAndNewlines)

            var year = issueYear
            if issueMonth == 12 && month == 1 {
                year += 1
            } else if issueMonth == 1 && month == 12 {
                year -= 1
            }

            let lowerVal = valueText.lowercased()
            let dayScale: Int
            if lowerVal.contains("none") || lowerVal.contains("below g1") {
                dayScale = 0
            } else if let gRange = valueText.range(of: #"G([1-5])"#, options: [.regularExpression, .caseInsensitive]),
                      let parsed = Int(String(valueText[gRange]).dropFirst()),
                      (1...5).contains(parsed) {
                dayScale = parsed
            } else {
                dayScale = 0
            }

            results.append(NoaaWatchDayLevel(
                utcYear: year,
                utcMonth: month,
                utcDay: day,
                gScale: dayScale
            ))
        }

        return results
    }

    /// Fetches latest live L1 magnetometer reading from `json/rtsw/rtsw_mag_1m.json` bypassing `URLCache`.
    private func fetchRTSWMagLatest() async throws -> RTSWMagLatest {
        guard let url = URL(string: "https://services.swpc.noaa.gov/json/rtsw/rtsw_mag_1m.json") else {
            throw URLError(.badURL)
        }
        let request = liveFeedRequest(url: url, timeout: 8)
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        guard let parsed = Self.parseRTSWMagLatest(from: data) else {
            throw URLError(.cannotParseResponse)
        }
        return parsed
    }

    /// Parses NOAA SWPC `rtsw_mag_1m.json`: filters rows with `active == true` (falling back to
    /// the latest valid non-null row only if no row is flagged active), sorts ascending by UTC `time_tag`,
    /// and selects `.last` (supporting DSCOVR, ACE, SOLAR-1, and IMAP).
    static func parseRTSWMagLatest(from data: Data) -> RTSWMagLatest? {
        struct Row: Decodable {
            let timeTag: String?
            let active: Bool?
            let source: String?
            let bzGsm: Double?
            let bzGse: Double?
            let bt: Double?

            enum CodingKeys: String, CodingKey {
                case timeTag = "time_tag"
                case active
                case source
                case bzGsm = "bz_gsm"
                case bzGse = "bz_gse"
                case bt
            }
        }

        guard let rows = try? JSONDecoder().decode([Row].self, from: data), !rows.isEmpty else {
            return nil
        }

        struct Candidate {
            let time: Date
            let bz: Double?
            let bt: Double?
            let source: String?
            let isActive: Bool
        }

        let valid: [Candidate] = rows.compactMap { row in
            guard let time = row.timeTag.flatMap(parseUTCDate) else { return nil }
            let bz = (row.bzGsm ?? row.bzGse).flatMap { ($0.isFinite && abs($0) < 200) ? $0 : nil }
            let bt = row.bt.flatMap { ($0.isFinite && $0 >= 0 && $0 < 250) ? $0 : nil }
            guard bz != nil || bt != nil else { return nil }
            return Candidate(
                time: time,
                bz: bz,
                bt: bt,
                source: row.source?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                isActive: row.active == true
            )
        }

        guard !valid.isEmpty else { return nil }
        let activeOnly = valid.filter(\.isActive)
        let pool = (activeOnly.isEmpty ? valid : activeOnly).sorted { $0.time < $1.time }
        guard let latest = pool.last else { return nil }

        return RTSWMagLatest(
            time: latest.time,
            bzGsm: latest.bz,
            bt: latest.bt,
            spacecraft: latest.source
        )
    }

    /// Fetches latest live L1 plasma reading from `json/rtsw/rtsw_wind_1m.json` bypassing `URLCache`.
    private func fetchRTSWWindLatest() async throws -> RTSWWindLatest {
        guard let url = URL(string: "https://services.swpc.noaa.gov/json/rtsw/rtsw_wind_1m.json") else {
            throw URLError(.badURL)
        }
        let request = liveFeedRequest(url: url, timeout: 8)
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        guard let parsed = Self.parseRTSWWindLatest(from: data) else {
            throw URLError(.cannotParseResponse)
        }
        return parsed
    }

    /// Parses NOAA SWPC `rtsw_wind_1m.json`: filters rows with `active == true` (falling back to
    /// the latest valid non-null row only if no row is flagged active), sorts ascending by UTC `time_tag`,
    /// and selects `.last` (supporting DSCOVR, ACE, SOLAR-1, and IMAP).
    static func parseRTSWWindLatest(from data: Data) -> RTSWWindLatest? {
        struct Row: Decodable {
            let timeTag: String?
            let active: Bool?
            let source: String?
            let protonSpeed: Double?
            let protonDensity: Double?

            enum CodingKeys: String, CodingKey {
                case timeTag = "time_tag"
                case active
                case source
                case protonSpeed = "proton_speed"
                case protonDensity = "proton_density"
            }
        }

        guard let rows = try? JSONDecoder().decode([Row].self, from: data), !rows.isEmpty else {
            return nil
        }

        struct Candidate {
            let time: Date
            let speed: Double?
            let density: Double?
            let source: String?
            let isActive: Bool
        }

        let valid: [Candidate] = rows.compactMap { row in
            guard let time = row.timeTag.flatMap(parseUTCDate) else { return nil }
            let speed = row.protonSpeed.flatMap { ($0.isFinite && $0 > 50 && $0 < 3000) ? $0 : nil }
            let density = row.protonDensity.flatMap { ($0.isFinite && $0 >= 0 && $0 < 500) ? $0 : nil }
            guard speed != nil || density != nil else { return nil }
            return Candidate(
                time: time,
                speed: speed,
                density: density,
                source: row.source?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                isActive: row.active == true
            )
        }

        guard !valid.isEmpty else { return nil }
        let activeOnly = valid.filter(\.isActive)
        let pool = (activeOnly.isEmpty ? valid : activeOnly).sorted { $0.time < $1.time }
        guard let latest = pool.last else { return nil }

        return RTSWWindLatest(
            time: latest.time,
            speedKms: latest.speed,
            densityPcm3: latest.density,
            spacecraft: latest.source
        )
    }

    /// Convenience returning just the latest valid observed Kp value.
    static func parseObservedKp(from data: Data) -> Double? {
        parseObservedReading(from: data)?.kp
    }

    /// Parses all valid rows from NOAA SWPC's 3-hour observed planetary K-index JSON
    /// (`noaa-planetary-k-index.json`), supporting both 2D arrays (string or numeric cells)
    /// and object arrays, strictly parsing `time_tag` as UTC, filtering invalid/out-of-range
    /// (`0...9`) rows, and sorting ascending by `time_tag`.
    static func parseObservedKpRows(from data: Data) -> [ParsedObservedKpRow] {
        guard let rawArray = try? JSONSerialization.jsonObject(with: data) as? [Any], !rawArray.isEmpty else {
            return []
        }

        var valid: [ParsedObservedKpRow] = []
        valid.reserveCapacity(rawArray.count)

        // 1. Standard NOAA 2D array (header + mixed string/numeric rows)
        if let firstRow = rawArray.first as? [Any] {
            let header = firstRow.map { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "" }
            let timeIdx = header.firstIndex(of: "time_tag") ?? 0
            let kpIdx = header.firstIndex(where: { $0 == "kp" || $0 == "kp_index" || $0 == "estimated_kp" }) ?? 1

            for element in rawArray {
                guard let row = element as? [Any],
                      row.count > max(timeIdx, kpIdx),
                      let rawTimeTag = row[timeIdx] as? String,
                      let parsedTime = parseUTCDate(rawTimeTag),
                      let kp = parseKpNumber(row[kpIdx]) else {
                    continue
                }
                valid.append(ParsedObservedKpRow(rawTimeTag: rawTimeTag, time: parsedTime, kp: kp))
            }
        }

        // 2. Object-array JSON format: [{"time_tag": "...", "Kp": 2.67}] or {"kp": "2.67"}
        if valid.isEmpty {
            for element in rawArray {
                guard let dict = element as? [String: Any],
                      let rawTimeTag = dict["time_tag"] as? String,
                      let parsedTime = parseUTCDate(rawTimeTag) else {
                    continue
                }
                let kp = parseKpNumber(dict["Kp"])
                    ?? parseKpNumber(dict["kp"])
                    ?? parseKpNumber(dict["estimated_kp"])
                    ?? parseKpNumber(dict["kp_index"])
                guard let kp else { continue }
                valid.append(ParsedObservedKpRow(rawTimeTag: rawTimeTag, time: parsedTime, kp: kp))
            }
        }

        valid.sort { $0.time < $1.time }
        return valid
    }

    /// Parses the latest valid observed Kp entry (`.last` after sorting ascending by UTC `time_tag`),
    /// skipping header, null, invalid, and out-of-range (`0...9`) rows.
    static func parseObservedReading(from data: Data) -> ObservedKpReading? {
        guard let latest = parseObservedKpRows(from: data).last else { return nil }
        return ObservedKpReading(time: latest.time, kp: latest.kp)
    }

    static func parseForecastRows(from data: Data) -> [KpForecastPoint] {
        guard let rawArray = try? JSONSerialization.jsonObject(with: data) as? [Any], !rawArray.isEmpty else {
            return []
        }

        var parsed: [KpForecastPoint] = []
        parsed.reserveCapacity(rawArray.count)

        // 1. Standard NOAA 2D array (header + mixed string/numeric cells):
        //    [["time_tag","kp","observed","noaa_scale"], ["2026-12-21 18:00:00", "4.67", "predicted", "G1"], ...]
        if let firstRow = rawArray.first as? [Any] {
            let header = firstRow.map { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "" }
            let timeIdx = header.firstIndex(of: "time_tag") ?? 0
            let kpIdx = header.firstIndex(where: { $0 == "kp" || $0 == "estimated_kp" || $0 == "kp_index" }) ?? 1
            let statusIdx = header.firstIndex(where: { $0 == "observed" || $0 == "status" }) ?? 2

            for element in rawArray {
                guard let row = element as? [Any],
                      row.count > max(timeIdx, kpIdx),
                      let rawTimeTag = row[timeIdx] as? String,
                      let date = parseUTCDate(rawTimeTag),
                      let kp = parseKpNumber(row[kpIdx]) else {
                    continue
                }
                let rawStatus = (row.count > statusIdx ? (row[statusIdx] as? String) : nil)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? "predicted"
                parsed.append(KpForecastPoint(
                    time: date,
                    kp: kp,
                    status: rawStatus.isEmpty ? "predicted" : rawStatus
                ))
            }
        }

        // 2. Object-array JSON format: [{"time_tag":..., "kp": 4.67, "observed":"predicted"}]
        if parsed.isEmpty {
            for element in rawArray {
                guard let dict = element as? [String: Any],
                      let rawTimeTag = dict["time_tag"] as? String,
                      let date = parseUTCDate(rawTimeTag) else {
                    continue
                }
                let kp = parseKpNumber(dict["kp"])
                    ?? parseKpNumber(dict["Kp"])
                    ?? parseKpNumber(dict["estimated_kp"])
                    ?? parseKpNumber(dict["kp_index"])
                guard let kp else { continue }
                let rawStatus = ((dict["observed"] as? String) ?? (dict["status"] as? String) ?? "predicted")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                parsed.append(KpForecastPoint(
                    time: date,
                    kp: kp,
                    status: rawStatus.isEmpty ? "predicted" : rawStatus
                ))
            }
        }

        return parsed.sorted { $0.time < $1.time }
    }

    private nonisolated struct UTCDateParserCache {
        let formatters: [DateFormatter]
        let isoFractional: ISO8601DateFormatter
        let isoStandard: ISO8601DateFormatter

        init() {
            let formats = [
                "yyyy-MM-dd HH:mm:ss.SSS'Z'",
                "yyyy-MM-dd HH:mm:ss'Z'",
                "yyyy-MM-dd HH:mm:ss.SSS",
                "yyyy-MM-dd HH:mm:ss",
                "yyyy-MM-dd'T'HH:mm:ss.SSS",
                "yyyy-MM-dd'T'HH:mm:ss"
            ]
            let posix = Locale(identifier: "en_US_POSIX")
            let gregorian = Calendar(identifier: .gregorian)
            let utc = TimeZone(secondsFromGMT: 0)
            self.formatters = formats.map { format in
                let f = DateFormatter()
                f.locale = posix
                f.calendar = gregorian
                f.timeZone = utc
                f.dateFormat = format
                return f
            }
            let isoF = ISO8601DateFormatter()
            isoF.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            self.isoFractional = isoF

            let isoS = ISO8601DateFormatter()
            isoS.formatOptions = [.withInternetDateTime]
            self.isoStandard = isoS
        }
    }

    private nonisolated static let utcParserLock = OSAllocatedUnfairLock(initialState: UTCDateParserCache())

    /// Parses NOAA SWPC UTC timestamp strings (including `.000` fractional seconds and ISO-8601).
    nonisolated static func parseUTCDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        return utcParserLock.withLock { cache in
            for formatter in cache.formatters {
                if let d = formatter.date(from: trimmed) {
                    return d
                }
            }
            if let d = cache.isoFractional.date(from: trimmed) {
                return d
            }
            return cache.isoStandard.date(from: trimmed)
        }
    }
}
private extension String {
    nonisolated var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

