import CoreLocation
import Foundation
import Observation

/// Compact UserDefaults-backed store for Apple TV observing sites and display preferences.
/// Starts with zero hardcoded presets — users search and save their own observing sites.
@Observable
final class TVLocationStore {
    private enum Keys {
        static let legacySavedLocationsV1 = "AstroPlannerTV.savedLocations.v1"
        static let legacySelectedLocationIDV1 = "AstroPlannerTV.selectedLocationID.v1"
        static let savedLocations = "AstroPlannerTV.savedLocations.v2"
        static let selectedLocationID = "AstroPlannerTV.selectedLocationID.v2"
        static let nightVisionEnabled = "AstroPlannerTV.nightVisionEnabled.v1"
        static let unitSystemRawValue = "AstroPlannerTV.unitSystem.v1"
    }

    private let defaults: UserDefaults

    private(set) var savedLocations: [ObservingLocation]
    private(set) var selectedLocationID: String?
    private(set) var nightVisionEnabled: Bool
    private(set) var unitSystem: UnitSystem

    init(userDefaults: UserDefaults = .standard) {
        self.defaults = userDefaults

        let loadedLocations: [ObservingLocation]
        if let data = userDefaults.data(forKey: Keys.savedLocations),
           let decoded = try? JSONDecoder().decode([ObservingLocation].self, from: data) {
            loadedLocations = Self.deduplicatedSanitized(decoded)
        } else if let legacyData = userDefaults.data(forKey: Keys.legacySavedLocationsV1),
                  let legacyDecoded = try? JSONDecoder().decode([ObservingLocation].self, from: legacyData) {
            // One-time migration: preserve custom user-searched sites while dropping old hardcoded presets.
            let customOnly = legacyDecoded.filter { !$0.id.hasPrefix("preset-") }
            loadedLocations = Self.deduplicatedSanitized(customOnly)
            if let encoded = try? JSONEncoder().encode(loadedLocations) {
                userDefaults.set(encoded, forKey: Keys.savedLocations)
            }
        } else {
            loadedLocations = []
        }
        self.savedLocations = loadedLocations

        let savedID = userDefaults.string(forKey: Keys.selectedLocationID)
            ?? userDefaults.string(forKey: Keys.legacySelectedLocationIDV1)
        if let savedID, loadedLocations.contains(where: { $0.id == savedID }) {
            self.selectedLocationID = savedID
        } else {
            self.selectedLocationID = loadedLocations.first?.id
        }

        self.nightVisionEnabled = userDefaults.bool(forKey: Keys.nightVisionEnabled)

        if let rawUnit = userDefaults.string(forKey: Keys.unitSystemRawValue),
           let unit = UnitSystem(rawValue: rawUnit) {
            self.unitSystem = unit
        } else {
            self.unitSystem = .metric
        }
    }

    var selectedLocation: ObservingLocation? {
        guard let selectedLocationID else { return savedLocations.first }
        return savedLocations.first(where: { $0.id == selectedLocationID }) ?? savedLocations.first
    }

    var hasSavedSites: Bool {
        !savedLocations.isEmpty
    }

    func selectLocation(_ location: ObservingLocation) {
        guard let clean = location.sanitized() else { return }
        if let existingIndex = savedLocations.firstIndex(where: { $0.id == clean.id || $0.representsSameSite(as: clean) }) {
            let existingID = savedLocations[existingIndex].id
            let merged = ObservingLocation(
                id: existingID,
                name: clean.name,
                latitude: clean.latitude,
                longitude: clean.longitude,
                elevationMeters: clean.elevationMeters ?? savedLocations[existingIndex].elevationMeters,
                bortleClass: savedLocations[existingIndex].isBortleManualOverride
                    ? savedLocations[existingIndex].bortleClass
                    : clean.bortleClass,
                isCurrentLocation: false,
                isBortleManualOverride: savedLocations[existingIndex].isBortleManualOverride,
                timeZoneIdentifier: clean.timeZoneIdentifier ?? savedLocations[existingIndex].timeZoneIdentifier,
                isBroadRegion: clean.isBroadRegion
            )
            savedLocations[existingIndex] = merged
            selectedLocationID = existingID
        } else {
            savedLocations.append(clean)
            selectedLocationID = clean.id
        }
        persistLocations()
        persistSelectedID()
    }

    func addOrUpdateLocation(_ location: ObservingLocation) {
        guard let clean = location.sanitized() else { return }
        if let idx = savedLocations.firstIndex(where: { $0.id == clean.id }) {
            savedLocations[idx] = clean
        } else {
            savedLocations.append(clean)
        }
        if selectedLocationID == nil {
            selectedLocationID = clean.id
            persistSelectedID()
        }
        persistLocations()
    }

    func removeLocation(_ location: ObservingLocation) {
        savedLocations.removeAll { $0.id == location.id }
        if selectedLocationID == location.id {
            selectedLocationID = savedLocations.first?.id
            persistSelectedID()
        }
        persistLocations()
    }

    func updateBortleClass(_ bortleClass: Int, for locationID: String) {
        guard let idx = savedLocations.firstIndex(where: { $0.id == locationID }) else { return }
        var updated = savedLocations[idx]
        updated.bortleClass = max(1, min(9, bortleClass))
        updated.isBortleManualOverride = true
        savedLocations[idx] = updated
        persistLocations()
    }

    func resetBortleToEstimate(for locationID: String) {
        guard let idx = savedLocations.firstIndex(where: { $0.id == locationID }) else { return }
        var updated = savedLocations[idx]
        let estimate = BortleEstimator.estimate(for: updated.coordinate)
        updated.bortleClass = estimate.bortleClass
        updated.isBortleManualOverride = false
        savedLocations[idx] = updated
        persistLocations()
    }

    func setNightVision(_ enabled: Bool) {
        nightVisionEnabled = enabled
        defaults.set(enabled, forKey: Keys.nightVisionEnabled)
    }

    func toggleNightVision() {
        setNightVision(!nightVisionEnabled)
    }

    func setUnitSystem(_ unit: UnitSystem) {
        unitSystem = unit
        defaults.set(unit.rawValue, forKey: Keys.unitSystemRawValue)
    }

    func clearAllLocations() {
        savedLocations = []
        selectedLocationID = nil
        persistLocations()
        persistSelectedID()
    }

    /// Serialized payload size in bytes for diagnostics and UserDefaults safety checks.
    var serializedLocationsByteCount: Int {
        (try? JSONEncoder().encode(savedLocations).count) ?? 0
    }

    private func persistLocations() {
        if let encoded = try? JSONEncoder().encode(savedLocations) {
            defaults.set(encoded, forKey: Keys.savedLocations)
        }
    }

    private func persistSelectedID() {
        if let selectedLocationID {
            defaults.set(selectedLocationID, forKey: Keys.selectedLocationID)
        } else {
            defaults.removeObject(forKey: Keys.selectedLocationID)
        }
    }

    private static func deduplicatedSanitized(_ locations: [ObservingLocation]) -> [ObservingLocation] {
        var seen = Set<String>()
        var result: [ObservingLocation] = []
        result.reserveCapacity(locations.count)
        for location in locations {
            guard let clean = location.sanitized(), seen.insert(clean.id).inserted else {
                continue
            }
            result.append(clean)
        }
        return result
    }
}
