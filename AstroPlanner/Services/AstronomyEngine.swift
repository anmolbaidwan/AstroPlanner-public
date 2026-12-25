import Foundation

/// Pure-Swift, offline astronomical calculation engine based on Jean Meeus'
/// *Astronomical Algorithms*. Supports twilight stages, lunar phase & separation,
/// Keplerian planetary ephemerides, and equatorial-to-horizontal coordinate transforms.
nonisolated enum AstronomyEngine {
    static let synodicMonthDays = 29.530588853

    // MARK: - Time & Sidereal Angles

    static func julianDate(from date: Date) -> Double {
        date.timeIntervalSince1970 / 86400.0 + 2440587.5
    }

    static func greenwichMeanSiderealTimeDegrees(for date: Date) -> Double {
        let jd = julianDate(from: date)
        let d = jd - 2451545.0
        let t = d / 36525.0
        let gmst = 280.46061837
            + 360.98564736629 * d
            + 0.000387933 * t * t
            - (t * t * t) / 38710000.0
        return normalizeDegrees(gmst)
    }

    static func localSiderealTimeDegrees(for date: Date, longitudeDegrees: Double) -> Double {
        normalizeDegrees(greenwichMeanSiderealTimeDegrees(for: date) + longitudeDegrees)
    }

    // MARK: - Coordinate Conversion

    static func horizontalCoordinate(
        for equatorial: EquatorialCoordinate,
        at date: Date,
        latitudeDegrees: Double,
        longitudeDegrees: Double
    ) -> HorizontalCoordinate {
        let lstDeg = localSiderealTimeDegrees(for: date, longitudeDegrees: longitudeDegrees)
        let raDeg = equatorial.rightAscensionHours * 15.0
        let hourAngleRad = degToRad(normalizeDegrees(lstDeg - raDeg))
        let latRad = degToRad(latitudeDegrees)
        let decRad = degToRad(equatorial.declinationDegrees)

        let sinAlt = sin(decRad) * sin(latRad) + cos(decRad) * cos(latRad) * cos(hourAngleRad)
        let altRad = asin(clamp(sinAlt, min: -1.0, max: 1.0))

        let y = -sin(hourAngleRad) * cos(decRad)
        let x = sin(decRad) * cos(latRad) - cos(decRad) * sin(latRad) * cos(hourAngleRad)
        let azRad = atan2(y, x)

        return HorizontalCoordinate(
            altitude: radToDeg(altRad),
            azimuth: normalizeDegrees(radToDeg(azRad))
        )
    }

    static func angularSeparationDegrees(
        between a: EquatorialCoordinate,
        and b: EquatorialCoordinate
    ) -> Double {
        let ra1 = degToRad(a.rightAscensionHours * 15.0)
        let dec1 = degToRad(a.declinationDegrees)
        let ra2 = degToRad(b.rightAscensionHours * 15.0)
        let dec2 = degToRad(b.declinationDegrees)

        let cosSep = sin(dec1) * sin(dec2) + cos(dec1) * cos(dec2) * cos(ra1 - ra2)
        return radToDeg(acos(clamp(cosSep, min: -1.0, max: 1.0)))
    }

    // MARK: - Sun & Twilight

    static func sunEquatorialCoordinate(for date: Date) -> EquatorialCoordinate {
        let jd = julianDate(from: date)
        let n = jd - 2451545.0
        let meanLongitude = normalizeDegrees(280.460 + 0.9856474 * n)
        let meanAnomaly = normalizeDegrees(357.528 + 0.9856003 * n)
        let meanAnomalyRad = degToRad(meanAnomaly)

        let eclipticLongitude = normalizeDegrees(
            meanLongitude + 1.915 * sin(meanAnomalyRad) + 0.020 * sin(2.0 * meanAnomalyRad)
        )
        let obliquity = 23.439 - 0.0000004 * n
        let lonRad = degToRad(eclipticLongitude)
        let oblRad = degToRad(obliquity)

        let raRad = atan2(cos(oblRad) * sin(lonRad), cos(lonRad))
        let decRad = asin(clamp(sin(oblRad) * sin(lonRad), min: -1.0, max: 1.0))

        return EquatorialCoordinate(
            rightAscensionHours: normalizeDegrees(radToDeg(raRad)) / 15.0,
            declinationDegrees: radToDeg(decRad)
        )
    }

    static func sunPosition(
        for date: Date,
        latitudeDegrees: Double,
        longitudeDegrees: Double
    ) -> HorizontalCoordinate {
        let eq = sunEquatorialCoordinate(for: date)
        return horizontalCoordinate(
            for: eq,
            at: date,
            latitudeDegrees: latitudeDegrees,
            longitudeDegrees: longitudeDegrees
        )
    }

    /// Computes the active astronomical night strictly in the location's local timezone (`calendar`).
    ///
    /// Rollover rule:
    /// - If `referenceDate` lies within yesterday evening's dusk through this morning's dawn
    ///   (`dusk <= now < morningDawn`), returns that **in-progress** night (`isInProgress == true`).
    /// - The exact moment `now >= morningDawn` (all morning & daytime hours after dawn),
    ///   immediately rolls forward to today's upcoming evening dusk through tomorrow's morning dawn.
    static func activeAstroNight(
        for referenceDate: Date,
        latitudeDegrees: Double,
        longitudeDegrees: Double,
        calendar: Calendar = .current
    ) -> AstroNightContext {
        let startOfToday = calendar.startOfDay(for: referenceDate)
        let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday)
            ?? startOfToday.addingTimeInterval(-86400)

        let yesterdaySchedule = twilightSchedule(
            forNightStartingOn: startOfYesterday,
            latitudeDegrees: latitudeDegrees,
            longitudeDegrees: longitudeDegrees,
            calendar: calendar
        )
        let yesterdayStart = yesterdaySchedule.activeNightStart
        let yesterdayEnd = yesterdaySchedule.activeNightEnd

        if referenceDate >= yesterdayStart && referenceDate < yesterdayEnd {
            return AstroNightContext(
                eveningDay: startOfYesterday,
                twilight: yesterdaySchedule,
                astroNightStartUTC: yesterdayStart,
                astroNightEndUTC: yesterdayEnd,
                isInProgress: true
            )
        }

        let todaySchedule = twilightSchedule(
            forNightStartingOn: startOfToday,
            latitudeDegrees: latitudeDegrees,
            longitudeDegrees: longitudeDegrees,
            calendar: calendar
        )
        let todayStart = todaySchedule.activeNightStart
        let todayEnd = todaySchedule.activeNightEnd

        if referenceDate >= todayEnd {
            let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday)
                ?? startOfToday.addingTimeInterval(86400)
            let tomorrowSchedule = twilightSchedule(
                forNightStartingOn: startOfTomorrow,
                latitudeDegrees: latitudeDegrees,
                longitudeDegrees: longitudeDegrees,
                calendar: calendar
            )
            let tomorrowStart = tomorrowSchedule.activeNightStart
            let tomorrowEnd = tomorrowSchedule.activeNightEnd
            return AstroNightContext(
                eveningDay: startOfTomorrow,
                twilight: tomorrowSchedule,
                astroNightStartUTC: tomorrowStart,
                astroNightEndUTC: tomorrowEnd,
                isInProgress: referenceDate >= tomorrowStart && referenceDate < tomorrowEnd
            )
        }

        return AstroNightContext(
            eveningDay: startOfToday,
            twilight: todaySchedule,
            astroNightStartUTC: todayStart,
            astroNightEndUTC: todayEnd,
            isInProgress: referenceDate >= todayStart && referenceDate < todayEnd
        )
    }

    static func planningWindow(for referenceDate: Date, calendar: Calendar = .current) -> DateInterval {
        let startOfDay = calendar.startOfDay(for: referenceDate)
        let anchorNoon = calendar.date(byAdding: .hour, value: 12, to: startOfDay) ?? startOfDay
        return DateInterval(start: anchorNoon, duration: 24 * 3600)
    }

    static func twilightSchedule(
        for referenceDate: Date,
        latitudeDegrees: Double,
        longitudeDegrees: Double,
        calendar: Calendar = .current
    ) -> TwilightSchedule {
        activeAstroNight(
            for: referenceDate,
            latitudeDegrees: latitudeDegrees,
            longitudeDegrees: longitudeDegrees,
            calendar: calendar
        ).twilight
    }

    /// Computes twilight milestones for the astronomical night beginning on `eveningDay`
    /// (evening dusk of `eveningDay` through morning dawn of the following day).
    static func twilightSchedule(
        forNightStartingOn eveningDay: Date,
        latitudeDegrees: Double,
        longitudeDegrees: Double,
        calendar: Calendar = .current
    ) -> TwilightSchedule {
        let startOfDay = calendar.startOfDay(for: eveningDay)
        let clockNoon = calendar.date(byAdding: .hour, value: 12, to: startOfDay) ?? startOfDay
        let anchorNoon = solarNoonAnchor(
            near: clockNoon,
            longitudeDegrees: longitudeDegrees,
            timeZone: calendar.timeZone
        )
        let dayWindow = DateInterval(start: anchorNoon, duration: 24 * 3600)
        return twilightSchedule(
            in: dayWindow,
            latitudeDegrees: latitudeDegrees,
            longitudeDegrees: longitudeDegrees
        )
    }

    /// When a site's political timezone diverges sharply from its solar longitude (e.g., Russia centroid
    /// in `Europe/Moscow`, Xinjiang in `Asia/Shanghai`, Antarctica, or `"GMT"` ocean coordinates),
    /// centers the 24-hour twilight search window on local solar noon so sunset always precedes sunrise.
    private static func solarNoonAnchor(
        near clockNoon: Date,
        longitudeDegrees: Double,
        timeZone: TimeZone
    ) -> Date {
        guard longitudeDegrees.isFinite else { return clockNoon }
        let normLon = ObservingLocation.normalizeLongitude(longitudeDegrees)
        let tzOffsetHours = Double(timeZone.secondsFromGMT(for: clockNoon)) / 3600.0
        let solarOffsetHours = normLon / 15.0
        var shiftHours = (tzOffsetHours - solarOffsetHours).truncatingRemainder(dividingBy: 24.0)
        if shiftHours > 12.0 { shiftHours -= 24.0 }
        if shiftHours < -12.0 { shiftHours += 24.0 }
        guard abs(shiftHours) > 1.5 else { return clockNoon }
        return clockNoon.addingTimeInterval(shiftHours * 3600.0)
    }

    private static func twilightSchedule(
        in dayWindow: DateInterval,
        latitudeDegrees: Double,
        longitudeDegrees: Double
    ) -> TwilightSchedule {
        let safeLat = latitudeDegrees.isFinite ? clamp(latitudeDegrees, min: -90.0, max: 90.0) : 0.0
        let safeLon = ObservingLocation.normalizeLongitude(longitudeDegrees)
        let altAt: (Date) -> Double = {
            sunPosition(for: $0, latitudeDegrees: safeLat, longitudeDegrees: safeLon).altitude
        }

        let sunset = findCrossing(in: dayWindow, threshold: -0.833, rising: false, altitudeAt: altAt)
        let civilDusk = findCrossing(in: dayWindow, threshold: -6.0, rising: false, altitudeAt: altAt)
        let nauticalDusk = findCrossing(in: dayWindow, threshold: -12.0, rising: false, altitudeAt: altAt)
        let astronomicalDusk = findCrossing(in: dayWindow, threshold: -18.0, rising: false, altitudeAt: altAt)
        let astronomicalDawn = findCrossing(in: dayWindow, threshold: -18.0, rising: true, altitudeAt: altAt)
        let nauticalDawn = findCrossing(in: dayWindow, threshold: -12.0, rising: true, altitudeAt: altAt)
        let civilDawn = findCrossing(in: dayWindow, threshold: -6.0, rising: true, altitudeAt: altAt)
        let sunrise = findCrossing(in: dayWindow, threshold: -0.833, rising: true, altitudeAt: altAt)

        let defaultStart = dayWindow.start.addingTimeInterval(6 * 3600)
        let defaultEnd = dayWindow.end.addingTimeInterval(-6 * 3600)
        let windowStart = sunset ?? defaultStart
        let candidateEnd: Date = {
            if let sunrise, sunrise > windowStart {
                return sunrise
            }
            if defaultEnd > windowStart {
                return defaultEnd
            }
            if dayWindow.end > windowStart {
                return dayWindow.end
            }
            return windowStart.addingTimeInterval(12 * 3600)
        }()
        let windowEnd = max(windowStart, candidateEnd)

        // Handle polar winter where the Sun remains continuously below -18° or -12° without crossing.
        let midpointSunAlt = altAt(dayWindow.start.addingTimeInterval(12 * 3600))
        let isPolarAstro = astronomicalDusk == nil && astronomicalDawn == nil && midpointSunAlt < -18.0
        let isPolarNautical = nauticalDusk == nil && nauticalDawn == nil && midpointSunAlt < -12.0

        return TwilightSchedule(
            sunset: sunset,
            civilDusk: civilDusk,
            nauticalDusk: nauticalDusk,
            astronomicalDusk: astronomicalDusk,
            astronomicalDawn: astronomicalDawn,
            nauticalDawn: nauticalDawn,
            civilDawn: civilDawn,
            sunrise: sunrise,
            nightWindow: DateInterval(start: windowStart, end: windowEnd),
            isPolarAstronomicalNight: isPolarAstro,
            isPolarNauticalNight: isPolarNautical
        )
    }

    // MARK: - Moon

    static func moonEquatorialCoordinate(for date: Date) -> EquatorialCoordinate {
        let jd = julianDate(from: date)
        let d = jd - 2451545.0
        let t = d / 36525.0

        let meanLon = normalizeDegrees(218.3164477 + 481267.88123421 * t)
        let meanElong = normalizeDegrees(297.8501921 + 445267.1114034 * t)
        let sunAnomaly = normalizeDegrees(357.5291092 + 35999.0502909 * t)
        let moonAnomaly = normalizeDegrees(134.9633964 + 477198.8675055 * t)
        let argLat = normalizeDegrees(93.2720950 + 483202.0175233 * t)

        let dRad = degToRad(meanElong)
        let mRad = degToRad(sunAnomaly)
        let mpRad = degToRad(moonAnomaly)
        let fRad = degToRad(argLat)

        let lonPert = 6.288774 * sin(mpRad)
            + 1.274027 * sin(2 * dRad - mpRad)
            + 0.658314 * sin(2 * dRad)
            + 0.213618 * sin(2 * mpRad)
            - 0.185116 * sin(mRad)
            - 0.114332 * sin(2 * fRad)
            + 0.058793 * sin(2 * dRad - 2 * mpRad)
            + 0.057066 * sin(2 * dRad - mRad - mpRad)
            + 0.053322 * sin(2 * dRad + mpRad)
            + 0.045758 * sin(2 * dRad - mRad)

        let latPert = 5.128122 * sin(fRad)
            + 0.280602 * sin(mpRad + fRad)
            + 0.277693 * sin(mpRad - fRad)
            + 0.173237 * sin(2 * dRad - fRad)
            + 0.055413 * sin(2 * dRad - mpRad + fRad)
            + 0.046271 * sin(2 * dRad - mpRad - fRad)

        let eclLonRad = degToRad(normalizeDegrees(meanLon + lonPert))
        let eclLatRad = degToRad(latPert)
        let oblRad = degToRad(23.439291 - 0.0130042 * t)

        let sinDec = sin(eclLatRad) * cos(oblRad) + cos(eclLatRad) * sin(oblRad) * sin(eclLonRad)
        let decRad = asin(clamp(sinDec, min: -1.0, max: 1.0))

        let y = sin(eclLonRad) * cos(oblRad) - tan(eclLatRad) * sin(oblRad)
        let x = cos(eclLonRad)
        let raRad = atan2(y, x)

        return EquatorialCoordinate(
            rightAscensionHours: normalizeDegrees(radToDeg(raRad)) / 15.0,
            declinationDegrees: radToDeg(decRad)
        )
    }

    static func moonPosition(
        for date: Date,
        latitudeDegrees: Double,
        longitudeDegrees: Double
    ) -> HorizontalCoordinate {
        horizontalCoordinate(
            for: moonEquatorialCoordinate(for: date),
            at: date,
            latitudeDegrees: latitudeDegrees,
            longitudeDegrees: longitudeDegrees
        )
    }

    static func moonInfo(
        for referenceDate: Date,
        latitudeDegrees: Double,
        longitudeDegrees: Double,
        twilight: TwilightSchedule? = nil,
        calendar: Calendar = .current
    ) -> MoonInfo {
        let moonEq = moonEquatorialCoordinate(for: referenceDate)
        let sunEq = sunEquatorialCoordinate(for: referenceDate)
        let currentPos = horizontalCoordinate(
            for: moonEq,
            at: referenceDate,
            latitudeDegrees: latitudeDegrees,
            longitudeDegrees: longitudeDegrees
        )

        let elongationDeg = angularSeparationDegrees(between: moonEq, and: sunEq)
        let illumination = clamp((1.0 - cos(degToRad(elongationDeg))) / 2.0, min: 0.0, max: 1.0)

        let jd = julianDate(from: referenceDate)
        let daysSinceEpoch = jd - 2451550.1
        var age = daysSinceEpoch.truncatingRemainder(dividingBy: synodicMonthDays)
        if age < 0 { age += synodicMonthDays }

        let (phaseName, symbol) = phaseDescription(forAgeDays: age)

        let window: DateInterval
        if let twilight {
            let midpoint = twilight.nightWindow.start.addingTimeInterval(twilight.nightWindow.duration / 2.0)
            window = DateInterval(start: midpoint.addingTimeInterval(-12 * 3600), duration: 24 * 3600)
        } else {
            let activeNight = activeAstroNight(
                for: referenceDate,
                latitudeDegrees: latitudeDegrees,
                longitudeDegrees: longitudeDegrees,
                calendar: calendar
            )
            window = planningWindow(for: activeNight.eveningDay, calendar: calendar)
        }
        let moonrise = findCrossing(
            in: window,
            threshold: 0.13,
            rising: true,
            altitudeAt: { moonPosition(for: $0, latitudeDegrees: latitudeDegrees, longitudeDegrees: longitudeDegrees).altitude }
        )
        let moonset = findCrossing(
            in: window,
            threshold: 0.13,
            rising: false,
            altitudeAt: { moonPosition(for: $0, latitudeDegrees: latitudeDegrees, longitudeDegrees: longitudeDegrees).altitude }
        )

        return MoonInfo(
            illumination: illumination,
            ageDays: age,
            phaseName: phaseName,
            systemImage: symbol,
            coordinate: moonEq,
            currentPosition: currentPos,
            moonrise: moonrise,
            moonset: moonset
        )
    }

    // MARK: - Planetary Ephemeris (Low-Precision Keplerian, offline)

    private struct OrbitalElements {
        let semiMajorAxisAU: Double
        let eccentricity: Double
        let inclinationDeg: Double
        let ascendingNodeDeg: Double
        let perihelionLongDeg: Double
        let meanLongJ2000Deg: Double
        let meanMotionDegPerDay: Double
        let equatorialRadiusArcsecAt1AU: Double
    }

    private static let planetElements: [String: OrbitalElements] = [
        "earth": OrbitalElements(
            semiMajorAxisAU: 1.000000, eccentricity: 0.016710, inclinationDeg: 0.00005,
            ascendingNodeDeg: -11.26064, perihelionLongDeg: 102.94719, meanLongJ2000Deg: 100.46435,
            meanMotionDegPerDay: 0.9856091, equatorialRadiusArcsecAt1AU: 0
        ),
        "mercury": OrbitalElements(
            semiMajorAxisAU: 0.387099, eccentricity: 0.205636, inclinationDeg: 7.00498,
            ascendingNodeDeg: 48.33077, perihelionLongDeg: 77.45780, meanLongJ2000Deg: 252.25032,
            meanMotionDegPerDay: 4.0923344, equatorialRadiusArcsecAt1AU: 3.36
        ),
        "venus": OrbitalElements(
            semiMajorAxisAU: 0.723332, eccentricity: 0.006773, inclinationDeg: 3.39471,
            ascendingNodeDeg: 76.68069, perihelionLongDeg: 131.53298, meanLongJ2000Deg: 181.97973,
            meanMotionDegPerDay: 1.6021303, equatorialRadiusArcsecAt1AU: 8.41
        ),
        "mars": OrbitalElements(
            semiMajorAxisAU: 1.523662, eccentricity: 0.093412, inclinationDeg: 1.85061,
            ascendingNodeDeg: 49.57854, perihelionLongDeg: 336.04084, meanLongJ2000Deg: 355.45332,
            meanMotionDegPerDay: 0.5240330, equatorialRadiusArcsecAt1AU: 4.68
        ),
        "jupiter": OrbitalElements(
            semiMajorAxisAU: 5.203363, eccentricity: 0.048393, inclinationDeg: 1.30530,
            ascendingNodeDeg: 100.55615, perihelionLongDeg: 14.75385, meanLongJ2000Deg: 34.40438,
            meanMotionDegPerDay: 0.0830912, equatorialRadiusArcsecAt1AU: 98.44
        ),
        "saturn": OrbitalElements(
            semiMajorAxisAU: 9.537070, eccentricity: 0.054151, inclinationDeg: 2.48446,
            ascendingNodeDeg: 113.71504, perihelionLongDeg: 92.43194, meanLongJ2000Deg: 49.94432,
            meanMotionDegPerDay: 0.0334597, equatorialRadiusArcsecAt1AU: 82.73
        )
    ]

    /// Computes approximate geocentric equatorial coordinate and angular diameter (arcmin)
    /// for major planets using J2000 mean Keplerian orbital elements (~0.2°–0.5° accuracy).
    static func planetEphemeris(
        planetKey: String,
        for date: Date
    ) -> (coordinate: EquatorialCoordinate, diameterArcmin: Double)? {
        guard let body = planetElements[planetKey.lowercased()],
              let earth = planetElements["earth"] else {
            return nil
        }

        let d = julianDate(from: date) - 2451545.0
        let bodyXYZ = heliocentricEclipticXYZ(elements: body, daysSinceJ2000: d)
        let earthXYZ = heliocentricEclipticXYZ(elements: earth, daysSinceJ2000: d)

        let xg = bodyXYZ.x - earthXYZ.x
        let yg = bodyXYZ.y - earthXYZ.y
        let zg = bodyXYZ.z - earthXYZ.z
        let distAU = sqrt(xg * xg + yg * yg + zg * zg)

        let oblRad = degToRad(23.439291 - 0.000000356 * d)
        let xeq = xg
        let yeq = yg * cos(oblRad) - zg * sin(oblRad)
        let zeq = yg * sin(oblRad) + zg * cos(oblRad)

        let raDeg = normalizeDegrees(radToDeg(atan2(yeq, xeq)))
        let decDeg = radToDeg(atan2(zeq, sqrt(xeq * xeq + yeq * yeq)))
        let diameterArcsec = (2.0 * body.equatorialRadiusArcsecAt1AU) / max(distAU, 0.05)

        return (
            EquatorialCoordinate(rightAscensionHours: raDeg / 15.0, declinationDegrees: decDeg),
            diameterArcsec / 60.0
        )
    }

    private static func heliocentricEclipticXYZ(
        elements e: OrbitalElements,
        daysSinceJ2000 d: Double
    ) -> (x: Double, y: Double, z: Double) {
        let meanLong = normalizeDegrees(e.meanLongJ2000Deg + e.meanMotionDegPerDay * d)
        let mRad = degToRad(normalizeDegrees(meanLong - e.perihelionLongDeg))
        // Solve Kepler's equation E - e*sin(E) = M via Newton iterations
        var eccentricAnomaly = mRad
        for _ in 0..<5 {
            eccentricAnomaly -= (eccentricAnomaly - e.eccentricity * sin(eccentricAnomaly) - mRad)
                / (1.0 - e.eccentricity * cos(eccentricAnomaly))
        }

        let xOrb = e.semiMajorAxisAU * (cos(eccentricAnomaly) - e.eccentricity)
        let yOrb = e.semiMajorAxisAU * sqrt(1.0 - e.eccentricity * e.eccentricity) * sin(eccentricAnomaly)
        let r = sqrt(xOrb * xOrb + yOrb * yOrb)
        let trueAnomaly = atan2(yOrb, xOrb)

        let w = degToRad(e.perihelionLongDeg - e.ascendingNodeDeg)
        let omega = degToRad(e.ascendingNodeDeg)
        let inc = degToRad(e.inclinationDeg)
        let u = trueAnomaly + w

        let x = r * (cos(omega) * cos(u) - sin(omega) * sin(u) * cos(inc))
        let y = r * (sin(omega) * cos(u) + cos(omega) * sin(u) * cos(inc))
        let z = r * (sin(u) * sin(inc))
        return (x, y, z)
    }

    // MARK: - Altitude Curves

    static func altitudeSamples(
        for equatorial: EquatorialCoordinate,
        in window: DateInterval,
        latitudeDegrees: Double,
        longitudeDegrees: Double,
        stepMinutes: Int = 15
    ) -> [AltitudeSample] {
        var samples: [AltitudeSample] = []
        let step = TimeInterval(stepMinutes * 60)
        var current = window.start
        while current <= window.end {
            let pos = horizontalCoordinate(
                for: equatorial,
                at: current,
                latitudeDegrees: latitudeDegrees,
                longitudeDegrees: longitudeDegrees
            )
            samples.append(AltitudeSample(date: current, altitude: pos.altitude, azimuth: pos.azimuth))
            current = current.addingTimeInterval(step)
        }
        return samples
    }

    static func sunAltitudeSamples(
        in window: DateInterval,
        latitudeDegrees: Double,
        longitudeDegrees: Double,
        stepMinutes: Int = 20
    ) -> [AltitudeSample] {
        var samples: [AltitudeSample] = []
        let step = TimeInterval(stepMinutes * 60)
        var current = window.start
        while current <= window.end {
            let pos = sunPosition(for: current, latitudeDegrees: latitudeDegrees, longitudeDegrees: longitudeDegrees)
            samples.append(AltitudeSample(date: current, altitude: pos.altitude, azimuth: pos.azimuth))
            current = current.addingTimeInterval(step)
        }
        return samples
    }

    static func moonAltitudeSamples(
        in window: DateInterval,
        latitudeDegrees: Double,
        longitudeDegrees: Double,
        stepMinutes: Int = 20
    ) -> [AltitudeSample] {
        var samples: [AltitudeSample] = []
        let step = TimeInterval(stepMinutes * 60)
        var current = window.start
        while current <= window.end {
            let pos = moonPosition(for: current, latitudeDegrees: latitudeDegrees, longitudeDegrees: longitudeDegrees)
            samples.append(AltitudeSample(date: current, altitude: pos.altitude, azimuth: pos.azimuth))
            current = current.addingTimeInterval(step)
        }
        return samples
    }

    static func moonlessDarkHours(
        twilight: TwilightSchedule,
        latitudeDegrees: Double,
        longitudeDegrees: Double
    ) -> Double {
        guard let darkWindow = twilight.effectiveImagingWindow else { return 0 }
        let stepMinutes = 10.0
        let step = stepMinutes * 60.0
        var darkSeconds = 0.0
        var current = darkWindow.start
        while current < darkWindow.end {
            let moonAlt = moonPosition(
                for: current.addingTimeInterval(step / 2.0),
                latitudeDegrees: latitudeDegrees,
                longitudeDegrees: longitudeDegrees
            ).altitude
            if moonAlt < 0 {
                darkSeconds += min(step, darkWindow.end.timeIntervalSince(current))
            }
            current = current.addingTimeInterval(step)
        }
        return darkSeconds / 3600.0
    }

    // MARK: - Helpers

    private static func phaseDescription(forAgeDays age: Double) -> (String, String) {
        switch age {
        case 0..<1.84566: ("New Moon", "moonphase.new.moon")
        case 1.84566..<5.53699: ("Waxing Crescent", "moonphase.waxing.crescent")
        case 5.53699..<9.22831: ("First Quarter", "moonphase.first.quarter")
        case 9.22831..<12.91963: ("Waxing Gibbous", "moonphase.waxing.gibbous")
        case 12.91963..<16.61096: ("Full Moon", "moonphase.full.moon")
        case 16.61096..<20.30228: ("Waning Gibbous", "moonphase.waning.gibbous")
        case 20.30228..<23.99361: ("Last Quarter", "moonphase.last.quarter")
        case 23.99361..<27.68493: ("Waning Crescent", "moonphase.waning.crescent")
        default: ("New Moon", "moonphase.new.moon")
        }
    }

    private static func findCrossing(
        in window: DateInterval,
        threshold: Double,
        rising: Bool,
        stepSeconds: TimeInterval = 300,
        altitudeAt: (Date) -> Double
    ) -> Date? {
        var prevDate = window.start
        var prevAlt = altitudeAt(prevDate) - threshold
        var date = prevDate.addingTimeInterval(stepSeconds)

        while date <= window.end {
            let alt = altitudeAt(date) - threshold
            let crossed = rising ? (prevAlt <= 0 && alt > 0) : (prevAlt >= 0 && alt < 0)
            if crossed {
                let denominator = alt - prevAlt
                let fraction = abs(denominator) > 1e-9 ? (-prevAlt / denominator) : 0.5
                return prevDate.addingTimeInterval(clamp(fraction, min: 0, max: 1) * stepSeconds)
            }
            prevDate = date
            prevAlt = alt
            date = date.addingTimeInterval(stepSeconds)
        }
        return nil
    }

    static func normalizeDegrees(_ degrees: Double) -> Double {
        let mod = degrees.truncatingRemainder(dividingBy: 360.0)
        return mod < 0 ? mod + 360.0 : mod
    }

    static func degToRad(_ degrees: Double) -> Double {
        degrees * .pi / 180.0
    }

    static func radToDeg(_ radians: Double) -> Double {
        radians * 180.0 / .pi
    }

    private static func clamp(_ value: Double, min minVal: Double, max maxVal: Double) -> Double {
        Swift.max(minVal, Swift.min(maxVal, value))
    }
}
