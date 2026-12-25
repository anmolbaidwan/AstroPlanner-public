import Foundation
import os

/// Time-aware peak status evaluated strictly against the shower's local peak astro night
/// (evening dusk through peak morning dawn) in the observing site's local timezone.
nonisolated enum MeteorShowerPeakStatus: Equatable, Sendable {
    case upcoming(peakDate: Date, daysAway: Int)
    case tonight(peakDate: Date)
    case peaked(peakDate: Date)

    func label(timeZone: TimeZone = .current) -> String {
        switch self {
        case .upcoming(let peakDate, _):
            return "Peaks \(AstroTimeFormat.shortDate(peakDate, timeZone: timeZone))"
        case .tonight:
            return "Peaks Tonight"
        case .peaked(let peakDate):
            return "Peaked \(AstroTimeFormat.shortDate(peakDate, timeZone: timeZone))"
        }
    }

    var daysAwayIfUpcoming: Int? {
        if case .upcoming(_, let daysAway) = self {
            return daysAway
        }
        return nil
    }
}

/// Concrete full-`Date` occurrence of an annual meteor shower resolved in a specific local timezone.
/// Handles year-boundary showers (e.g., Quadrantids Dec 28, 2026 – Jan 12, 2027) without naive month/day math.
nonisolated struct MeteorShowerOccurrence: Equatable, Sendable {
    let showerID: String
    /// Start of the first active calendar day (00:00 local).
    let activeStartDate: Date
    /// Start of the final active calendar day (00:00 local).
    let activeEndDate: Date
    /// Start of the peak calendar day (00:00 local).
    let peakDate: Date
    /// 7 full days before `activeStartDate` (00:00 local).
    let visibilityStart: Date
    /// Morning dawn concluding the final active night (after `activeEndDate`).
    let visibilityEnd: Date
    /// Evening dusk beginning the peak astro night.
    let peakNightStart: Date
    /// Morning dawn concluding the peak astro night.
    let peakNightEnd: Date

    /// True during the shower's active date range through morning dawn after the final active night.
    func isActive(at referenceDate: Date) -> Bool {
        referenceDate >= activeStartDate && referenceDate < visibilityEnd
    }

    /// True strictly from `withinDays` full days before `peakDate` through morning dawn after `peakDate`.
    func isWithinPeakLeadIn(at referenceDate: Date, withinDays: Int = 7, calendar: Calendar) -> Bool {
        guard referenceDate < peakNightEnd else { return false }
        let refDay = calendar.startOfDay(for: referenceDate)
        let peakDay = calendar.startOfDay(for: peakDate)
        let daysAway = calendar.dateComponents([.day], from: refDay, to: peakDay).day ?? Int.max
        return daysAway <= max(0, withinDays)
    }

    /// True strictly from 7 full days before `activeStartDate` through morning dawn after `activeEndDate`.
    func isVisibleInBanner(at referenceDate: Date) -> Bool {
        referenceDate >= visibilityStart && referenceDate < visibilityEnd
    }

    /// Accurate peak status relative to the local peak astro night.
    func peakStatus(at referenceDate: Date, calendar: Calendar) -> MeteorShowerPeakStatus {
        if referenceDate >= peakNightEnd {
            return .peaked(peakDate: peakDate)
        }
        if referenceDate >= peakNightStart {
            return .tonight(peakDate: peakDate)
        }
        let refDay = calendar.startOfDay(for: referenceDate)
        let peakDay = calendar.startOfDay(for: peakDate)
        let daysAway = max(0, calendar.dateComponents([.day], from: refDay, to: peakDay).day ?? 0)
        return .upcoming(peakDate: peakDate, daysAway: daysAway)
    }

    /// Formatted active range matching the site's local calendar, e.g. `Active Dec 17–26` or `Active Dec 28–Jan 12`.
    func activeRangeLabel(timeZone: TimeZone) -> String {
        let start = AstroTimeFormat.shortDate(activeStartDate, timeZone: timeZone)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let startMonth = cal.component(.month, from: activeStartDate)
        let endMonth = cal.component(.month, from: activeEndDate)
        if startMonth == endMonth {
            let endDay = cal.component(.day, from: activeEndDate)
            return "Active \(start)–\(endDay)"
        }
        let end = AstroTimeFormat.shortDate(activeEndDate, timeZone: timeZone)
        return "Active \(start)–\(end)"
    }
}

