import Foundation
import ImageIO
import Observation
import os
import UIKit

/// Serialized background disk writer so rapid session edits and photo writes never race or block the main thread.
private actor SessionDiskWriter {
    func ensureDirectory(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func loadSessions(from url: URL) -> [ImagingSession] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([ImagingSession].self, from: data)) ?? []
    }

    func saveSessions(_ sessions: [ImagingSession], to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(sessions) {
            try? data.write(to: url, options: .atomic)
        }
    }

    func loadGoals(from url: URL) -> [String: TargetGoal] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let dict = try? decoder.decode([String: TargetGoal].self, from: data) {
            return dict
        }
        if let list = try? decoder.decode([TargetGoal].self, from: data) {
            return Dictionary(
                list.map { ($0.canonicalTargetID, $0) },
                uniquingKeysWith: { first, _ in first }
            )
        }
        return [:]
    }

    func saveGoals(_ goals: [String: TargetGoal], to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(goals) {
            try? data.write(to: url, options: .atomic)
        }
    }

    func writeData(_ data: Data, to url: URL, directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    func removeFiles(_ urls: [URL]) {
        for url in urls {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func writeCSV(_ csv: String, to url: URL) -> URL? {
        do {
            try csv.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}

/// Offline JSON + JPEG persistence store for Astrophotography Imaging Sessions and CSV Export.
/// All file I/O, JPEG encoding/decoding, thumbnail downsampling, and CSV generation run off `@MainActor`.
@MainActor
@Observable
final class SessionLogStore {
    static let shared = SessionLogStore()

    nonisolated static let thumbnailMaxPixelSize: CGFloat = 240

    private(set) var sessions: [ImagingSession] = []
    private(set) var targetGoals: [String: TargetGoal] = [:]
    /// Cached per-target integration progress summaries recomputed off `@MainActor` whenever sessions or goals change.
    /// Provides O(1) lookup inside SwiftUI row bodies without looping over all sessions.
    private(set) var progressByTargetID: [String: TargetProgressSummary] = [:]
    /// Union of canonical target IDs that have `totalLoggedMinutes > 0` OR a saved custom goal.
    private(set) var trackedTargetIDs: Set<String> = []
    /// Incremented whenever aggregated target progress or custom goals change.
    private(set) var progressRevision: Int = 0
    private(set) var isLoaded = false
    /// Cached URL to `AstroPlanner_Sessions.csv`, updated off-main whenever `sessions` changes.
    private(set) var csvExportURL: URL?
    /// Incremented whenever a session's attached photo or thumbnail changes on disk so views refresh cleanly.
    private(set) var photoRevision: Int = 0

    private let baseDirectory: URL
    private let sessionsFileURL: URL
    private let goalsFileURL: URL
    private let photosDirectoryURL: URL
    private let diskWriter = SessionDiskWriter()
    private let thumbnailCache: NSCache<NSString, UIImage>
    private var loadTask: Task<Void, Never>?
    private var progressTask: Task<Void, Never>?
    private var pendingDiskWriteTask: Task<Void, Never>?
    private var progressGeneration: UInt64 = 0
    private var csvGeneration: UInt64 = 0

    private nonisolated static let csvDateFormatterLock = OSAllocatedUnfairLock(initialState: makeCSVDateFormatter())

    private nonisolated static func makeCSVDateFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    init(baseDirectory: URL? = nil) {
        let root = baseDirectory
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.baseDirectory = root
        self.sessionsFileURL = root.appendingPathComponent("imaging_sessions.json")
        self.goalsFileURL = root.appendingPathComponent("target_goals.json")
        self.photosDirectoryURL = root.appendingPathComponent("SessionPhotos", isDirectory: true)

        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 80
        cache.totalCostLimit = 12 * 1024 * 1024 // 12 MB cap for pre-downsampled thumbnails
        self.thumbnailCache = cache
    }

    /// Lazily loads saved sessions and custom target goals from disk off `@MainActor`,
    /// automatically migrating legacy sessions to primary OpenNGC canonical IDs. Safe to call repeatedly.
    func ensureLoaded() {
        guard !isLoaded, loadTask == nil else { return }
        let fileURL = sessionsFileURL
        let goalsURL = goalsFileURL
        let photosDir = photosDirectoryURL
        let writer = diskWriter

        loadTask = Task.detached(priority: .userInitiated) {
            await writer.ensureDirectory(photosDir)
            var loadedSessions = await writer.loadSessions(from: fileURL)
            var loadedGoals = await writer.loadGoals(from: goalsURL)

            // Resolve legacy sessions & goals against OpenNGC canonical alias table off @MainActor
            let payload = await TargetCatalogLoader.shared.loadPayload()
            let aliasMap = payload.canonicalAliasMap

            var sessionsMigrated = false
            for idx in loadedSessions.indices {
                let resolved = TargetCanonicalizer.canonicalID(
                    catalogID: loadedSessions[idx].targetCatalogID ?? loadedSessions[idx].canonicalTargetID,
                    name: loadedSessions[idx].targetName,
                    aliasLookup: aliasMap
                )
                if loadedSessions[idx].canonicalTargetID != resolved {
                    loadedSessions[idx].canonicalTargetID = resolved
                    sessionsMigrated = true
                }
            }
            if sessionsMigrated {
                await writer.saveSessions(loadedSessions, to: fileURL)
            }

            var goalsMigrated = false
            var normalizedGoals: [String: TargetGoal] = [:]
            for (_, goal) in loadedGoals {
                let resolvedID = TargetCanonicalizer.canonicalID(
                    catalogID: goal.canonicalTargetID,
                    name: goal.canonicalTargetID,
                    aliasLookup: aliasMap
                )
                if resolvedID != goal.canonicalTargetID {
                    goalsMigrated = true
                }
                let updatedGoal = TargetGoal(
                    canonicalTargetID: resolvedID,
                    goalMinutes: goal.goalMinutes,
                    updatedAt: goal.updatedAt
                )
                if let existing = normalizedGoals[resolvedID] {
                    if updatedGoal.updatedAt >= existing.updatedAt {
                        normalizedGoals[resolvedID] = updatedGoal
                    }
                } else {
                    normalizedGoals[resolvedID] = updatedGoal
                }
            }
            if goalsMigrated {
                await writer.saveGoals(normalizedGoals, to: goalsURL)
            }
            loadedGoals = normalizedGoals

            let aggregated = Self.aggregateProgress(sessions: loadedSessions, goals: loadedGoals)

            await MainActor.run { [weak self, loadedSessions, loadedGoals] in
                guard let self else { return }
                let hadPendingEdits = !self.sessions.isEmpty || !self.targetGoals.isEmpty
                // Merge carefully in case the user created a session or goal before disk load finished
                if self.sessions.isEmpty {
                    self.sessions = loadedSessions.sorted { $0.date > $1.date }
                } else {
                    let existingIDs = Set(self.sessions.map { $0.id })
                    let merged = self.sessions + loadedSessions.filter { !existingIDs.contains($0.id) }
                    self.sessions = merged.sorted { $0.date > $1.date }
                }

                if self.targetGoals.isEmpty {
                    self.targetGoals = loadedGoals
                } else {
                    for (key, goal) in loadedGoals where self.targetGoals[key] == nil {
                        self.targetGoals[key] = goal
                    }
                }

                self.isLoaded = true
                self.loadTask = nil

                if hadPendingEdits {
                    self.scheduleProgressRecompute()
                } else {
                    self.progressByTargetID = aggregated.summaries
                    self.trackedTargetIDs = aggregated.trackedIDs
                    self.progressRevision &+= 1
                }
                self.scheduleCSVRefresh()
            }
        }
    }

    /// Awaits any in-flight load, serialized disk writes, or off-main progress aggregation (useful for deterministic unit tests).
    func waitUntilSynced() async {
        if let loadTask {
            await loadTask.value
        }
        if let pendingDiskWriteTask {
            await pendingDiskWriteTask.value
        }
        if let progressTask {
            await progressTask.value
        }
    }

    /// Enqueues a disk mutation strictly in `@MainActor` call order before entering `SessionDiskWriter`,
    /// preventing rapid edits/deletes from racing out of order across detached tasks.
    private func enqueueDiskWrite(
        priority: TaskPriority = .utility,
        operation: @escaping @Sendable () async -> Void
    ) {
        let previous = pendingDiskWriteTask
        pendingDiskWriteTask = Task.detached(priority: priority) {
            await previous?.value
            await operation()
        }
    }

    // MARK: - Canonical Target Linking & Progress Queries (O(1) on @MainActor)

    func resolveCanonicalID(catalogID: String?, name: String) -> String {
        TargetCatalogStore.shared.canonicalID(forCatalogID: catalogID, name: name)
    }

    func progressSummary(forCanonicalID canonicalID: String) -> TargetProgressSummary? {
        progressByTargetID[canonicalID]
    }

    func customGoalMinutes(forCanonicalID canonicalID: String) -> Int? {
        targetGoals[canonicalID]?.goalMinutes
    }

    func effectiveGoalMinutes(forCanonicalID canonicalID: String, recommendedMinutes: Int) -> Int {
        targetGoals[canonicalID]?.goalMinutes ?? max(15, recommendedMinutes)
    }

    func sessions(forCanonicalID canonicalID: String) -> [ImagingSession] {
        guard let summary = progressByTargetID[canonicalID], !summary.sessionIDs.isEmpty else {
            return []
        }
        let idSet = Set(summary.sessionIDs)
        return sessions.filter { idSet.contains($0.id) }
    }

    // MARK: - Custom Goal CRUD

    func setGoal(minutes: Int, forCanonicalID canonicalID: String) {
        let normalizedID = resolveCanonicalID(catalogID: canonicalID, name: canonicalID)
        let clamped = max(15, min(60 * 200, minutes))
        targetGoals[normalizedID] = TargetGoal(
            canonicalTargetID: normalizedID,
            goalMinutes: clamped,
            updatedAt: Date()
        )
        let goalsSnapshot = targetGoals
        let goalsURL = goalsFileURL
        let writer = diskWriter
        scheduleProgressRecompute()

        enqueueDiskWrite(priority: .utility) {
            await writer.saveGoals(goalsSnapshot, to: goalsURL)
        }
    }

    func clearGoal(forCanonicalID canonicalID: String) {
        let normalizedID = resolveCanonicalID(catalogID: canonicalID, name: canonicalID)
        targetGoals.removeValue(forKey: normalizedID)
        targetGoals.removeValue(forKey: canonicalID)
        let goalsSnapshot = targetGoals
        let goalsURL = goalsFileURL
        let writer = diskWriter
        scheduleProgressRecompute()

        enqueueDiskWrite(priority: .utility) {
            await writer.saveGoals(goalsSnapshot, to: goalsURL)
        }
    }

    /// Creates and persists a real `ImagingSession` via the fast Quick Add flow in `TargetDetailView`,
    /// keeping the Session Log and Target Progress bars strictly in sync.
    @discardableResult
    func quickAddIntegration(
        for target: CelestialTarget,
        minutes: Double,
        frameCount: Int? = nil,
        exposureSeconds: Double? = nil,
        filterUsed: String,
        rig: RigProfile,
        bortleClass: Int,
        notes: String = ""
    ) -> ImagingSession {
        let end = Date()
        let start = end.addingTimeInterval(-max(1, minutes) * 60.0)
        let canonical = resolveCanonicalID(catalogID: target.catalogID, name: target.name)
        let session = ImagingSession(
            targetName: target.name,
            targetCatalogID: target.catalogID,
            canonicalTargetID: canonical,
            date: end,
            startTime: start,
            endTime: end,
            totalIntegrationMinutes: max(1, minutes),
            frameCount: frameCount,
            exposureSeconds: exposureSeconds,
            filterUsed: filterUsed,
            rigName: rig.name,
            mountMode: rig.mountMode.rawValue,
            bortleClass: bortleClass,
            seeingIndex: nil,
            notes: notes
        )
        upsert(session)
        return session
    }

    // MARK: - Session CRUD

    func upsert(_ session: ImagingSession, photoImage: UIImage? = nil, removePhoto: Bool = false) {
        var mutable = session
        mutable.canonicalTargetID = resolveCanonicalID(
            catalogID: mutable.targetCatalogID ?? mutable.canonicalTargetID,
            name: mutable.targetName
        )
        let photosDir = photosDirectoryURL
        let writer = diskWriter
        var urlsToRemove: [URL] = []

        if removePhoto, let oldFile = mutable.photoFilename {
            urlsToRemove.append(photosDir.appendingPathComponent(oldFile))
            urlsToRemove.append(Self.thumbnailURL(for: oldFile, in: photosDir))
            thumbnailCache.removeObject(forKey: oldFile as NSString)
            mutable.photoFilename = nil
        }

        var photoWritePayload: (image: UIImage, filename: String)?
        if let photoImage {
            let filename = "\(mutable.id.uuidString).jpg"
            mutable.photoFilename = filename
            thumbnailCache.removeObject(forKey: filename as NSString)
            photoWritePayload = (photoImage, filename)
        }

        if let idx = sessions.firstIndex(where: { $0.id == mutable.id }) {
            sessions[idx] = mutable
        } else {
            sessions.insert(mutable, at: 0)
        }
        sessions.sort { $0.date > $1.date }

        let snapshot = sessions
        let fileURL = sessionsFileURL
        let urlsToRemoveCopy = urlsToRemove
        let photoPayloadCopy = photoWritePayload
        scheduleProgressRecompute()
        scheduleCSVRefresh()

        enqueueDiskWrite(priority: .userInitiated) { [weak self] in
            if !urlsToRemoveCopy.isEmpty {
                await writer.removeFiles(urlsToRemoveCopy)
            }

            if let payload = photoPayloadCopy {
                let fullURL = photosDir.appendingPathComponent(payload.filename)
                let thumbURL = Self.thumbnailURL(for: payload.filename, in: photosDir)
                let thumbnail = Self.downsampleThumbnail(from: payload.image)

                if let fullJPEG = payload.image.jpegData(compressionQuality: 0.85) {
                    await writer.writeData(fullJPEG, to: fullURL, directory: photosDir)
                }
                if let thumbJPEG = thumbnail.jpegData(compressionQuality: 0.78) {
                    await writer.writeData(thumbJPEG, to: thumbURL, directory: photosDir)
                }

                let cacheKey = payload.filename
                let cacheCost = Self.estimatedImageMemoryCost(thumbnail)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.thumbnailCache.setObject(thumbnail, forKey: cacheKey as NSString, cost: cacheCost)
                    self.photoRevision &+= 1
                }
            }

            await writer.saveSessions(snapshot, to: fileURL)
        }
    }

    func delete(_ session: ImagingSession) {
        let photosDir = photosDirectoryURL
        let writer = diskWriter
        var urlsToRemove: [URL] = []

        if let filename = session.photoFilename {
            urlsToRemove.append(photosDir.appendingPathComponent(filename))
            urlsToRemove.append(Self.thumbnailURL(for: filename, in: photosDir))
            thumbnailCache.removeObject(forKey: filename as NSString)
        }
        sessions.removeAll { $0.id == session.id }

        let snapshot = sessions
        let fileURL = sessionsFileURL
        let urlsToRemoveCopy = urlsToRemove
        scheduleProgressRecompute()
        scheduleCSVRefresh()

        enqueueDiskWrite(priority: .utility) {
            if !urlsToRemoveCopy.isEmpty {
                await writer.removeFiles(urlsToRemoveCopy)
            }
            await writer.saveSessions(snapshot, to: fileURL)
        }
    }

    // MARK: - Off-Main Target Progress Aggregation

    private func scheduleProgressRecompute() {
        progressGeneration &+= 1
        let generation = progressGeneration
        let sessionsSnapshot = sessions
        let goalsSnapshot = targetGoals

        progressTask?.cancel()
        progressTask = Task.detached(priority: .userInitiated) {
            let aggregated = Self.aggregateProgress(sessions: sessionsSnapshot, goals: goalsSnapshot)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.progressGeneration == generation else { return }
                self.progressByTargetID = aggregated.summaries
                self.trackedTargetIDs = aggregated.trackedIDs
                self.progressRevision &+= 1
            }
        }
    }

    /// Pure off-main aggregation of all logged sessions & saved goals into per-target progress summaries.
    nonisolated static func aggregateProgress(
        sessions: [ImagingSession],
        goals: [String: TargetGoal]
    ) -> (summaries: [String: TargetProgressSummary], trackedIDs: Set<String>) {
        struct Accumulator {
            var totalMinutes: Double = 0
            var sessionCount: Int = 0
            var byFilter: [String: Double] = [:]
            var lastShotDate: Date?
            var sessionIDs: [UUID] = []
        }

        var buckets: [String: Accumulator] = [:]
        buckets.reserveCapacity(max(8, sessions.count / 2))

        for session in sessions {
            let key = session.canonicalTargetID
            guard !key.isEmpty else { continue }
            var acc = buckets[key] ?? Accumulator()
            acc.totalMinutes += max(0, session.totalIntegrationMinutes)
            acc.sessionCount += 1
            let filterKey = session.filterUsed.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedFilter = filterKey.isEmpty ? "Unfiltered" : filterKey
            acc.byFilter[resolvedFilter, default: 0] += max(0, session.totalIntegrationMinutes)
            if let existingLast = acc.lastShotDate {
                if session.date > existingLast {
                    acc.lastShotDate = session.date
                }
            } else {
                acc.lastShotDate = session.date
            }
            acc.sessionIDs.append(session.id)
            buckets[key] = acc
        }

        var summaries: [String: TargetProgressSummary] = [:]
        summaries.reserveCapacity(buckets.count)
        var trackedIDs: Set<String> = Set(goals.keys)

        for (canonicalID, acc) in buckets {
            let breakdown = acc.byFilter
                .map { TargetFilterBreakdown(filterName: $0.key, minutes: $0.value) }
                .sorted { lhs, rhs in
                    if abs(lhs.minutes - rhs.minutes) > 0.01 {
                        return lhs.minutes > rhs.minutes
                    }
                    return lhs.filterName < rhs.filterName
                }
            summaries[canonicalID] = TargetProgressSummary(
                canonicalTargetID: canonicalID,
                totalLoggedMinutes: acc.totalMinutes,
                sessionCount: acc.sessionCount,
                filterBreakdown: breakdown,
                lastShotDate: acc.lastShotDate,
                sessionIDs: acc.sessionIDs
            )
            if acc.totalMinutes > 0 {
                trackedIDs.insert(canonicalID)
            }
        }

        return (summaries, trackedIDs)
    }

    // MARK: - Async Photo & Pre-Downsampled Thumbnail Loading

    /// Fast O(1) memory-cache lookup for an already-decoded session thumbnail.
    func cachedThumbnail(for session: ImagingSession) -> UIImage? {
        guard let filename = session.photoFilename else { return nil }
        return thumbnailCache.object(forKey: filename as NSString)
    }

    /// Loads or lazily generates a pre-downsampled (~240 px) thumbnail off the main thread.
    func loadThumbnailAsync(for session: ImagingSession) async -> UIImage? {
        guard let filename = session.photoFilename else { return nil }
        if let cached = thumbnailCache.object(forKey: filename as NSString) {
            return cached
        }

        let photosDir = photosDirectoryURL
        let thumbURL = Self.thumbnailURL(for: filename, in: photosDir)
        let fullURL = photosDir.appendingPathComponent(filename)
        let writer = diskWriter

        let decoded: UIImage? = await Task.detached(priority: .userInitiated) {
            // 1. Prefer the pre-downsampled thumbnail JPEG on disk
            if let thumbData = try? Data(contentsOf: thumbURL),
               let thumbImage = UIImage(data: thumbData) {
                return thumbImage
            }

            // 2. Legacy migration: downsample directly from the full-res JPEG via ImageIO
            // without decoding the entire multi-megapixel bitmap into RAM.
            guard let fullData = try? Data(contentsOf: fullURL),
                  let downsampled = Self.downsampleThumbnail(from: fullData) else {
                return nil
            }
            if let thumbJPEG = downsampled.jpegData(compressionQuality: 0.78) {
                await writer.writeData(thumbJPEG, to: thumbURL, directory: photosDir)
            }
            return downsampled
        }.value

        if let decoded {
            let cost = Self.estimatedImageMemoryCost(decoded)
            thumbnailCache.setObject(decoded, forKey: filename as NSString, cost: cost)
        }
        return decoded
    }

    /// Decodes the full-resolution session photo off the main thread (for detail/editor/share sheets).
    func loadFullPhotoAsync(for session: ImagingSession) async -> UIImage? {
        guard let filename = session.photoFilename else { return nil }
        let fullURL = photosDirectoryURL.appendingPathComponent(filename)
        return await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: fullURL) else { return nil }
            return UIImage(data: data)
        }.value
    }

    /// Downsamples an in-memory `UIImage` so its longest pixel dimension is at most `maxPixelSize`.
    nonisolated static func downsampleThumbnail(
        from image: UIImage,
        maxPixelSize: CGFloat = thumbnailMaxPixelSize
    ) -> UIImage {
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        let longestEdge = max(pixelWidth, pixelHeight)
        guard longestEdge > maxPixelSize, longestEdge > 0 else {
            return image
        }

        let scaleRatio = maxPixelSize / longestEdge
        let targetSize = CGSize(
            width: max(1, (pixelWidth * scaleRatio).rounded()),
            height: max(1, (pixelHeight * scaleRatio).rounded())
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        return UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    /// Downsamples encoded image `Data` directly via ImageIO without decoding the full-size bitmap.
    nonisolated static func downsampleThumbnail(
        from data: Data,
        maxPixelSize: Int = Int(thumbnailMaxPixelSize)
    ) -> UIImage? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    private nonisolated static func thumbnailURL(for filename: String, in directory: URL) -> URL {
        directory.appendingPathComponent("thumb_\(filename)")
    }

    private nonisolated static func estimatedImageMemoryCost(_ image: UIImage) -> Int {
        if let cg = image.cgImage {
            return cg.bytesPerRow * cg.height
        }
        let w = Int(image.size.width * image.scale)
        let h = Int(image.size.height * image.scale)
        return max(1, w * h * 4)
    }

    /// Total accumulated integration hours across all logged sessions.
    var totalLoggedHours: Double {
        sessions.reduce(0.0) { $0 + $1.totalIntegrationMinutes } / 60.0
    }

    // MARK: - CSV Export

    /// Generates an RFC-4180 compliant CSV string for all logged sessions with 12-hour AM/PM timestamps.
    nonisolated static func csvContent(for sessions: [ImagingSession]) -> String {
        var lines: [String] = []
        lines.reserveCapacity(sessions.count + 1)

        lines.append(
            "Date,Target,Catalog ID,Start Time,End Time,Total Integration (min),Integration,Sub Frames,Sub Exposure (s),Filter,Rig,Mount Mode,Bortle,Seeing,Notes"
        )

        for s in sessions {
            let formattedDate = csvDateFormatterLock.withLock { formatter in
                formatter.string(from: s.date)
            }
            let fields: [String] = [
                formattedDate,
                s.targetName,
                s.targetCatalogID ?? "",
                AstroTimeFormat.time(s.startTime),
                AstroTimeFormat.time(s.endTime),
                String(format: "%.1f", s.totalIntegrationMinutes),
                s.formattedIntegration,
                s.frameCount.map(String.init) ?? "",
                s.exposureSeconds.map { String(format: "%.1f", $0) } ?? "",
                s.filterUsed,
                s.rigName,
                s.mountMode,
                String(s.bortleClass),
                s.seeingIndex.map(String.init) ?? "",
                s.notes
            ]
            lines.append(fields.map(escapeCSVField).joined(separator: ","))
        }

        return lines.joined(separator: "\n")
    }

    private func scheduleCSVRefresh() {
        csvGeneration &+= 1
        let generation = csvGeneration
        let snapshot = sessions

        if snapshot.isEmpty {
            csvExportURL = nil
            return
        }

        let writer = diskWriter
        let targetURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AstroPlanner_Sessions.csv")

        Task.detached(priority: .utility) {
            let csv = Self.csvContent(for: snapshot)
            let writtenURL = await writer.writeCSV(csv, to: targetURL)
            await MainActor.run { [weak self] in
                guard let self, self.csvGeneration == generation else { return }
                self.csvExportURL = writtenURL
            }
        }
    }

    private nonisolated static func escapeCSVField(_ raw: String) -> String {
        let needsQuoting = raw.contains(",") || raw.contains("\"") || raw.contains("\n") || raw.contains("\r")
        if !needsQuoting { return raw }
        let escaped = raw.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }
}
