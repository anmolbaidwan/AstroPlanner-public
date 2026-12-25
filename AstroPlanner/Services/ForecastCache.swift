import Foundation

/// Serialized background actor that persists fetched weather, seeing, and Kp forecasts to disk
/// so dark-sky sites with zero cell service still show the last cached forecast and its timestamp.
/// Decodes disk JSON at most once per launch and serves subsequent reads directly from memory,
/// performing all disk reads/writes off `@MainActor` with atomic writes.
actor ForecastCache {
    static let shared = ForecastCache()

    private let fileURL: URL
    private var entries: [String: CachedLocationForecast]?

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let folder = base.appendingPathComponent("AstroPlanner", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            self.fileURL = folder.appendingPathComponent("forecast_cache.json")
        }
    }

    func save(
        _ forecast: WeatherForecast,
        for locationId: String,
        astroNightEndUTC: Date? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil
    ) {
        guard !Task.isCancelled else { return }
        var all = loadEntriesIfNeeded()
        all[locationId] = CachedLocationForecast(
            locationId: locationId,
            cachedAt: forecast.fetchedAt,
            forecast: forecast,
            astroNightEndUTC: astroNightEndUTC,
            latitude: latitude,
            longitude: longitude
        )
        entries = all

        guard !Task.isCancelled else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(all) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func load(for locationId: String) -> CachedLocationForecast? {
        guard !Task.isCancelled else { return nil }
        return loadEntriesIfNeeded()[locationId]
    }

    func load(for location: ObservingLocation) -> CachedLocationForecast? {
        guard let cached = load(for: location.id) else { return nil }
        return cached.matches(location: location) ? cached : nil
    }

    func remove(for locationId: String) {
        var all = loadEntriesIfNeeded()
        guard all.removeValue(forKey: locationId) != nil else { return }
        entries = all
        persistEntries(all)
    }

    /// Evicts any persisted disk entries whose IDs are not in `allowedLocationIds`
    /// so unstarred ephemeral sites never accumulate on disk.
    func prune(keeping allowedLocationIds: Set<String>) {
        var all = loadEntriesIfNeeded()
        let beforeCount = all.count
        all = all.filter { allowedLocationIds.contains($0.key) }
        guard all.count != beforeCount else { return }
        entries = all
        persistEntries(all)
    }

    func clearAll() {
        entries = [:]
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func persistEntries(_ all: [String: CachedLocationForecast]) {
        if all.isEmpty {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(all) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    private func loadEntriesIfNeeded() -> [String: CachedLocationForecast] {
        if let entries {
            return entries
        }
        guard let data = try? Data(contentsOf: fileURL) else {
            entries = [:]
            return [:]
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = (try? decoder.decode([String: CachedLocationForecast].self, from: data)) ?? [:]
        entries = decoded
        return decoded
    }
}
