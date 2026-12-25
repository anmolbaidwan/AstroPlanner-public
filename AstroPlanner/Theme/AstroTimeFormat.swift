import Foundation
import os

/// Centralized strict 12-hour AM/PM date and time formatter used across the entire app.
/// Forces `en_US_POSIX` locale so views never fall back to 24-hour time even if the
/// system region or device clock preference uses 24-hour formatting.
nonisolated enum AstroTimeFormat {
    private static let posixLocale = Locale(identifier: "en_US_POSIX")
    private static let lock = OSAllocatedUnfairLock(initialState: FormatterCache())

    private struct FormatterSet {
        let timeFormatter: DateFormatter
        let hourFormatter: DateFormatter
        let shortDateTimeFormatter: DateFormatter
        let fullDateTimeFormatter: DateFormatter
        let weekdayFormatter: DateFormatter
        let weekdayDayFormatter: DateFormatter
        let shortDateFormatter: DateFormatter
        let monthAbbrevFormatter: DateFormatter
        let dayNumberFormatter: DateFormatter

        init(timeZone: TimeZone) {
            self.timeFormatter = AstroTimeFormat.makeFormatter("h:mm a", timeZone: timeZone)
            self.hourFormatter = AstroTimeFormat.makeFormatter("h a", timeZone: timeZone)
            self.shortDateTimeFormatter = AstroTimeFormat.makeFormatter("MMM d, h:mm a", timeZone: timeZone)
            self.fullDateTimeFormatter = AstroTimeFormat.makeFormatter("MMM d, yyyy · h:mm a", timeZone: timeZone)
            self.weekdayFormatter = AstroTimeFormat.makeFormatter("EEE", timeZone: timeZone)
            self.weekdayDayFormatter = AstroTimeFormat.makeFormatter("EEE d", timeZone: timeZone)
            self.shortDateFormatter = AstroTimeFormat.makeFormatter("MMM d", timeZone: timeZone)
            self.monthAbbrevFormatter = AstroTimeFormat.makeFormatter("MMM", timeZone: timeZone)
            self.dayNumberFormatter = AstroTimeFormat.makeFormatter("d", timeZone: timeZone)
        }
    }

    private struct FormatterCache {
        var byTimeZoneID: [String: FormatterSet] = [:]

        mutating func set(for timeZone: TimeZone?) -> FormatterSet {
            let tz = timeZone ?? .current
            let key = "\(tz.identifier)#\(tz.secondsFromGMT())"
            if let existing = byTimeZoneID[key] {
                return existing
            }
            if byTimeZoneID.count >= 16 {
                byTimeZoneID.removeAll(keepingCapacity: true)
            }
            let created = FormatterSet(timeZone: tz)
            byTimeZoneID[key] = created
            return created
        }
    }

    private static func makeFormatter(_ format: String, timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = posixLocale
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter
    }

    /// Formats a timestamp in strict 12-hour time with minutes, e.g. `10:30 PM`, `1:15 AM`.
    static func time(_ date: Date, timeZone: TimeZone? = nil) -> String {
        lock.withLock { cache in
            cache.set(for: timeZone).timeFormatter.string(from: date)
        }
    }

    /// Formats a timestamp as a compact 12-hour label, e.g. `9 PM`, `12 AM`, `1 AM`.
    static func hour(_ date: Date, timeZone: TimeZone? = nil) -> String {
        lock.withLock { cache in
            cache.set(for: timeZone).hourFormatter.string(from: date)
        }
    }

    /// Formats a time interval in strict 12-hour time, e.g. `9:30 PM – 4:15 AM`.
    static func timeRange(_ start: Date, _ end: Date, timeZone: TimeZone? = nil) -> String {
        "\(time(start, timeZone: timeZone)) – \(time(end, timeZone: timeZone))"
    }

    /// Formats a `DateInterval` in strict 12-hour time.
    static func timeRange(_ interval: DateInterval, timeZone: TimeZone? = nil) -> String {
        timeRange(interval.start, interval.end, timeZone: timeZone)
    }

    /// Formats a date and time in 12-hour format, e.g. `Dec 21, 3:45 PM`.
    static func shortDateTime(_ date: Date, timeZone: TimeZone? = nil) -> String {
        lock.withLock { cache in
            cache.set(for: timeZone).shortDateTimeFormatter.string(from: date)
        }
    }

    /// Formats a full date and time in 12-hour format, e.g. `Dec 21, 2026 · 3:45 PM`.
    static func fullDateTime(_ date: Date, timeZone: TimeZone? = nil) -> String {
        lock.withLock { cache in
            cache.set(for: timeZone).fullDateTimeFormatter.string(from: date)
        }
    }

    /// Formats an abbreviated weekday, e.g. `Mon`.
    static func weekday(_ date: Date, timeZone: TimeZone? = nil) -> String {
        lock.withLock { cache in
            cache.set(for: timeZone).weekdayFormatter.string(from: date)
        }
    }

    /// Formats an abbreviated weekday + day number, e.g. `Mon 21`, `Tue 22`.
    static func weekdayDay(_ date: Date, timeZone: TimeZone? = nil) -> String {
        lock.withLock { cache in
            cache.set(for: timeZone).weekdayDayFormatter.string(from: date)
        }
    }

    /// Formats a compact month/day date, e.g. `Dec 21`.
    static func shortDate(_ date: Date, timeZone: TimeZone? = nil) -> String {
        lock.withLock { cache in
            cache.set(for: timeZone).shortDateFormatter.string(from: date)
        }
    }

    /// Formats an overnight calendar span in the site's local timezone, e.g. `Dec 22–23` or `Dec 31–Jan 1`.
    static func nightSpan(eveningDay: Date, timeZone: TimeZone? = nil) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone ?? .current
        let nextDay = cal.date(byAdding: .day, value: 1, to: eveningDay) ?? eveningDay.addingTimeInterval(86400)
        return lock.withLock { cache in
            let set = cache.set(for: timeZone)
            let startMonth = set.monthAbbrevFormatter.string(from: eveningDay)
            let endMonth = set.monthAbbrevFormatter.string(from: nextDay)
            let startDay = set.dayNumberFormatter.string(from: eveningDay)
            let endDay = set.dayNumberFormatter.string(from: nextDay)
            if startMonth == endMonth {
                return "\(startMonth) \(startDay)–\(endDay)"
            }
            return "\(startMonth) \(startDay)–\(endMonth) \(endDay)"
        }
    }

    /// Formats a fractional 24-hour clock value (e.g. Polar Alignment clock / hour angle)
    /// into strict 12-hour AM/PM format (e.g. `10:30 PM`, `1:15 AM`).
    static func clockReadout(hours24: Double) -> String {
        let safeHours = hours24.isFinite ? hours24 : 0.0
        let normalized = ((safeHours.truncatingRemainder(dividingBy: 24.0)) + 24.0)
            .truncatingRemainder(dividingBy: 24.0)
        let totalMinutes = (normalized * 60.0).safeRoundedInt() % (24 * 60)
        let hour24 = totalMinutes / 60
        let minute = totalMinutes % 60
        let suffix = hour24 >= 12 ? "PM" : "AM"
        let hour12 = (hour24 % 12 == 0) ? 12 : (hour24 % 12)
        return String(format: "%d:%02d %@", hour12, minute, suffix)
    }
}
