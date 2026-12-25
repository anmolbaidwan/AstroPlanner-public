import Foundation
import UserNotifications

/// Manages local push notifications for automatic location-aware Aurora visibility alerts
/// (requiring astronomical/nautical darkness, local visibility tier >= 3/5 Possible via geomagnetic
/// dipole latitude or NOAA OVATION grid, dynamic tier-based cloud caps, and built-in sustained
/// southward IMF Bz <= -5.0 nT with G3+ Kp >= 7.0 / unavailable-feed fail-safe), meteor shower peaks
/// (24h prior & peak evening at 6:00 PM site time with ZHR and AM/PM viewing time), clear-sky windows,
/// and on-demand test notifications.
@MainActor
final class NotificationService {
    static let shared = NotificationService()

    enum AuthState: Equatable, Sendable {
        case notDetermined
        case authorized
        case denied
    }

    enum TestNotificationResult: Equatable, Sendable {
        case scheduled
        case denied
        case failed
    }

    /// Describes the IMF Bz verification state attached to an Aurora Alert evaluation.
    nonisolated enum BzStatus: Equatable, Sendable {
        /// Rolling average IMF Bz is sustainably southward (<= -5.0 nT).
        case sustainedSouthward(Double)
        /// Major geomagnetic storm fail-safe (Kp >= 7.0) allowed through even though Bz > -5.0 nT.
        case stormOverride(Double)
        /// NOAA SWPC RTSW magnetometer feed was unreachable or returned no Bz data (fail-safe).
        case feedUnavailable
        /// NOAA SWPC RTSW magnetometer reading is older than 45 minutes (fail-safe).
        case feedStale(Double?)

        var statusPhrase: String {
            switch self {
            case .sustainedSouthward(let bz):
                return String(format: "Bz −%.1f nT southward", abs(bz))
            case .stormOverride(let bz):
                let sign = bz >= 0 ? "+" : "−"
                return String(format: "Bz %@%.1f nT (G3+ storm)", sign, abs(bz))
            case .feedUnavailable:
                return "Bz feed unavailable"
            case .feedStale:
                return "Bz feed stale"
            }
        }
    }

    nonisolated struct AuroraAlertEvaluation: Equatable, Sendable {
        let kp: Double
        let tier: LocalAuroraTier
        let eventTime: Date
        let cloudCoverPercent: Double?
        let ovationPercent: Int?
        let isWithinNextHour: Bool
        let imfBzNt: Double?
        let bzStatus: BzStatus

        /// Concise, telemetry-rich body (e.g. "Likely · Kp 5.6 · OVATION 42% · Bz −7.2 nT southward · Clear skies").
        func formattedNotificationBody(location: ObservingLocation) -> String {
            var parts: [String] = [
                tier.label,
                String(format: "Kp %.1f", kp)
            ]
            if let ovationPercent, ovationPercent > 0 {
                parts.append("OVATION \(ovationPercent)%")
            }
            parts.append(bzStatus.statusPhrase)
            let skyPart: String = {
                guard let clouds = cloudCoverPercent else { return "Dark skies" }
                if clouds <= 20 { return "Clear skies" }
                return "\(clouds.safeRoundedInt())% clouds"
            }()
            parts.append(skyPart)

            let summary = parts.joined(separator: " · ")
            let geomagLat = GeomagneticLocationModel.geomagneticLatitude(
                latitude: location.latitude,
                longitude: location.longitude
            )
            let direction = GeomagneticLocationModel.viewingDirectionLabel(geomagneticLatitude: geomagLat)
            if isWithinNextHour {
                return "\(summary). Look toward the \(direction) from \(location.name) now."
            }
            let timeText = AstroTimeFormat.time(eventTime, timeZone: location.localTimeZone)
            return "\(summary). Window near \(timeText) (\(location.name), \(direction))."
        }
    }

    /// Sustained southward IMF Bz threshold (20-min rolling mean) required for non-fail-safe aurora alerts.
    nonisolated static let sustainedSouthwardBzThresholdNt: Double = -5.0
    /// Extreme geomagnetic storm Kp threshold that bypasses the Bz gate as a fail-safe.
    nonisolated static let stormOverrideKpThreshold: Double = 7.0
    /// Maximum age of a live RTSW magnetometer reading before it is considered stale (45 minutes).
    nonisolated static let bzStalenessIntervalSeconds: TimeInterval = 45 * 60
    /// Maximum solar altitude (degrees) for astronomical or nautical darkness.
    nonisolated static let darknessSunAltitudeCeilingDeg: Double = -12.0

    private let center = UNUserNotificationCenter.current()

