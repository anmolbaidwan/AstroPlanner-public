import CoreLocation
import Foundation

nonisolated struct ObservingLocation: Identifiable, Equatable, Codable, Sendable {
    let id: String
    var name: String
    var latitude: Double
    var longitude: Double
    var elevationMeters: Double?
    var bortleClass: Int
    var isCurrentLocation: Bool
    var isBortleManualOverride: Bool
    /// Optional IANA timezone identifier (e.g., "America/Phoenix") so astro-night rollovers
    /// and evening/morning anchors always evaluate strictly in the site's local timezone.
    var timeZoneIdentifier: String?
    /// True when the location represents a broad administrative area (state, province, territory, country)
    /// whose centroid spans wide latitudes or multiple timezones.
    var isBroadRegion: Bool

    init(
        id: String,
        name: String,
        latitude: Double,
        longitude: Double,
        elevationMeters: Double?,
        bortleClass: Int,
        isCurrentLocation: Bool,
        isBortleManualOverride: Bool = false,
        timeZoneIdentifier: String? = nil,
        isBroadRegion: Bool = false
    ) {
        self.id = id
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.elevationMeters = elevationMeters
        self.bortleClass = max(1, min(9, bortleClass))
        self.isCurrentLocation = isCurrentLocation
        self.isBortleManualOverride = isBortleManualOverride
        self.timeZoneIdentifier = timeZoneIdentifier
        self.isBroadRegion = isBroadRegion
    }

    enum CodingKeys: String, CodingKey {
        case id, name, latitude, longitude, elevationMeters, bortleClass, isCurrentLocation, isBortleManualOverride, timeZoneIdentifier, isBroadRegion
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.latitude = try c.decode(Double.self, forKey: .latitude)
        self.longitude = try c.decode(Double.self, forKey: .longitude)
        self.elevationMeters = try c.decodeIfPresent(Double.self, forKey: .elevationMeters)
        self.bortleClass = max(1, min(9, try c.decode(Int.self, forKey: .bortleClass)))
        self.isCurrentLocation = try c.decode(Bool.self, forKey: .isCurrentLocation)
        self.isBortleManualOverride = try c.decodeIfPresent(Bool.self, forKey: .isBortleManualOverride) ?? false
        self.timeZoneIdentifier = try c.decodeIfPresent(String.self, forKey: .timeZoneIdentifier)
        self.isBroadRegion = try c.decodeIfPresent(Bool.self, forKey: .isBroadRegion) ?? false
    }

    /// True if two locations represent the same observing site (exact ID match or near-identical coordinates).
    func representsSameSite(as other: ObservingLocation) -> Bool {
        if id == other.id { return true }
        if isCurrentLocation || other.isCurrentLocation { return false }
        let nearCoords = abs(latitude - other.latitude) < 0.015 && abs(longitude - other.longitude) < 0.015
        if !nearCoords { return false }
        let lhsShort = name.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() } ?? ""
        let rhsShort = other.name.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() } ?? ""
        return !lhsShort.isEmpty && lhsShort == rhsShort
    }

    /// Normalizes any longitude into `[-180, 180]`, returning `0` for non-finite values.
    static func normalizeLongitude(_ lon: Double) -> Double {
        guard lon.isFinite else { return 0.0 }
        var value = lon.truncatingRemainder(dividingBy: 360.0)
        if value > 180.0 { value -= 360.0 }
        if value < -180.0 { value += 360.0 }
        return value
    }

    /// True when `tzID` is a generic UTC/GMT fallback (e.g., Open-Meteo's `"GMT"` for oceans).
    static func isGenericGMTIdentifier(_ tzID: String) -> Bool {
        let normalized = tzID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return normalized == "GMT"
            || normalized == "UTC"
            || normalized == "ETC/GMT"
            || normalized == "ETC/UTC"
            || normalized == "GMT+0"
            || normalized == "GMT-0"
            || normalized == "GMT0"
    }

    /// Validates and clamps persisted or external coordinates/timezones so poisoned values
    /// (`NaN`, `±Infinity`, out-of-range lat/lon, invalid timezone, or ocean `"GMT"` far from 0° lon)
    /// can never poison app launch or astronomy calculations.
    func sanitized() -> ObservingLocation? {
        guard latitude.isFinite, longitude.isFinite else { return nil }
        let clampedLat = max(-90.0, min(90.0, latitude))
        let normLon = Self.normalizeLongitude(longitude)
        let cleanElevation: Double? = {
            guard let elev = elevationMeters, elev.isFinite else { return nil }
            return elev
        }()
        let cleanTZ: String? = {
            guard let raw = timeZoneIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty,
                  TimeZone(identifier: raw) != nil else {
                return nil
            }
            if Self.isGenericGMTIdentifier(raw), abs(normLon) > 15.0 {
                return nil
            }
            return raw
        }()
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return ObservingLocation(
            id: id.isEmpty ? UUID().uuidString : id,
            name: trimmedName.isEmpty ? "Observing Site" : trimmedName,
            latitude: clampedLat,
            longitude: normLon,
            elevationMeters: cleanElevation,
            bortleClass: max(1, min(9, bortleClass)),
            isCurrentLocation: isCurrentLocation,
            isBortleManualOverride: isBortleManualOverride,
            timeZoneIdentifier: cleanTZ,
            isBroadRegion: isBroadRegion
        )
    }

    /// Best-available local timezone for this observing site: explicit IANA identifier,
    /// device timezone for current GPS site, or solar longitude fallback for remote coordinates.
    var localTimeZone: TimeZone {
        if let tzID = timeZoneIdentifier, let tz = TimeZone(identifier: tzID) {
            return tz
        }
        if isCurrentLocation {
            return .current
        }
        let normLon = Self.normalizeLongitude(longitude)
        let approxHours = (normLon / 15.0).safeRoundedInt()
        let clampedHours = max(-12, min(14, approxHours))
        return TimeZone(secondsFromGMT: clampedHours * 3600) ?? .current
    }

    /// Gregorian calendar anchored in this site's local timezone.
    var localCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = localTimeZone
        return cal
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var coordinateSummary: String {
        let latDir = latitude >= 0 ? "N" : "S"
        let lonDir = longitude >= 0 ? "E" : "W"
        return String(format: "%.3f°%@  %.3f°%@", abs(latitude), latDir, abs(longitude), lonDir)
    }

    var bortleDescription: String {
        BortleEstimator.description(for: bortleClass)
    }

    var estimatedSQM: Double {
        BortleEstimator.sqmEstimate(for: bortleClass)
    }

    var milkyWayVisibilityNote: String {
        BortleEstimator.milkyWayNote(for: bortleClass)
    }

    static let presets: [ObservingLocation] = [
        ObservingLocation(
            id: "preset-flagstaff",
            name: "Flagstaff, AZ",
            latitude: 35.1983,
            longitude: -111.6513,
            elevationMeters: 2106,
            bortleClass: 4,
            isCurrentLocation: false,
            timeZoneIdentifier: "America/Phoenix"
        ),
        ObservingLocation(
            id: "preset-bigbend",
            name: "Big Bend, TX",
            latitude: 29.2500,
            longitude: -103.2500,
            elevationMeters: 1640,
            bortleClass: 1,
            isCurrentLocation: false,
            timeZoneIdentifier: "America/Chicago"
        ),
        ObservingLocation(
            id: "preset-bryce",
            name: "Bryce Canyon, UT",
            latitude: 37.5930,
            longitude: -112.1871,
            elevationMeters: 2400,
            bortleClass: 2,
            isCurrentLocation: false,
            timeZoneIdentifier: "America/Denver"
        ),
        ObservingLocation(
            id: "preset-cherrysprings",
            name: "Cherry Springs, PA",
            latitude: 41.6625,
            longitude: -77.8236,
            elevationMeters: 700,
            bortleClass: 2,
            isCurrentLocation: false,
            timeZoneIdentifier: "America/New_York"
        )
    ]
}
