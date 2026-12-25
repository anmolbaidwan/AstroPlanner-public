import CoreLocation
import Foundation
import MapKit
import Observation

/// Pure, unit-testable display-name and broad-region resolver for MapKit search/geocoding results.
/// Guarantees that administrative areas (states, provinces, territories, countries) where `cityName`
/// is nil or empty never produce blank location names.
nonisolated enum LocationNameResolver {
    static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    static func resolveDisplayName(
        mapItemName: String?,
        cityWithContext: String?,
        cityName: String?,
        regionName: String?,
        shortAddress: String?,
        fullAddress: String?,
        completionTitle: String? = nil,
        completionSubtitle: String? = nil,
        fallbackQuery: String? = nil,
        isPointOfInterest: Bool = false,
        latitude: Double,
        longitude: Double
    ) -> String {
        let itemName = nonEmpty(mapItemName)
        let cityCtx = nonEmpty(cityWithContext)
        let city = nonEmpty(cityName)
        let region = nonEmpty(regionName)
        let shortAddr = nonEmpty(shortAddress)
        let fullAddr = nonEmpty(fullAddress)
        let compTitle = nonEmpty(completionTitle)
        let compSubtitle = nonEmpty(completionSubtitle)
        let query = nonEmpty(fallbackQuery)

        // Points of interest (parks, observatories, campgrounds) should keep their place name.
        if isPointOfInterest {
            if let primary = itemName ?? compTitle {
                return primary
            }
        }

        // Standard municipalities/cities prefer concise `City, ST` context when available.
        if let cityCtx {
            return cityCtx
        }

        // Administrative areas / territories / regions (e.g. Nunavut, Alaska) lack `cityName`.
        // Prefer `mapItem.name` or `completion.title`, optionally paired with country/region context.
        if let primary = itemName ?? compTitle ?? city {
            let context = compSubtitle ?? region
            if let context,
               !primary.contains(","),
               !primary.localizedCaseInsensitiveContains(context),
               !context.localizedCaseInsensitiveContains(primary),
               context.count <= 32 {
                return "\(primary), \(context)"
            }
            return primary
        }

        if let shortAddr { return shortAddr }
        if let region { return region }
        if let fullAddr { return fullAddr }
        if let query { return query }

        let latDir = latitude >= 0 ? "N" : "S"
        let lonDir = longitude >= 0 ? "E" : "W"
        return String(format: "%.2f°%@, %.2f°%@", abs(latitude), latDir, abs(longitude), lonDir)
    }

    static func isBroadRegion(
        cityName: String?,
        isPointOfInterest: Bool,
        latitudeDelta: Double,
        longitudeDelta: Double
    ) -> Bool {
        if isPointOfInterest { return false }
        if nonEmpty(cityName) == nil { return true }
        return latitudeDelta >= 1.8 || longitudeDelta >= 2.5
    }
}

struct LocationAutocompleteSuggestion: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let completion: MKLocalSearchCompletion

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// Native MapKit as-you-type autocomplete controller backed by `MKLocalSearchCompleter`.
/// Debounces input (~150 ms) and guards against stale out-of-order callbacks cleanly.
@MainActor
@Observable
final class LocationAutocompleteController: NSObject, MKLocalSearchCompleterDelegate {
    private(set) var suggestions: [LocationAutocompleteSuggestion] = []
    private(set) var isSearching = false

    @ObservationIgnored private let completer = MKLocalSearchCompleter()
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var requestGeneration: UInt64 = 0
    @ObservationIgnored private var activeQuery = ""

    override init() {
        super.init()
        completer.resultTypes = [.address, .pointOfInterest]
        completer.delegate = self
    }

