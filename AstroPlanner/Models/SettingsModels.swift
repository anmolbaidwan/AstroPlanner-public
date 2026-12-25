import Foundation

enum UnitSystem: String, CaseIterable, Identifiable, Codable, Sendable {
    case metric = "Metric (°C · km/h)"
    case imperial = "Imperial (°F · mph)"

    var id: String { rawValue }

    func formatTempDelta(_ deltaC: Double) -> String {
        switch self {
        case .metric:
            return String(format: "%.1f°", deltaC)
        case .imperial:
            return String(format: "%.1f°", deltaC * 9.0 / 5.0)
        }
    }

    func formatWind(_ kph: Double) -> String {
        switch self {
        case .metric:
            return String(format: "%.0f", kph)
        case .imperial:
            return String(format: "%.0f", kph * 0.621371)
        }
    }

    var windUnit: String {
        switch self {
        case .metric: "km/h"
        case .imperial: "mph"
        }
    }

    func formatDistanceKm(_ km: Double) -> String {
        switch self {
        case .metric:
            return String(format: "%.0f km", km)
        case .imperial:
            return String(format: "%.0f mi", km * 0.621371)
        }
    }

    func formatElevation(_ meters: Double) -> String {
        switch self {
        case .metric:
            return String(format: "%.0f m", meters)
        case .imperial:
            return String(format: "%.0f ft", meters * 3.28084)
        }
    }
}

nonisolated struct AlertPreferences: Equatable, Codable, Sendable {
    var meteorShowerAlerts: Bool = false
    var clearSkyAlerts: Bool = false
    var auroraAlerts: Bool = false
    var minClearSkyScore: Int = 72

    static let `default` = AlertPreferences()

    init(
        meteorShowerAlerts: Bool = false,
        clearSkyAlerts: Bool = false,
        auroraAlerts: Bool = false,
        minClearSkyScore: Int = 72
    ) {
        self.meteorShowerAlerts = meteorShowerAlerts
        self.clearSkyAlerts = clearSkyAlerts
        self.auroraAlerts = auroraAlerts
        self.minClearSkyScore = minClearSkyScore
    }

    enum CodingKeys: String, CodingKey {
        case meteorShowerAlerts, clearSkyAlerts, auroraAlerts, minClearSkyScore
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.meteorShowerAlerts = try c.decodeIfPresent(Bool.self, forKey: .meteorShowerAlerts) ?? false
        self.clearSkyAlerts = try c.decodeIfPresent(Bool.self, forKey: .clearSkyAlerts) ?? false
        self.auroraAlerts = try c.decodeIfPresent(Bool.self, forKey: .auroraAlerts) ?? false
        self.minClearSkyScore = try c.decodeIfPresent(Int.self, forKey: .minClearSkyScore) ?? 72
    }
}
