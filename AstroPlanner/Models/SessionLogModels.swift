import Foundation

/// A single offline astrophotography imaging session recorded in the user's Session Log.
nonisolated struct ImagingSession: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var targetName: String
    var targetCatalogID: String?
    /// Normalized canonical target identifier linking sessions to OpenNGC targets and custom goals
    /// (e.g., `"M42"`, `"NGC 7000"`, `"IC 1805"`, or lowercase slug for custom free-text targets).
    var canonicalTargetID: String
    var date: Date
    var startTime: Date
    var endTime: Date
    var totalIntegrationMinutes: Double
    var frameCount: Int?
    var exposureSeconds: Double?
    var filterUsed: String
    var rigName: String
    var mountMode: String
    var bortleClass: Int
    var seeingIndex: Int?
    var notes: String
    var photoFilename: String?
    let createdAt: Date

    init(
        id: UUID = UUID(),
        targetName: String,
        targetCatalogID: String? = nil,
        canonicalTargetID: String? = nil,
        date: Date = Date(),
        startTime: Date = Date(),
        endTime: Date = Date().addingTimeInterval(2 * 3600),
        totalIntegrationMinutes: Double = 60,
        frameCount: Int? = nil,
        exposureSeconds: Double? = nil,
        filterUsed: String = "UV/IR-Cut",
        rigName: String = RigProfile.seestarS50Pro.name,
        mountMode: String = MountMode.altAz.rawValue,
        bortleClass: Int = 4,
        seeingIndex: Int? = nil,
        notes: String = "",
        photoFilename: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.targetName = targetName
        self.targetCatalogID = targetCatalogID
        let explicitCanonical = canonicalTargetID?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let explicitCanonical, !explicitCanonical.isEmpty {
            self.canonicalTargetID = explicitCanonical
        } else {
            self.canonicalTargetID = TargetCanonicalizer.canonicalID(
                catalogID: targetCatalogID,
                name: targetName
            )
        }
        self.date = date
        self.startTime = startTime
        self.endTime = endTime
        self.totalIntegrationMinutes = max(0, totalIntegrationMinutes)
        self.frameCount = frameCount
        self.exposureSeconds = exposureSeconds
        self.filterUsed = filterUsed
        self.rigName = rigName
        self.mountMode = mountMode
        self.bortleClass = max(1, min(9, bortleClass))
        self.seeingIndex = seeingIndex
        self.notes = notes
        self.photoFilename = photoFilename
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, targetName, targetCatalogID, canonicalTargetID, date, startTime, endTime,
             totalIntegrationMinutes, frameCount, exposureSeconds, filterUsed, rigName,
             mountMode, bortleClass, seeingIndex, notes, photoFilename, createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(UUID.self, forKey: .id)
        let targetName = try c.decode(String.self, forKey: .targetName)
        let targetCatalogID = try c.decodeIfPresent(String.self, forKey: .targetCatalogID)
        let decodedCanonical = try c.decodeIfPresent(String.self, forKey: .canonicalTargetID)
        let date = try c.decode(Date.self, forKey: .date)
        let startTime = try c.decode(Date.self, forKey: .startTime)
        let endTime = try c.decode(Date.self, forKey: .endTime)
        let totalIntegrationMinutes = try c.decode(Double.self, forKey: .totalIntegrationMinutes)
        let frameCount = try c.decodeIfPresent(Int.self, forKey: .frameCount)
        let exposureSeconds = try c.decodeIfPresent(Double.self, forKey: .exposureSeconds)
        let filterUsed = try c.decode(String.self, forKey: .filterUsed)
        let rigName = try c.decode(String.self, forKey: .rigName)
        let mountMode = try c.decode(String.self, forKey: .mountMode)
        let bortleClass = try c.decode(Int.self, forKey: .bortleClass)
        let seeingIndex = try c.decodeIfPresent(Int.self, forKey: .seeingIndex)
        let notes = try c.decode(String.self, forKey: .notes)
        let photoFilename = try c.decodeIfPresent(String.self, forKey: .photoFilename)
        let createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? date

        self.init(
            id: id,
            targetName: targetName,
            targetCatalogID: targetCatalogID,
            canonicalTargetID: decodedCanonical,
            date: date,
            startTime: startTime,
            endTime: endTime,
            totalIntegrationMinutes: totalIntegrationMinutes,
            frameCount: frameCount,
            exposureSeconds: exposureSeconds,
            filterUsed: filterUsed,
            rigName: rigName,
            mountMode: mountMode,
            bortleClass: bortleClass,
            seeingIndex: seeingIndex,
            notes: notes,
            photoFilename: photoFilename,
            createdAt: createdAt
        )
    }

    /// Computes total integration time in minutes from sub-exposure frame count and duration (seconds).
    static func computeIntegrationMinutes(frameCount: Int, exposureSeconds: Double) -> Double {
        guard frameCount > 0, exposureSeconds > 0 else { return 0 }
        return (Double(frameCount) * exposureSeconds) / 60.0
    }

    /// Compact formatted integration string (e.g., "2h 15m" or "45m").
    var formattedIntegration: String {
        let totalMins = totalIntegrationMinutes.safeRoundedInt()
        let hours = totalMins / 60
        let mins = totalMins % 60
        if hours > 0 && mins > 0 {
            return "\(hours)h \(mins)m"
        } else if hours > 0 {
            return "\(hours)h"
        } else {
            return "\(max(1, mins))m"
        }
    }

    /// Sub-exposure breakdown when frame count & exposure length were recorded (e.g., "120 × 30s").
    var subExposureSummary: String? {
        guard let count = frameCount, count > 0,
              let exp = exposureSeconds, exp > 0 else {
            return nil
        }
        if abs(exp.rounded() - exp) < 0.05 {
            return "\(count) × \(exp.safeRoundedInt())s"
        }
        return String(format: "%d × %.1fs", count, exp)
    }

    /// Strict 12-hour AM/PM session window string.
    var timeWindowFormatted: String {
        "\(AstroTimeFormat.time(startTime)) – \(AstroTimeFormat.time(endTime))"
    }
}

/// User-customized integration goal for a specific canonical target, stored locally in `target_goals.json`.
nonisolated struct TargetGoal: Identifiable, Codable, Equatable, Sendable {
    var id: String { canonicalTargetID }
    let canonicalTargetID: String
    var goalMinutes: Int
    var updatedAt: Date

    init(canonicalTargetID: String, goalMinutes: Int, updatedAt: Date = Date()) {
        self.canonicalTargetID = canonicalTargetID
        self.goalMinutes = max(15, goalMinutes)
        self.updatedAt = updatedAt
    }
}

/// Integration breakdown for a single filter on a target (e.g. `Dual-Band Ha/OIII: 1h 30m`).
nonisolated struct TargetFilterBreakdown: Identifiable, Equatable, Sendable {
    var id: String { filterName }
    let filterName: String
    let minutes: Double

    var formattedDuration: String {
        IntegrationRecommender.formatDuration(minutes: minutes)
    }
}

/// Cached, off-main-aggregated integration progress summary for a single canonical target.
/// Designed for O(1) lookup inside SwiftUI row bodies with zero per-row session iteration.
nonisolated struct TargetProgressSummary: Identifiable, Equatable, Sendable {
    var id: String { canonicalTargetID }
    let canonicalTargetID: String
    let totalLoggedMinutes: Double
    let sessionCount: Int
    let filterBreakdown: [TargetFilterBreakdown]
    let lastShotDate: Date?
    let sessionIDs: [UUID]
}