nonisolated struct MeteorShower: Identifiable, Equatable, Codable, Sendable {
    let id: String
    let name: String
    let activeStartMonth: Int
    let activeStartDay: Int
    let activeEndMonth: Int
    let activeEndDay: Int
    let peakMonth: Int
    let peakDay: Int
    let zhr: Int
    let radiantRAHours: Double
    let radiantDecDeg: Double
    let constellation: String
    let parentBody: String
    let velocityKmS: Int
    let notes: String

    var radiantCoordinate: EquatorialCoordinate {
        EquatorialCoordinate(rightAscensionHours: radiantRAHours, declinationDegrees: radiantDecDeg)
    }

    var spansYearBoundary: Bool {
        (activeEndMonth * 100 + activeEndDay) < (activeStartMonth * 100 + activeStartDay)
    }

    var peakDateFormatted: String {
        let months = ["", "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        guard (1...12).contains(peakMonth) else { return "—" }
        return "\(months[peakMonth]) \(peakDay)"
    }

    /// Resolves the concrete full-`Date` occurrence for a given `startYear` in `calendar`.
    func occurrence(
        startingInYear startYear: Int,
        leadInDays: Int = 7,
        latitudeDegrees: Double? = nil,
        longitudeDegrees: Double? = nil,
        calendar: Calendar = .current
    ) -> MeteorShowerOccurrence {
        let activeStart = calendar.startOfDay(
            for: calendar.date(from: DateComponents(year: startYear, month: activeStartMonth, day: activeStartDay))
                ?? Date(timeIntervalSince1970: 0)
        )
        let endYear = spansYearBoundary ? startYear + 1 : startYear
        let activeEnd = calendar.startOfDay(
            for: calendar.date(from: DateComponents(year: endYear, month: activeEndMonth, day: activeEndDay))
                ?? activeStart
        )

        let startMD = activeStartMonth * 100 + activeStartDay
        let peakMD = peakMonth * 100 + peakDay
        let peakYear = (spansYearBoundary && peakMD < startMD) ? startYear + 1 : startYear
        let peakDate = calendar.startOfDay(
            for: calendar.date(from: DateComponents(year: peakYear, month: peakMonth, day: peakDay))
                ?? activeStart
        )

        let visibilityStart = calendar.date(byAdding: .day, value: -max(0, leadInDays), to: activeStart)
            ?? activeStart.addingTimeInterval(TimeInterval(-max(0, leadInDays) * 86_400))

        let (_, finalNightEnd) = Self.nightBounds(
            forEveningDay: activeEnd,
            latitudeDegrees: latitudeDegrees,
            longitudeDegrees: longitudeDegrees,
            calendar: calendar
        )
        let (peakStart, peakEnd) = Self.nightBounds(
            forEveningDay: peakDate,
            latitudeDegrees: latitudeDegrees,
            longitudeDegrees: longitudeDegrees,
            calendar: calendar
        )

        return MeteorShowerOccurrence(
            showerID: id,
            activeStartDate: activeStart,
            activeEndDate: activeEnd,
            peakDate: peakDate,
            visibilityStart: visibilityStart,
            visibilityEnd: finalNightEnd,
            peakNightStart: peakStart,
            peakNightEnd: peakEnd
        )
    }

    /// Returns the currently visible/active occurrence (within 7 days prior to `activeStartDate`
    /// through morning dawn after `activeEndDate`), or the next upcoming annual occurrence.
    func relevantOccurrence(
        at referenceDate: Date = Date(),
        leadInDays: Int = 7,
        latitudeDegrees: Double? = nil,
        longitudeDegrees: Double? = nil,
        calendar: Calendar = .current
    ) -> MeteorShowerOccurrence {
        let refYear = calendar.component(.year, from: referenceDate)
        let candidates = [refYear - 1, refYear, refYear + 1].map {
            occurrence(
                startingInYear: $0,
                leadInDays: leadInDays,
                latitudeDegrees: latitudeDegrees,
                longitudeDegrees: longitudeDegrees,
                calendar: calendar
            )
        }
        if let active = candidates.first(where: { $0.isVisibleInBanner(at: referenceDate) }) {
            return active
        }
        return candidates.first(where: { $0.visibilityEnd > referenceDate }) ?? candidates[candidates.count - 1]
    }

    private struct NightBoundsCacheKey: Hashable, Sendable {
        let year: Int
        let month: Int
        let day: Int
        let latE3: Int
        let lonE3: Int
        let timeZoneID: String
    }

    private struct NightBoundsCacheState: Sendable {
        var entries: [NightBoundsCacheKey: (start: Date, end: Date)] = [:]
        var order: [NightBoundsCacheKey] = []
    }

    private static let nightBoundsCacheLock = OSAllocatedUnfairLock(initialState: NightBoundsCacheState())
    private static let maxNightBoundsCacheEntries = 256

    /// Clears the in-memory memoized twilight bounds cache (used by unit tests).
    static func clearNightBoundsCache() {
        nightBoundsCacheLock.withLock { state in
            state.entries.removeAll()
            state.order.removeAll()
        }
    }

    /// Current entry count in the memoized twilight bounds cache (used by unit tests).
    static var nightBoundsCacheCount: Int {
        nightBoundsCacheLock.withLock { $0.entries.count }
    }

    /// Computes evening dusk and following morning dawn for `eveningDay` in `calendar`.
    /// Uses `AstronomyEngine` when coordinates are provided (memoized per calendar day, rounded site, and timezone),
    /// or 6:00 PM → 7:00 AM fallback otherwise.
    private static func nightBounds(
        forEveningDay eveningDay: Date,
        latitudeDegrees: Double?,
        longitudeDegrees: Double?,
        calendar: Calendar
    ) -> (start: Date, end: Date) {
        if let lat = latitudeDegrees, let lon = longitudeDegrees, lat.isFinite, lon.isFinite {
            let comps = calendar.dateComponents([.year, .month, .day], from: eveningDay)
            let key = NightBoundsCacheKey(
                year: comps.year ?? 0,
                month: comps.month ?? 0,
                day: comps.day ?? 0,
                latE3: (lat * 1000.0).safeRoundedInt(),
                lonE3: (lon * 1000.0).safeRoundedInt(),
                timeZoneID: calendar.timeZone.identifier
            )
            if let cached = nightBoundsCacheLock.withLock({ $0.entries[key] }) {
                return cached
            }

            let schedule = AstronomyEngine.twilightSchedule(
                forNightStartingOn: eveningDay,
                latitudeDegrees: lat,
                longitudeDegrees: lon,
                calendar: calendar
            )
            let bounds = (schedule.activeNightStart, schedule.activeNightEnd)
            nightBoundsCacheLock.withLock { state in
                if state.entries[key] == nil {
                    state.order.append(key)
                }
                state.entries[key] = bounds
                while state.order.count > maxNightBoundsCacheEntries {
                    let evicted = state.order.removeFirst()
                    state.entries.removeValue(forKey: evicted)
                }
            }
            return bounds
        }
        let dusk = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: eveningDay)
            ?? eveningDay.addingTimeInterval(18 * 3600)
        let nextDay = calendar.date(byAdding: .day, value: 1, to: eveningDay)
            ?? eveningDay.addingTimeInterval(86_400)
        let dawn = calendar.date(bySettingHour: 7, minute: 0, second: 0, of: nextDay)
            ?? nextDay.addingTimeInterval(7 * 3600)
        return (dusk, dawn)
    }

    /// Computes the next upcoming peak evening (or current peak night if still in progress)
    /// relative to `referenceDate` using full `Date` boundaries in `calendar`.
    func nextPeakDate(
        after referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> Date {
        let occ = relevantOccurrence(at: referenceDate, calendar: calendar)
        if occ.peakNightEnd > referenceDate {
            return calendar.date(bySettingHour: 22, minute: 0, second: 0, of: occ.peakDate) ?? occ.peakDate
        }
        let refYear = calendar.component(.year, from: referenceDate)
        let nextOcc = [refYear, refYear + 1, refYear + 2]
            .map { occurrence(startingInYear: $0, calendar: calendar) }
            .first(where: { $0.peakNightEnd > referenceDate }) ?? occ
        return calendar.date(bySettingHour: 22, minute: 0, second: 0, of: nextOcc.peakDate) ?? nextOcc.peakDate
    }

    /// True strictly when `referenceDate` falls between 7 full days before `activeStartDate`
    /// and morning dawn after the final active night (`activeEndDate`).
    func isVisibleInBanner(
        at referenceDate: Date = Date(),
        leadInDays: Int = 7,
        latitudeDegrees: Double? = nil,
        longitudeDegrees: Double? = nil,
        calendar: Calendar = .current
    ) -> Bool {
        relevantOccurrence(
            at: referenceDate,
            leadInDays: leadInDays,
            latitudeDegrees: latitudeDegrees,
            longitudeDegrees: longitudeDegrees,
            calendar: calendar
        ).isVisibleInBanner(at: referenceDate)
    }

    /// Peak status evaluated against the shower's local peak astro night.
    func peakStatus(
        at referenceDate: Date = Date(),
        latitudeDegrees: Double? = nil,
        longitudeDegrees: Double? = nil,
        calendar: Calendar = .current
    ) -> MeteorShowerPeakStatus {
        relevantOccurrence(
            at: referenceDate,
            latitudeDegrees: latitudeDegrees,
            longitudeDegrees: longitudeDegrees,
            calendar: calendar
        ).peakStatus(at: referenceDate, calendar: calendar)
    }

    /// Estimates the best local viewing time on peak night by finding when the shower radiant
    /// reaches peak altitude during dark hours (between 8 PM and 5 AM local time).
    func bestViewingDate(
        after referenceDate: Date = Date(),
        latitudeDegrees: Double,
        longitudeDegrees: Double,
        calendar: Calendar = .current
    ) -> Date {
        let peakEvening = nextPeakDate(after: referenceDate, calendar: calendar)
        let windowStart = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: peakEvening) ?? peakEvening
        let windowEnd = windowStart.addingTimeInterval(9 * 3600) // 8:00 PM -> 5:00 AM next morning

        var bestDate = calendar.date(bySettingHour: 2, minute: 0, second: 0, of: peakEvening.addingTimeInterval(24 * 3600))
            ?? peakEvening.addingTimeInterval(4 * 3600)
        var bestAltitude = -90.0

        var cursor = windowStart
        while cursor <= windowEnd {
            let horiz = AstronomyEngine.horizontalCoordinate(
                for: radiantCoordinate,
                at: cursor,
                latitudeDegrees: latitudeDegrees,
                longitudeDegrees: longitudeDegrees
            )
            if horiz.altitude > bestAltitude {
                bestAltitude = horiz.altitude
                bestDate = cursor
            }
            cursor = cursor.addingTimeInterval(15 * 60)
        }
        return bestDate
    }

    /// Strict 12-hour AM/PM best viewing time string (e.g., `2:15 AM`, `9:00 PM`).
    func bestViewingTimeFormatted(
        after referenceDate: Date = Date(),
        latitudeDegrees: Double,
        longitudeDegrees: Double,
        calendar: Calendar = .current
    ) -> String {
        let best = bestViewingDate(
            after: referenceDate,
            latitudeDegrees: latitudeDegrees,
            longitudeDegrees: longitudeDegrees,
            calendar: calendar
        )
        return AstroTimeFormat.time(best, timeZone: calendar.timeZone)
    }

    /// Concise status badge label (`Peaks Dec 22`, `Peaks Tonight`, or `Peaked Dec 22`).
    func bannerStatusLabel(
        from referenceDate: Date = Date(),
        latitudeDegrees: Double? = nil,
        longitudeDegrees: Double? = nil,
        calendar: Calendar = .current
    ) -> String {
        peakStatus(
            at: referenceDate,
            latitudeDegrees: latitudeDegrees,
            longitudeDegrees: longitudeDegrees,
            calendar: calendar
        ).label(timeZone: calendar.timeZone)
    }
}

