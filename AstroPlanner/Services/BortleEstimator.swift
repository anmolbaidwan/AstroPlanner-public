import CoreLocation
import Foundation
import SwiftUI

/// Estimates local Bortle Class (1–9), Sky Quality Meter (SQM, mag/arcsec²),
/// and Milky Way visibility notes from coordinates using an embedded lookup table
/// of global light domes and dark-sky reserves.
nonisolated enum BortleEstimator {
    struct Estimate: Equatable, Sendable {
        let bortleClass: Int
        let sqm: Double
        let description: String
        let milkyWayNote: String
    }

    private struct LightDome {
        let lat: Double
        let lon: Double
        /// Characteristic light-pollution radius in kilometers (rough metro glow extent).
        let coreRadiusKm: Double
        let peakBortle: Double
    }

    // Representative major metropolitan light domes & regional anchors (compact offline heuristic).
    private static let metroDomes: [LightDome] = [
        // North America
        .init(lat: 40.7128, lon: -74.0060, coreRadiusKm: 130, peakBortle: 9), // New York
        .init(lat: 34.0522, lon: -118.2437, coreRadiusKm: 120, peakBortle: 9), // Los Angeles
        .init(lat: 41.8781, lon: -87.6298, coreRadiusKm: 110, peakBortle: 9), // Chicago
        .init(lat: 29.7604, lon: -95.3698, coreRadiusKm: 95, peakBortle: 9), // Houston
        .init(lat: 33.4484, lon: -112.0740, coreRadiusKm: 85, peakBortle: 8.5), // Phoenix
        .init(lat: 39.7392, lon: -104.9903, coreRadiusKm: 75, peakBortle: 8), // Denver
        .init(lat: 37.7749, lon: -122.4194, coreRadiusKm: 90, peakBortle: 8.5), // SF Bay Area
        .init(lat: 47.6062, lon: -122.3321, coreRadiusKm: 80, peakBortle: 8), // Seattle
        .init(lat: 32.7767, lon: -96.7970, coreRadiusKm: 95, peakBortle: 9), // Dallas-Fort Worth
        .init(lat: 33.7490, lon: -84.3880, coreRadiusKm: 90, peakBortle: 8.5), // Atlanta
        .init(lat: 25.7617, lon: -80.1918, coreRadiusKm: 85, peakBortle: 9), // Miami
        .init(lat: 42.3601, lon: -71.0589, coreRadiusKm: 85, peakBortle: 8.5), // Boston
        .init(lat: 38.9072, lon: -77.0369, coreRadiusKm: 95, peakBortle: 8.5), // Washington DC
        .init(lat: 39.9526, lon: -75.1652, coreRadiusKm: 85, peakBortle: 8.5), // Philadelphia
        .init(lat: 36.1699, lon: -115.1398, coreRadiusKm: 65, peakBortle: 9), // Las Vegas
        .init(lat: 32.7157, lon: -117.1611, coreRadiusKm: 70, peakBortle: 8.5), // San Diego
        .init(lat: 32.2226, lon: -110.9747, coreRadiusKm: 45, peakBortle: 7.5), // Tucson
        .init(lat: 35.1983, lon: -111.6513, coreRadiusKm: 20, peakBortle: 5.5), // Flagstaff (dark-sky ordinances)
        .init(lat: 40.7608, lon: -111.8910, coreRadiusKm: 55, peakBortle: 8), // Salt Lake City
        .init(lat: 43.6532, lon: -79.3832, coreRadiusKm: 100, peakBortle: 9), // Toronto
        .init(lat: 45.5017, lon: -73.5673, coreRadiusKm: 80, peakBortle: 8.5), // Montreal
        .init(lat: 49.2827, lon: -123.1207, coreRadiusKm: 70, peakBortle: 8), // Vancouver
        .init(lat: 51.0447, lon: -114.0719, coreRadiusKm: 55, peakBortle: 7.5), // Calgary
        .init(lat: 19.4326, lon: -99.1332, coreRadiusKm: 110, peakBortle: 9), // Mexico City
        .init(lat: 30.2672, lon: -97.7431, coreRadiusKm: 65, peakBortle: 8), // Austin
        .init(lat: 45.5152, lon: -122.6784, coreRadiusKm: 60, peakBortle: 8), // Portland
        .init(lat: 44.9778, lon: -93.2650, coreRadiusKm: 75, peakBortle: 8), // Minneapolis
        .init(lat: 42.3314, lon: -83.0458, coreRadiusKm: 85, peakBortle: 8.5), // Detroit
        // Europe
        .init(lat: 51.5074, lon: -0.1278, coreRadiusKm: 120, peakBortle: 9), // London
        .init(lat: 48.8566, lon: 2.3522, coreRadiusKm: 115, peakBortle: 9), // Paris
        .init(lat: 52.5200, lon: 13.4050, coreRadiusKm: 85, peakBortle: 8.5), // Berlin
        .init(lat: 40.4168, lon: -3.7038, coreRadiusKm: 80, peakBortle: 8.5), // Madrid
        .init(lat: 41.9028, lon: 12.4964, coreRadiusKm: 85, peakBortle: 8.5), // Rome
        .init(lat: 52.3676, lon: 4.9041, coreRadiusKm: 95, peakBortle: 8.5), // Amsterdam
        .init(lat: 55.7558, lon: 37.6173, coreRadiusKm: 120, peakBortle: 9), // Moscow
        // Asia-Pacific
        .init(lat: 35.6762, lon: 139.6503, coreRadiusKm: 130, peakBortle: 9), // Tokyo
        .init(lat: 31.2304, lon: 121.4737, coreRadiusKm: 125, peakBortle: 9), // Shanghai
        .init(lat: 39.9042, lon: 116.4074, coreRadiusKm: 125, peakBortle: 9), // Beijing
        .init(lat: 37.5665, lon: 126.9780, coreRadiusKm: 95, peakBortle: 9), // Seoul
        .init(lat: 28.6139, lon: 77.2090, coreRadiusKm: 115, peakBortle: 9), // Delhi
        .init(lat: 19.0760, lon: 72.8777, coreRadiusKm: 100, peakBortle: 9), // Mumbai
        .init(lat: 1.3521, lon: 103.8198, coreRadiusKm: 70, peakBortle: 9), // Singapore
        .init(lat: -33.8688, lon: 151.2093, coreRadiusKm: 85, peakBortle: 8.5), // Sydney
        .init(lat: -37.8136, lon: 144.9631, coreRadiusKm: 80, peakBortle: 8.5), // Melbourne
        // South America & Africa
        .init(lat: -23.5505, lon: -46.6333, coreRadiusKm: 115, peakBortle: 9), // São Paulo
        .init(lat: -34.6037, lon: -58.3816, coreRadiusKm: 95, peakBortle: 9), // Buenos Aires
        .init(lat: 30.0444, lon: 31.2357, coreRadiusKm: 95, peakBortle: 9) // Cairo
    ]

    // Known International Dark Sky Parks / reserves anchor points.
    private static let darkSkyAnchors: [(lat: Double, lon: Double, radiusKm: Double, bortle: Int)] = [
        (29.2500, -103.2500, 90, 1),  // Big Bend, TX
        (37.5930, -112.1871, 60, 2),  // Bryce Canyon, UT
        (41.6625, -77.8236, 40, 2),   // Cherry Springs, PA
        (36.5054, -117.0794, 80, 1),  // Death Valley, CA
        (38.2886, -111.6130, 60, 1),  // Capitol Reef, UT
        (43.9820, 170.4640, 60, 1),   // Aoraki Mackenzie, NZ
        (28.7566, -17.8891, 45, 2),   // La Palma, Canary Islands
        (-24.5000, -69.2500, 120, 1), // Atacama Desert, Chile
        (55.2800, -4.5000, 40, 3)     // Galloway Forest, UK
    ]

    static func estimate(for coordinate: CLLocationCoordinate2D) -> Estimate {
        let bortle = estimateBortleClass(latitude: coordinate.latitude, longitude: coordinate.longitude)
        return Estimate(
            bortleClass: bortle,
            sqm: sqmEstimate(for: bortle),
            description: description(for: bortle),
            milkyWayNote: milkyWayNote(for: bortle)
        )
    }

    static func estimateBortleClass(latitude: Double, longitude: Double) -> Int {
        // Check explicit dark-sky reserves first.
        for park in darkSkyAnchors {
            let d = haversineKm(lat1: latitude, lon1: longitude, lat2: park.lat, lon2: park.lon)
            if d <= park.radiusKm {
                return park.bortle
            }
        }

        // Accumulate light-dome intensity from nearby metros with smooth inverse-distance falloff.
        var maxContribution = 0.0
        for dome in metroDomes {
            let d = haversineKm(lat1: latitude, lon1: longitude, lat2: dome.lat, lon2: dome.lon)
            if d <= dome.coreRadiusKm * 3.8 {
                let ratio = d / dome.coreRadiusKm
                // Exponential decay approximating skyglow scattering
                let contribution = (dome.peakBortle - 1.5) * exp(-ratio * 0.72)
                if contribution > maxContribution {
                    maxContribution = contribution
                }
            }
        }

        let estimated = 2.0 + maxContribution
        return max(1, min(9, Int(estimated.rounded())))
    }

    /// Standard Bortle 1–9 map overlay color (Dark → Blue → Green → Yellow → Orange → Red → White-Magenta).
    @MainActor
    static func mapColor(for bortleClass: Int, nightVision: Bool) -> Color {
        let clamped = max(1, min(9, bortleClass))
        if nightVision {
            let alpha = 0.08 + Double(clamped - 1) * 0.055
            return AstroTheme.redPrimary.opacity(alpha)
        }
        switch clamped {
        case 1: return Color(red: 0.07, green: 0.11, blue: 0.24)  // Excellent Dark
        case 2: return Color(red: 0.14, green: 0.22, blue: 0.42)  // Typical Dark
        case 3: return Color(red: 0.16, green: 0.39, blue: 0.78)  // Rural Sky (Blue)
        case 4: return Color(red: 0.15, green: 0.72, blue: 0.55)  // Rural/Suburban (Emerald)
        case 5: return Color(red: 0.85, green: 0.78, blue: 0.22)  // Suburban (Yellow)
        case 6: return Color(red: 0.96, green: 0.54, blue: 0.18)  // Bright Suburban (Orange)
        case 7: return Color(red: 0.92, green: 0.29, blue: 0.27)  // Suburban/Urban (Red)
        case 8: return Color(red: 0.88, green: 0.34, blue: 0.68)  // City Sky (Magenta)
        default: return Color(red: 0.96, green: 0.93, blue: 0.99) // Inner-City (White-Violet)
        }
    }

    /// High-contrast foreground color for Bortle 1–9 pill badges rendered on dark glass surfaces.
    /// Brightens dark-sky classes (Bortle 1–3) so they remain effortlessly legible from 10 feet
    /// while preserving `mapColor(for:nightVision:)` for map overlays.
    @MainActor
    static func badgeForegroundColor(for bortleClass: Int, nightVision: Bool) -> Color {
        let clamped = max(1, min(9, bortleClass))
        if nightVision {
            return AstroTheme.redPrimary
        }
        switch clamped {
        case 1: return Color(red: 0.64, green: 0.85, blue: 1.00)  // Luminous Glacier Ice
        case 2: return Color(red: 0.52, green: 0.79, blue: 1.00)  // Crisp Sky Blue
        case 3: return Color(red: 0.44, green: 0.77, blue: 0.98)  // Bright Azure
        case 4: return Color(red: 0.36, green: 0.88, blue: 0.68)  // Bright Emerald
        case 5: return Color(red: 0.96, green: 0.86, blue: 0.38)  // Warm Gold
        case 6: return Color(red: 0.99, green: 0.66, blue: 0.34)  // Bright Amber-Orange
        case 7: return Color(red: 0.98, green: 0.48, blue: 0.46)  // Coral Red
        case 8: return Color(red: 0.96, green: 0.56, blue: 0.82)  // Bright Orchid
        default: return Color(red: 0.94, green: 0.92, blue: 0.99) // Crisp Lavender-White
        }
    }

    /// Translucent pill fill color paired with `badgeForegroundColor(for:nightVision:)`.
    @MainActor
    static func badgeBackgroundColor(for bortleClass: Int, nightVision: Bool) -> Color {
        if nightVision {
            return .black
        }
        return badgeForegroundColor(for: bortleClass, nightVision: false).opacity(0.18)
    }

    /// Crisp pill border color paired with `badgeForegroundColor(for:nightVision:)`.
    @MainActor
    static func badgeBorderColor(for bortleClass: Int, nightVision: Bool) -> Color {
        if nightVision {
            return AstroTheme.redBorder
        }
        return badgeForegroundColor(for: bortleClass, nightVision: false).opacity(0.45)
    }

    static func sqmEstimate(for bortleClass: Int) -> Double {
        switch max(1, min(9, bortleClass)) {
        case 1: 21.95
        case 2: 21.82
        case 3: 21.60
        case 4: 21.15
        case 5: 20.15
        case 6: 19.30
        case 7: 18.65
        case 8: 18.10
        default: 17.50
        }
    }

    static func description(for bortleClass: Int) -> String {
        switch max(1, min(9, bortleClass)) {
        case 1: "Excellent Dark"
        case 2: "Typical Dark"
        case 3: "Rural Sky"
        case 4: "Rural / Suburban"
        case 5: "Suburban"
        case 6: "Bright Suburban"
        case 7: "Suburban / Urban"
        case 8: "City Sky"
        default: "Inner-City"
        }
    }

    static func milkyWayNote(for bortleClass: Int) -> String {
        switch max(1, min(9, bortleClass)) {
        case 1: "Brilliant structure; casts faint shadows."
        case 2: "Detailed dust lanes & strong summer core."
        case 3: "Complex structure clearly visible overhead."
        case 4: "Distinct core visible above horizon glow."
        case 5: "Faint and washed out near horizon; zenith ok."
        case 6: "Barely visible directly overhead on dry nights."
        case 7: "Not visible naked-eye; use dual-band filters."
        default: "Obscured by skyglow; narrowband imaging advised."
        }
    }

    private static func haversineKm(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let r = 6371.0
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * .pi / 180.0) * cos(lat2 * .pi / 180.0)
            * sin(dLon / 2) * sin(dLon / 2)
        let c = 2 * atan2(sqrt(a), sqrt(max(0, 1 - a)))
        return r * c
    }
}
