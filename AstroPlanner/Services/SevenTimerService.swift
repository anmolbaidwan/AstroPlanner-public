import CoreLocation
import Foundation
import os

nonisolated struct SevenTimerSample: Equatable, Sendable {
    let date: Date
    /// Normalized 1 (Poor) ... 5 (Excellent)
    let seeing: Int
    /// Normalized 1 (Poor) ... 5 (Excellent)
    let transparency: Int
}

/// Fetches astronomical seeing and transparency forecasts from 7Timer! ASTRO (free, no key).
nonisolated struct SevenTimerService: Sendable {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    @concurrent
    func fetchAstroForecast(for coordinate: CLLocationCoordinate2D) async throws -> [SevenTimerSample] {
        var components = URLComponents(string: "https://www.7timer.info/bin/api.pl")
        components?.queryItems = [
            URLQueryItem(name: "lon", value: String(format: "%.3f", coordinate.longitude)),
            URLQueryItem(name: "lat", value: String(format: "%.3f", coordinate.latitude)),
            URLQueryItem(name: "product", value: "astro"),
            URLQueryItem(name: "output", value: "json")
        ]

        guard let url = components?.url else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12

        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }

        let decoded = try JSONDecoder().decode(SevenTimerResponse.self, from: data)
        guard let initDate = Self.parseInitDate(decoded.initTime) else {
            throw URLError(.cannotParseResponse)
        }

        return decoded.dataseries.map { entry in
            // 7Timer! uses 1 (best) ... 8 (worst) for seeing and transparency.
            // Invert & compress cleanly to an intuitive 1 (poor) ... 5 (excellent) Astrospheric-style scale.
            SevenTimerSample(
                date: initDate.addingTimeInterval(Double(entry.timepoint) * 3600.0),
                seeing: Self.normalizeSevenTimerScale(entry.seeing),
                transparency: Self.normalizeSevenTimerScale(entry.transparency)
            )
        }
    }

    static func normalizeSevenTimerScale(_ raw: Int) -> Int {
        switch raw {
        case ...2: 5
        case 3...4: 4
        case 5: 3
        case 6: 2
        default: 1
        }
    }

    private nonisolated static let initDateFormatterLock = OSAllocatedUnfairLock(initialState: makeInitDateFormatter())

    private nonisolated static func makeInitDateFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMddHH"
        return formatter
    }

    private static func parseInitDate(_ string: String) -> Date? {
        initDateFormatterLock.withLock { formatter in
            formatter.date(from: string)
        }
    }
}

private nonisolated struct SevenTimerResponse: Decodable {
    let initTime: String
    let dataseries: [DataPoint]

    enum CodingKeys: String, CodingKey {
        case initTime = "init"
        case dataseries
    }

    struct DataPoint: Decodable {
        let timepoint: Int
        let seeing: Int
        let transparency: Int
    }
}