    func updateQuery(_ rawQuery: String) {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        debounceTask?.cancel()
        debounceTask = nil
        requestGeneration &+= 1
        let generation = requestGeneration

        guard !trimmed.isEmpty else {
            activeQuery = ""
            completer.cancel()
            suggestions = []
            isSearching = false
            return
        }

        activeQuery = trimmed
        isSearching = true
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self, !Task.isCancelled, self.requestGeneration == generation else { return }
            self.completer.queryFragment = trimmed
        }
    }

    func cancel() {
        debounceTask?.cancel()
        debounceTask = nil
        requestGeneration &+= 1
        activeQuery = ""
        completer.cancel()
        suggestions = []
        isSearching = false
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard !self.activeQuery.isEmpty else {
                self.suggestions = []
                self.isSearching = false
                return
            }
            var seen: Set<String> = []
            var mapped: [LocationAutocompleteSuggestion] = []
            let rawResults = self.completer.results
            mapped.reserveCapacity(min(10, rawResults.count))
            for item in rawResults {
                let rawTitle = LocationNameResolver.nonEmpty(item.title)
                let rawSubtitle = LocationNameResolver.nonEmpty(item.subtitle) ?? ""
                guard let title = rawTitle ?? LocationNameResolver.nonEmpty(rawSubtitle) else { continue }
                let subtitle = (rawTitle == nil) ? "" : rawSubtitle
                let key = "\(title.lowercased())|\(subtitle.lowercased())"
                guard seen.insert(key).inserted else { continue }
                mapped.append(
                    LocationAutocompleteSuggestion(
                        id: key,
                        title: title,
                        subtitle: subtitle,
                        completion: item
                    )
                )
                if mapped.count >= 10 { break }
            }
            self.suggestions = mapped
            self.isSearching = false
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isSearching = false
            if self.activeQuery.isEmpty {
                self.suggestions = []
            }
        }
    }
}

@MainActor
final class LocationService: NSObject {
    private let manager = CLLocationManager()

    override init() {
        super.init()
    }

    func fetchCurrentLocation() async -> Result<ObservingLocation, LocationFetchError> {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }

        do {
            let location = try await withThrowingTaskGroup(of: CLLocation.self) { group in
                group.addTask {
                    for try await update in CLLocationUpdate.liveUpdates(.default) {
                        if update.authorizationDenied || update.authorizationDeniedGlobally || update.authorizationRestricted {
                            throw LocationFetchError.permissionDenied
                        }
                        if let fix = update.location {
                            return fix
                        }
                    }
                    throw LocationFetchError.unavailable
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(10))
                    throw LocationFetchError.timeout
                }

                guard let result = try await group.next() else {
                    throw LocationFetchError.unavailable
                }
                group.cancelAll()
                return result
            }