nonisolated enum MeteorShowerCatalog {
    static let allShowers: [MeteorShower] = loadBundled()

    /// All annual showers sorted chronologically by current/next occurrence
    /// (peaking tonight first, then currently active, then soonest upcoming).
    static func upcoming(
        from date: Date = Date(),
        latitudeDegrees: Double? = nil,
        longitudeDegrees: Double? = nil,
        calendar: Calendar = .current
    ) -> [MeteorShower] {
        let entries = allShowers.map { shower -> (MeteorShower, MeteorShowerOccurrence) in
            let occ = shower.relevantOccurrence(
                at: date,
                latitudeDegrees: latitudeDegrees,
                longitudeDegrees: longitudeDegrees,
                calendar: calendar
            )
            return (shower, occ)
        }
        return entries
            .sorted { lhs, rhs in
                let lp = sortPriority(for: lhs.1, at: date, calendar: calendar)
                let rp = sortPriority(for: rhs.1, at: date, calendar: calendar)
                if lp != rp { return lp < rp }
                if lhs.1.peakDate != rhs.1.peakDate { return lhs.1.peakDate < rhs.1.peakDate }
                return lhs.0.name < rhs.0.name
            }
            .map(\.0)
    }

    /// Returns AT MOST ONE shower — the current active shower (kept until its final morning dawn
    /// has passed) or, when no shower is active, the next shower within `withinDays` of its peak.
    /// The second shower only replaces the first after the first shower has concluded.
    /// Returns `[]` during quiet periods when no shower is active or within `withinDays` of peak.
    static func featuredShowers(
        from date: Date = Date(),
        withinDays: Int = 7,
        latitudeDegrees: Double? = nil,
        longitudeDegrees: Double? = nil,
        calendar: Calendar = .current
    ) -> [MeteorShower] {
        let eligible = allShowers.compactMap { shower -> (MeteorShower, MeteorShowerOccurrence)? in
            let occ = shower.relevantOccurrence(
                at: date,
                leadInDays: withinDays,
                latitudeDegrees: latitudeDegrees,
                longitudeDegrees: longitudeDegrees,
                calendar: calendar
            )
            let isEligible = occ.isActive(at: date)
                || occ.isWithinPeakLeadIn(at: date, withinDays: withinDays, calendar: calendar)
            return isEligible ? (shower, occ) : nil
        }
        guard let current = eligible
            .sorted(by: { lhs, rhs in
                let lp = sortPriority(for: lhs.1, at: date, calendar: calendar)
                let rp = sortPriority(for: rhs.1, at: date, calendar: calendar)
                if lp != rp { return lp < rp }
                if lhs.1.peakDate != rhs.1.peakDate { return lhs.1.peakDate < rhs.1.peakDate }
                if lhs.1.visibilityEnd != rhs.1.visibilityEnd { return lhs.1.visibilityEnd < rhs.1.visibilityEnd }
                return lhs.0.name < rhs.0.name
            })
            .first
        else {
            return []
        }
        return [current.0]
    }

    private static func sortPriority(
        for occ: MeteorShowerOccurrence,
        at date: Date,
        calendar: Calendar
    ) -> Int {
        if case .tonight = occ.peakStatus(at: date, calendar: calendar) {
            return 0
        }
        if occ.isActive(at: date) {
            return 1
        }
        return 2
    }

    private static func loadBundled() -> [MeteorShower] {
        guard let url = Bundle.main.url(forResource: "MeteorShowers", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([MeteorShower].self, from: data) else {
            return fallbackShowers
        }
        return decoded
    }

    private static let fallbackShowers: [MeteorShower] = [
        MeteorShower(
            id: "perseids", name: "Perseids",
            activeStartMonth: 7, activeStartDay: 17, activeEndMonth: 8, activeEndDay: 24,
            peakMonth: 8, peakDay: 12, zhr: 100, radiantRAHours: 3.07, radiantDecDeg: 58.0,
            constellation: "Perseus", parentBody: "109P/Swift-Tuttle", velocityKmS: 59,
            notes: "Warm-season favorite rich in bright fireballs."
        ),
        MeteorShower(
            id: "geminids", name: "Geminids",
            activeStartMonth: 12, activeStartDay: 4, activeEndMonth: 12, activeEndDay: 17,
            peakMonth: 12, peakDay: 14, zhr: 150, radiantRAHours: 7.47, radiantDecDeg: 33.0,
            constellation: "Gemini", parentBody: "3200 Phaethon", velocityKmS: 35,
            notes: "Strongest reliable annual meteor shower."
        )
    ]
}