    func authorizationStatus() async -> AuthState {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return .authorized
        case .denied:
            return .denied
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .notDetermined
        }
    }

    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func syncAllAlerts(
        preferences: AlertPreferences,
        location: ObservingLocation,
        forecast: WeatherForecast?,
        showers: [MeteorShower]? = nil
    ) async {
        let status = await authorizationStatus()
        guard status == .authorized, !Task.isCancelled else {
            return
        }

        // Compute all astronomical / solar / radiant notification payloads strictly off @MainActor.
        let planned = await Self.buildScheduledPayloads(
            preferences: preferences,
            location: location,
            forecast: forecast,
            showers: showers
        )
        guard !Task.isCancelled else { return }

        // Remove only our managed categories before rescheduling.
        let pending = await center.pendingNotificationRequests()
        guard !Task.isCancelled else { return }
        let idsToRemove = pending.map(\.identifier).filter {
            $0.hasPrefix("meteor.") || $0.hasPrefix("clearsky.") || $0.hasPrefix("aurora.")
        }
        center.removePendingNotificationRequests(withIdentifiers: idsToRemove)

        for item in planned {
            guard !Task.isCancelled else { return }
            let content = UNMutableNotificationContent()
            content.title = item.title
            content.body = item.body
            content.sound = .default

            let trigger: UNNotificationTrigger
            switch item.trigger {
            case .calendar(let comps):
                trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            case .timeInterval(let interval):
                trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
            }
            let request = UNNotificationRequest(identifier: item.identifier, content: content, trigger: trigger)
            try? await center.add(request)
        }
    }

    func pendingManagedCount() async -> Int {
        let pending = await center.pendingNotificationRequests()
        return pending.filter {
            $0.identifier.hasPrefix("meteor.") || $0.identifier.hasPrefix("clearsky.") || $0.identifier.hasPrefix("aurora.")
        }.count
    }

    /// Sends an immediate test notification (2-second delay) so the user can verify
    /// permissions, sound, and banner styling directly on their device.
    func sendTestNotification(
        location: ObservingLocation,
        spaceWeather: SpaceWeatherSnapshot?,
        nextShower: MeteorShower?
    ) async -> TestNotificationResult {
        var status = await authorizationStatus()
        if status == .notDetermined {
            let granted = await requestAuthorization()
            status = granted ? .authorized : .denied
        }
        guard status == .authorized else {
            return .denied
        }

        let now = Date()
        let kpText = spaceWeather.map { String(format: "Kp %.1f", $0.kpIndex) } ?? "Kp 5.0"
        let bzText: String = {
            guard let bz = spaceWeather?.effectiveRollingBzNt else { return "" }
            let sign = bz >= 0 ? "+" : "−"
            return String(format: " · Bz %@%.1f nT", sign, abs(bz))
        }()
        let timeText = AstroTimeFormat.time(now, timeZone: location.localTimeZone)
        let showerSummary: String
        if let shower = nextShower {
            let bestTime = shower.bestViewingTimeFormatted(
                after: now,
                latitudeDegrees: location.latitude,
                longitudeDegrees: location.longitude,
                calendar: location.localCalendar
            )
            showerSummary = "Next shower: \(shower.name) (ZHR \(shower.zhr), best \(bestTime))."
        } else {
            showerSummary = "Aurora & meteor peak alerts are ready for tonight."
        }

        let content = UNMutableNotificationContent()
        content.title = "AstroPlanner Alert Test · \(location.name)"
        content.subtitle = "Sent at \(timeText) · Live \(kpText)\(bzText)"
        content.body = "Notifications are active! \(showerSummary)"
        content.sound = .default

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)
        let request = UNNotificationRequest(
            identifier: "test.notification.\(UUID().uuidString)",
            content: content,
            trigger: trigger
        )
        do {
            try await center.add(request)
            return .scheduled
        } catch {
            return .failed
        }
    }

    /// Pure automatic location-aware evaluator for Aurora visibility requiring ALL real-world criteria:
    /// 1. Astronomical or Nautical darkness at the active location (`sunAltitude < -12°`)
    /// 2. Local visibility tier `>= 3/5 Possible` derived dynamically from the active location's centered
    ///    dipole geomagnetic latitude + live NOAA OVATION grid sampling (overhead & poleward horizon)
    /// 3. Dynamic cloud-cover cap scaled to intensity (`<= 50%` for 3/5 Possible, `<= 60%` for 4/5 Likely,
    ///    `<= 70%` for 5/5 Active)
    /// 4. Built-in sustained southward IMF Bz rolling average (`avgBz <= -5.0 nT`)
    ///
    /// Fail-safe: If the NOAA RTSW Bz feed is unreachable or stale (> 45 min old), OR if
    /// `candidate.kp >= 7.0` (G3+ geomagnetic storm), the alert is still permitted and notes
    /// the Bz state explicitly in `bzStatus`.
    nonisolated static func evaluateAuroraAlert(
        spaceWeather: SpaceWeatherSnapshot,
        hourly: [HourlyWeatherPoint],
        location: ObservingLocation,
        now: Date = Date()
    ) -> AuroraAlertEvaluation? {
        // Classify Bz feed availability & freshness once relative to `now`.
        let rollingBz = spaceWeather.effectiveRollingBzNt
        let isBzStale: Bool = {
            guard let observedAt = spaceWeather.imfObservedAt else { return false }
            return now.timeIntervalSince(observedAt) > bzStalenessIntervalSeconds
        }()

        // Build candidate timeline: live current reading + future 3-hour forecast windows
        var candidates: [(time: Date, kp: Double, includeOvation: Bool)] = [(now, spaceWeather.kpIndex, true)]
        for pt in spaceWeather.forecast where pt.time >= now.addingTimeInterval(-1800) {
            let nearNow = abs(pt.time.timeIntervalSince(now)) <= 3600
            candidates.append((pt.time, pt.kp, nearNow))
        }
        candidates.sort { $0.time < $1.time }

        for candidate in candidates {
            // Condition 1: Astronomical or Nautical darkness at location (Sun altitude < -12°)
            let sunAlt = AstronomyEngine.sunPosition(
                for: candidate.time,
                latitudeDegrees: location.latitude,
                longitudeDegrees: location.longitude
            ).altitude
            guard sunAlt < darknessSunAltitudeCeilingDeg else { continue }

            // Condition 2: Dynamic location-aware local visibility tier >= 3/5 Possible
            let candidateSW = SpaceWeatherSnapshot(
                fetchedAt: spaceWeather.fetchedAt,
                kpIndex: candidate.kp,
                sourceName: spaceWeather.sourceName,
                forecast: spaceWeather.forecast,
                kpObservedAt: spaceWeather.kpObservedAt,
                isObservedKp: spaceWeather.isObservedKp,
                kpSourceKind: spaceWeather.kpSourceKind,
                imfBzNt: spaceWeather.imfBzNt,
                imfBzRollingAvgNt: spaceWeather.imfBzRollingAvgNt,
                imfBtNt: spaceWeather.imfBtNt,
                imfObservedAt: spaceWeather.imfObservedAt,
                ovationSample: candidate.includeOvation ? spaceWeather.ovationSample : nil
            )
            let visibility = LocalAuroraVisibility.evaluate(
                spaceWeather: candidateSW,
                location: location,
                hourly: hourly,
                moon: nil,
                now: candidate.time,
                timeZone: location.localTimeZone
            )
            guard visibility.potentialTier >= .possible else { continue }

            // Condition 3: Dynamic local cloud-cover cap scaled to tier (50% / 60% / 70%)
            let matchingHour = hourly.min {
                abs($0.date.timeIntervalSince(candidate.time)) < abs($1.date.timeIntervalSince(candidate.time))
            }
            let clouds = matchingHour?.cloudCoverTotal
            let dynamicCloudCap = visibility.potentialTier.maxAlertCloudCoverPercent
            if let clouds, clouds > Double(dynamicCloudCap) {
                continue
            }

            // Condition 4: Built-in sustained southward IMF Bz (<= -5.0 nT) with fail-safe
            let resolvedBzStatus: BzStatus
            if let bz = rollingBz {
                if isBzStale {
                    // Fail-safe: stale Bz feed — allow alert through and note stale status
                    resolvedBzStatus = .feedStale(bz)
                } else if bz <= sustainedSouthwardBzThresholdNt {
                    resolvedBzStatus = .sustainedSouthward(bz)
                } else if candidate.kp >= stormOverrideKpThreshold {
                    // Fail-safe: major G3+ storm (Kp >= 7.0) overrides weak/northward Bz
                    resolvedBzStatus = .stormOverride(bz)
                } else {
                    // Fresh Bz is not sustainably southward and Kp < 7.0 -> suppress false alarm
                    continue
                }
            } else {
                // Fail-safe: Bz feed unreachable / unavailable -> allow alert through and note status
                resolvedBzStatus = .feedUnavailable
            }

            let withinNextHour = candidate.time <= now.addingTimeInterval(3600)
            return AuroraAlertEvaluation(
                kp: candidate.kp,
                tier: visibility.potentialTier,
                eventTime: candidate.time,
                cloudCoverPercent: clouds,
                ovationPercent: candidate.includeOvation ? spaceWeather.ovationSample?.bestLocalProbability : nil,
                isWithinNextHour: withinNextHour,
                imfBzNt: rollingBz,
                bzStatus: resolvedBzStatus
            )
        }
        return nil
    }

    private nonisolated struct PlannedNotification: Sendable {
        enum TriggerKind: Sendable {
            case calendar(DateComponents)
            case timeInterval(TimeInterval)
        }
        let identifier: String
        let title: String
        let body: String
        let trigger: TriggerKind
    }

    @concurrent
    private nonisolated static func buildScheduledPayloads(
        preferences: AlertPreferences,
        location: ObservingLocation,
        forecast: WeatherForecast?,
        showers: [MeteorShower]?
    ) async -> [PlannedNotification] {
        guard !Task.isCancelled else { return [] }
        let calendar = location.localCalendar
        let now = Date()
        var planned: [PlannedNotification] = []

        if preferences.meteorShowerAlerts {
            let activeShowers = showers ?? MeteorShowerCatalog.allShowers
            for shower in activeShowers {
                guard !Task.isCancelled else { return [] }
                let peakNight = shower.nextPeakDate(after: now, calendar: calendar)
                let bestViewingTime = shower.bestViewingTimeFormatted(
                    after: now,
                    latitudeDegrees: location.latitude,
                    longitudeDegrees: location.longitude,
                    calendar: calendar
                )

                // (1) 24 hours prior to peak (6:00 PM site time the evening before peak night)
                let peakEvening = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: peakNight) ?? peakNight
                let oneDayBefore = peakEvening.addingTimeInterval(-24 * 3600)
                if oneDayBefore > now.addingTimeInterval(60) {
                    let comps = calendar.dateComponents([.timeZone, .year, .month, .day, .hour, .minute], from: oneDayBefore)
                    planned.append(
                        PlannedNotification(
                            identifier: "meteor.\(shower.id).24h",
                            title: "\(shower.name) Peaks Tomorrow",
                            body: "ZHR ~\(shower.zhr)/hr · Radiant in \(shower.constellation). Peak night is \(shower.peakDateFormatted); best viewing around \(bestViewingTime).",
                            trigger: .calendar(comps)
                        )
                    )
                }

                // (2) Evening of the peak at 6:00 PM site time
                if peakEvening > now.addingTimeInterval(60) {
                    let comps = calendar.dateComponents([.timeZone, .year, .month, .day, .hour, .minute], from: peakEvening)
                    planned.append(
                        PlannedNotification(
                            identifier: "meteor.\(shower.id).dayof",
                            title: "\(shower.name) Peaks Tonight",
                            body: "Expect up to \(shower.zhr) meteors/hr under dark skies. Best viewing around \(bestViewingTime) (radiant: \(shower.constellation)).",
                            trigger: .calendar(comps)
                        )
                    )
                }
            }
        }

        if preferences.clearSkyAlerts, let forecast {
            let goodNights = forecast.daily
                .filter { $0.score >= preferences.minClearSkyScore && ($0.ratingTier == .good || $0.ratingTier == .excellent) }
                .prefix(3)

            for (index, night) in goodNights.enumerated() {
                let reminderDate = calendar.date(bySettingHour: 16, minute: 0, second: 0, of: night.nightDate) ?? night.nightDate
                guard reminderDate > now.addingTimeInterval(60) else { continue }
                let comps = calendar.dateComponents([.timeZone, .year, .month, .day, .hour, .minute], from: reminderDate)
                planned.append(
                    PlannedNotification(
                        identifier: "clearsky.\(index)",
                        title: "Clear Sky Window · \(location.name)",
                        body: "Night score \(night.score) (\(night.ratingTier.rawValue)) · \(night.cloudCoverPercent.safeRoundedInt())% clouds · Moon \(night.moonIlluminationPercent)%.",
                        trigger: .calendar(comps)
                    )
                )
            }
        }

        if preferences.auroraAlerts, let spaceWeather = forecast?.spaceWeather {
            if let eval = Self.evaluateAuroraAlert(
                spaceWeather: spaceWeather,
                hourly: forecast?.hourly ?? [],
                location: location,
                now: now
            ) {
                let fireDate = eval.isWithinNextHour
                    ? now.addingTimeInterval(15)
                    : max(now.addingTimeInterval(15), eval.eventTime.addingTimeInterval(-3600))
                let interval = max(10, fireDate.timeIntervalSince(now))
                planned.append(
                    PlannedNotification(
                        identifier: "aurora.upcoming",
                        title: String(format: "Aurora %@ · Kp %.1f Near %@", eval.tier.label, eval.kp, location.name),
                        body: eval.formattedNotificationBody(location: location),
                        trigger: .timeInterval(interval)
                    )
                )
            }
        }

        return planned
    }
}