            let geoInfo = await reverseGeocodeInfo(for: location)
            let placeName = geoInfo.name ?? "Current Location"
            let elevation = location.verticalAccuracy >= 0 ? location.altitude : nil
            let bortleEstimate = BortleEstimator.estimate(for: location.coordinate)
            return .success(
                ObservingLocation(
                    id: "current-gps",
                    name: placeName,
                    latitude: location.coordinate.latitude,
                    longitude: location.coordinate.longitude,
                    elevationMeters: elevation,
                    bortleClass: bortleEstimate.bortleClass,
                    isCurrentLocation: true,
                    isBortleManualOverride: false,
                    timeZoneIdentifier: geoInfo.timeZoneIdentifier ?? TimeZone.current.identifier,
                    isBroadRegion: false
                )
            )
        } catch let error as LocationFetchError {
            return .failure(error)
        } catch {
            return .failure(.unavailable)
        }
    }

    private func reverseGeocodeInfo(for location: CLLocation) async -> (name: String?, timeZoneIdentifier: String?) {
        guard let request = MKReverseGeocodingRequest(location: location) else { return (nil, nil) }
        let items = try? await request.mapItems
        guard let item = items?.first else { return (nil, nil) }
        let coord = location.coordinate
        let label = LocationNameResolver.resolveDisplayName(
            mapItemName: item.name,
            cityWithContext: item.addressRepresentations?.cityWithContext(.short),
            cityName: item.addressRepresentations?.cityName,
            regionName: item.addressRepresentations?.regionName,
            shortAddress: item.address?.shortAddress,
            fullAddress: item.address?.fullAddress,
            isPointOfInterest: item.pointOfInterestCategory != nil,
            latitude: coord.latitude,
            longitude: coord.longitude
        )
        return (label, item.timeZone?.identifier)
    }

    /// Resolves a tapped `MKLocalSearchCompleter` suggestion into an `ObservingLocation`
    /// using `MKLocalSearch.Request(completion:)` with guaranteed non-blank display naming.
    func resolveSuggestion(_ suggestion: LocationAutocompleteSuggestion) async -> ObservingLocation? {
        let request = MKLocalSearch.Request(completion: suggestion.completion)
        let search = MKLocalSearch(request: request)
        do {
            let response = try await search.start()
            guard let item = response.mapItems.first else { return nil }
            return buildObservingLocation(
                from: item,
                boundingRegion: response.boundingRegion,
                completionTitle: suggestion.title,
                completionSubtitle: suggestion.subtitle,
                fallbackQuery: suggestion.title
            )
        } catch {
            return nil
        }
    }

    /// Fallback natural-language search (e.g. pressing keyboard Search directly).
    func searchLocations(query: String) async -> [ObservingLocation] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = trimmed
        request.resultTypes = [.address, .pointOfInterest]
        let search = MKLocalSearch(request: request)

        do {
            let response = try await search.start()
            let items = Array(response.mapItems.prefix(6))
            var results: [ObservingLocation] = []
            results.reserveCapacity(items.count)
            for item in items {
                let loc = buildObservingLocation(
                    from: item,
                    boundingRegion: response.boundingRegion,
                    completionTitle: nil,
                    completionSubtitle: nil,
                    fallbackQuery: trimmed
                )
                results.append(loc)
            }
            return results
        } catch {
            return []
        }
    }

    private func buildObservingLocation(
        from item: MKMapItem,
        boundingRegion: MKCoordinateRegion,
        completionTitle: String?,
        completionSubtitle: String?,
        fallbackQuery: String?
    ) -> ObservingLocation {
        let coord = item.location.coordinate
        let isPOI = item.pointOfInterestCategory != nil
        let label = LocationNameResolver.resolveDisplayName(
            mapItemName: item.name,
            cityWithContext: item.addressRepresentations?.cityWithContext(.short),
            cityName: item.addressRepresentations?.cityName,
            regionName: item.addressRepresentations?.regionName,
            shortAddress: item.address?.shortAddress,
            fullAddress: item.address?.fullAddress,
            completionTitle: completionTitle,
            completionSubtitle: completionSubtitle,
            fallbackQuery: fallbackQuery,
            isPointOfInterest: isPOI,
            latitude: coord.latitude,
            longitude: coord.longitude
        )
        let isBroad = LocationNameResolver.isBroadRegion(
            cityName: item.addressRepresentations?.cityName,
            isPointOfInterest: isPOI,
            latitudeDelta: boundingRegion.span.latitudeDelta,
            longitudeDelta: boundingRegion.span.longitudeDelta
        )
        let bortleEstimate = BortleEstimator.estimate(for: coord)
        let stableID = "place-\(String(format: "%.3f-%.3f", coord.latitude, coord.longitude))"
        return ObservingLocation(
            id: stableID,
            name: label,
            latitude: coord.latitude,
            longitude: coord.longitude,
            elevationMeters: nil,
            bortleClass: bortleEstimate.bortleClass,
            isCurrentLocation: false,
            isBortleManualOverride: false,
            timeZoneIdentifier: item.timeZone?.identifier,
            isBroadRegion: isBroad
        )
    }
}

enum LocationFetchError: LocalizedError, Sendable {
    case permissionDenied
    case timeout
    case unavailable

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            "Location disabled — enable in Settings or select a saved site."
        case .timeout:
            "GPS timed out — showing saved site."
        case .unavailable:
            "Location unavailable right now."
        }
    }
}
