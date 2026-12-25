import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Compact, Codable snapshot shared between the AstroPlanner app and AstroPlannerWidget extension
/// via App Group `group.anmol.AstroPlanner` (with standard UserDefaults fallback).
nonisolated struct AstroWidgetSnapshot: Codable, Equatable, Sendable {
    let generatedAt: Date
    let locationName: String
    let score: Int
    let tierRaw: String
    let moonPhaseName: String
    let moonIlluminationPercent: Int
    let darknessWindowLabel: String
    let bestWindowLabel: String?
    let usesNauticalFallback: Bool
    let kpIndex: Double?
    let cloudCoverPercent: Int?
    let astroNightEndUTC: Date?
    let nightLabel: String?

    init(
        generatedAt: Date,
        locationName: String,
        score: Int,
        tierRaw: String,
        moonPhaseName: String,
        moonIlluminationPercent: Int,
        darknessWindowLabel: String,
        bestWindowLabel: String?,
        usesNauticalFallback: Bool,
        kpIndex: Double?,
        cloudCoverPercent: Int?,
        astroNightEndUTC: Date? = nil,
        nightLabel: String? = nil
    ) {
        self.generatedAt = generatedAt
        self.locationName = locationName
        self.score = score
        self.tierRaw = tierRaw
        self.moonPhaseName = moonPhaseName
        self.moonIlluminationPercent = moonIlluminationPercent
        self.darknessWindowLabel = darknessWindowLabel
        self.bestWindowLabel = bestWindowLabel
        self.usesNauticalFallback = usesNauticalFallback
        self.kpIndex = kpIndex
        self.cloudCoverPercent = cloudCoverPercent
        self.astroNightEndUTC = astroNightEndUTC
        self.nightLabel = nightLabel
    }

    enum CodingKeys: String, CodingKey {
        case generatedAt, locationName, score, tierRaw, moonPhaseName,
             moonIlluminationPercent, darknessWindowLabel, bestWindowLabel,
             usesNauticalFallback, kpIndex, cloudCoverPercent,
             astroNightEndUTC, nightLabel
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.generatedAt = try c.decode(Date.self, forKey: .generatedAt)
        self.locationName = try c.decode(String.self, forKey: .locationName)
        self.score = try c.decode(Int.self, forKey: .score)
        self.tierRaw = try c.decode(String.self, forKey: .tierRaw)
        self.moonPhaseName = try c.decode(String.self, forKey: .moonPhaseName)
        self.moonIlluminationPercent = try c.decode(Int.self, forKey: .moonIlluminationPercent)
        self.darknessWindowLabel = try c.decode(String.self, forKey: .darknessWindowLabel)
        self.bestWindowLabel = try c.decodeIfPresent(String.self, forKey: .bestWindowLabel)
        self.usesNauticalFallback = try c.decode(Bool.self, forKey: .usesNauticalFallback)
        self.kpIndex = try c.decodeIfPresent(Double.self, forKey: .kpIndex)
        self.cloudCoverPercent = try c.decodeIfPresent(Int.self, forKey: .cloudCoverPercent)
        self.astroNightEndUTC = try c.decodeIfPresent(Date.self, forKey: .astroNightEndUTC)
        self.nightLabel = try c.decodeIfPresent(String.self, forKey: .nightLabel)
    }
}

/// Bridges tonight's astrophotography telemetry to iOS Home Screen & Lock Screen widgets.
nonisolated enum WidgetDataBridge {
    static let appGroupID = "group.anmol.AstroPlanner"
    static let snapshotKey = "AstroPlanner.widgetSnapshot.v1"

    static func save(_ snapshot: AstroWidgetSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        if let sharedDefaults = UserDefaults(suiteName: appGroupID) {
            sharedDefaults.set(data, forKey: snapshotKey)
        }
        UserDefaults.standard.set(data, forKey: snapshotKey)

        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}
