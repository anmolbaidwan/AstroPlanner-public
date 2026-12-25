import CoreLocation
import Foundation
import MapKit
import Observation

/// Pure display-name and broad-region resolver for Apple TV MapKit search results,
/// mirroring mobile `LocationNameResolver` so administrative areas never render blank.
nonisolated enum TVLocationNameResolver {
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

        if isPointOfInterest, let primary = itemName ?? compTitle {
            return primary
        }

        if let cityCtx {
            return cityCtx
        }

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

struct TVLocationSuggestion: Identifiable, Hashable {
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

/// Native MapKit as-you-type autocomplete and place resolver for Apple TV.
@MainActor
@Observable
final class TVLocationSearchController: NSObject, MKLocalSearchCompleterDelegate {
    private(set) var suggestions: [TVLocationSuggestion] = []
    private(set) var fallbackResults: [ObservingLocation] = []
    private(set) var isSearching = false
    private(set) var isResolving = false
    private(set) var searchError: String?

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
        searchError = nil
        fallbackResults = []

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
            try? await Task.sleep(for: .milliseconds(180))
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
        fallbackResults = []
        isSearching = false
        isResolving = false
        searchError = nil
    }

    func resolveSuggestion(_ suggestion: TVLocationSuggestion) async -> ObservingLocation? {
        isResolving = true
        searchError = nil
        defer { isResolving = false }

        let request = MKLocalSearch.Request(completion: suggestion.completion)
        let search = MKLocalSearch(request: request)
        do {
            let response = try await search.start()
            guard let item = response.mapItems.first else {
                searchError = "Couldn't find coordinates for \(suggestion.title)."
                return nil
            }
            return buildObservingLocation(
                from: item,
                boundingRegion: response.boundingRegion,
                completionTitle: suggestion.title,
                completionSubtitle: suggestion.subtitle,
                fallbackQuery: suggestion.title
            )
        } catch {
            searchError = "Search unavailable right now. Please try again."
            return nil
        }
    }

    func searchNaturalLanguage(_ rawQuery: String) async {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        isSearching = true
        searchError = nil
        defer { isSearching = false }

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = trimmed
        request.resultTypes = [.address, .pointOfInterest]
        let search = MKLocalSearch(request: request)

        do {
            let response = try await search.start()
            let mapped = response.mapItems.prefix(6).compactMap { item in
                buildObservingLocation(
                    from: item,
                    boundingRegion: response.boundingRegion,
                    completionTitle: nil,
                    completionSubtitle: nil,
                    fallbackQuery: trimmed
                )
            }
            fallbackResults = mapped
            if mapped.isEmpty && suggestions.isEmpty {
                searchError = "No matching places found for “\(trimmed)”."
            }
        } catch {
            fallbackResults = []
            searchError = "Unable to search places right now."
        }
    }

    private func buildObservingLocation(
        from item: MKMapItem,
        boundingRegion: MKCoordinateRegion,
        completionTitle: String?,
        completionSubtitle: String?,
        fallbackQuery: String?
    ) -> ObservingLocation? {
        let coord = item.location.coordinate
        let isPOI = item.pointOfInterestCategory != nil
        let label = TVLocationNameResolver.resolveDisplayName(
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
        let isBroad = TVLocationNameResolver.isBroadRegion(
            cityName: item.addressRepresentations?.cityName,
            isPointOfInterest: isPOI,
            latitudeDelta: boundingRegion.span.latitudeDelta,
            longitudeDelta: boundingRegion.span.longitudeDelta
        )
        let estimate = BortleEstimator.estimate(for: coord)
        let stableID = "place-\(String(format: "%.3f-%.3f", coord.latitude, coord.longitude))"
        return ObservingLocation(
            id: stableID,
            name: label,
            latitude: coord.latitude,
            longitude: coord.longitude,
            elevationMeters: nil,
            bortleClass: estimate.bortleClass,
            isCurrentLocation: false,
            isBortleManualOverride: false,
            timeZoneIdentifier: item.timeZone?.identifier,
            isBroadRegion: isBroad
        ).sanitized()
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
            var mapped: [TVLocationSuggestion] = []
            let rawResults = self.completer.results
            mapped.reserveCapacity(min(8, rawResults.count))
            for item in rawResults {
                let rawTitle = TVLocationNameResolver.nonEmpty(item.title)
                let rawSubtitle = TVLocationNameResolver.nonEmpty(item.subtitle) ?? ""
                guard let title = rawTitle ?? TVLocationNameResolver.nonEmpty(rawSubtitle) else { continue }
                let subtitle = (rawTitle == nil) ? "" : rawSubtitle
                let key = "\(title.lowercased())|\(subtitle.lowercased())"
                guard seen.insert(key).inserted else { continue }
                mapped.append(
                    TVLocationSuggestion(
                        id: key,
                        title: title,
                        subtitle: subtitle,
                        completion: item
                    )
                )
                if mapped.count >= 8 { break }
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
