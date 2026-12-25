import CoreLocation
import CoreMotion
import Foundation
import MapKit
import Testing
import UIKit
@testable import AstroPlanner

struct AstronomyEngineTests {
    @Test func julianDateMatchesJ2000Epoch() {
        let components = DateComponents(
            calendar: Calendar(identifier: .gregorian),
            timeZone: TimeZone(secondsFromGMT: 0),
            year: 2000, month: 1, day: 1, hour: 12, minute: 0, second: 0
        )
        let j2000 = components.date!
        #expect(abs(AstronomyEngine.julianDate(from: j2000) - 2451545.0) < 1e-6)
    }

    @Test func polarisAltitudeMatchesLatitude() {
        let polaris = EquatorialCoordinate(rightAscensionHours: 2.530, declinationDegrees: 89.264)
        let lat = 35.1983
        let pos = AstronomyEngine.horizontalCoordinate(
            for: polaris,
            at: Date(timeIntervalSince1970: 1_766_361_600),
            latitudeDegrees: lat,
            longitudeDegrees: -111.6513
        )
        #expect(abs(pos.altitude - lat) < 1.2)
    }

    @Test func angularSeparationIdenticalAndOpposite() {
        let a = EquatorialCoordinate(rightAscensionHours: 5.5, declinationDegrees: 0)
        let b = EquatorialCoordinate(rightAscensionHours: 17.5, declinationDegrees: 0)
        #expect(AstronomyEngine.angularSeparationDegrees(between: a, and: a) < 1e-5)
        #expect(abs(AstronomyEngine.angularSeparationDegrees(between: a, and: b) - 180.0) < 1e-4)
    }

    @Test func twilightOrderForMidLatitudeWinterNight() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Phoenix")!
        let ref = cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 18))!

        let schedule = AstronomyEngine.twilightSchedule(
            for: ref,
            latitudeDegrees: 35.1983,
            longitudeDegrees: -111.6513,
            calendar: cal
        )

        #expect(schedule.sunset != nil)
        #expect(schedule.civilDusk != nil)
        #expect(schedule.nauticalDusk != nil)
        #expect(schedule.astronomicalDusk != nil)
        #expect(schedule.astronomicalDawn != nil)
        #expect(schedule.sunrise != nil)
        #expect(schedule.usesNauticalFallback == false)

        if let s = schedule.sunset, let c = schedule.civilDusk, let n = schedule.nauticalDusk,
           let ad = schedule.astronomicalDusk, let dawn = schedule.astronomicalDawn, let r = schedule.sunrise {
            #expect(s < c && c < n && n < ad && ad < dawn && dawn < r)
        }
    }

    @Test func highLatitudeSummerFallsBackToNauticalTwilight() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/London")!
        // Edinburgh (55.95°N) near June 21: Sun reaches ~-10.6° to -11°; at 53.5°N (Manchester)
        // on June 21 Sun reaches ~-13.1° (below -12° nautical, never below -18° astronomical!)
        let solstice = cal.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 21))!
        let schedule = AstronomyEngine.twilightSchedule(
            for: solstice,
            latitudeDegrees: 53.5,
            longitudeDegrees: -2.2,
            calendar: cal
        )

        #expect(schedule.astronomicalNight == nil)
        #expect(schedule.nauticalNight != nil)
        #expect(schedule.usesNauticalFallback == true)
        #expect(schedule.effectiveImagingWindow != nil)
        #expect(schedule.darknessThresholdDegrees == -12.0)
    }

    @Test func planetEphemerisComputesValidCoordinates() {
        let date = Date(timeIntervalSince1970: 1_766_361_600)
        for key in ["venus", "mars", "jupiter", "saturn"] {
            let result = AstronomyEngine.planetEphemeris(planetKey: key, for: date)
            #expect(result != nil)
            if let ephem = result {
                #expect(ephem.coordinate.rightAscensionHours >= 0 && ephem.coordinate.rightAscensionHours < 24)
                #expect(ephem.coordinate.declinationDegrees >= -90 && ephem.coordinate.declinationDegrees <= 90)
                #expect(ephem.diameterArcmin > 0.05 && ephem.diameterArcmin < 1.5)
            }
        }
    }
}

struct NightScorerTests {
    @Test func clearCalmNightReturnsExcellentTier() {
        let start = Date(timeIntervalSince1970: 1_766_360_000)
        let twilight = TwilightSchedule(
            sunset: start,
            civilDusk: start.addingTimeInterval(1800),
            nauticalDusk: start.addingTimeInterval(3600),
            astronomicalDusk: start.addingTimeInterval(5400),
            astronomicalDawn: start.addingTimeInterval(5400 + 8 * 3600),
            nauticalDawn: start.addingTimeInterval(7200 + 8 * 3600),
            civilDawn: start.addingTimeInterval(9000 + 8 * 3600),
            sunrise: start.addingTimeInterval(10800 + 8 * 3600),
            nightWindow: DateInterval(start: start, duration: 10800 + 8 * 3600)
        )
        let moon = MoonInfo(
            illumination: 0.03,
            ageDays: 0.5,
            phaseName: "New Moon",
            systemImage: "moonphase.new.moon",
            coordinate: EquatorialCoordinate(rightAscensionHours: 18, declinationDegrees: -23),
            currentPosition: HorizontalCoordinate(altitude: -40, azimuth: 270),
            moonrise: nil,
            moonset: nil
        )
        let hourly = (0..<12).map { i in
            HourlyWeatherPoint(
                date: start.addingTimeInterval(Double(i) * 3600),
                cloudCoverTotal: 5, cloudCoverLow: 0, cloudCoverMid: 2, cloudCoverHigh: 5,
                temperatureC: 4, relativeHumidity: 40, dewPointC: -4,
                windSpeedKph: 6, windGustsKph: 10, visibilityMeters: 25000,
                precipitationProbability: 0, seeingIndex: 5, transparencyIndex: 5
            )
        }
        let forecast = WeatherForecast(
            fetchedAt: start, sourceName: "Test", elevationMeters: 2000,
            hourly: hourly, spaceWeather: nil, sevenTimerAvailable: true
        )
        let summary = NightScorer.evaluate(twilight: twilight, moon: moon, weather: forecast, moonlessDarkHours: 8.0)
        #expect(summary.score >= 85)
        #expect(summary.ratingTier == .excellent)
        #expect(summary.bestWindow != nil)
        #expect(summary.peakTime != nil)
    }

    @Test func overcastWindyNightReturnsTerribleTier() {
        let start = Date(timeIntervalSince1970: 1_766_360_000)
        let twilight = TwilightSchedule(
            sunset: start,
            civilDusk: start.addingTimeInterval(1800),
            nauticalDusk: start.addingTimeInterval(3600),
            astronomicalDusk: start.addingTimeInterval(5400),
            astronomicalDawn: start.addingTimeInterval(5400 + 8 * 3600),
            nauticalDawn: start.addingTimeInterval(7200 + 8 * 3600),
            civilDawn: start.addingTimeInterval(9000 + 8 * 3600),
            sunrise: start.addingTimeInterval(10800 + 8 * 3600),
            nightWindow: DateInterval(start: start, duration: 10800 + 8 * 3600)
        )
        let moon = MoonInfo(
            illumination: 0.99,
            ageDays: 14.8,
            phaseName: "Full Moon",
            systemImage: "moonphase.full.moon",
            coordinate: EquatorialCoordinate(rightAscensionHours: 6, declinationDegrees: 22),
            currentPosition: HorizontalCoordinate(altitude: 55, azimuth: 180),
            moonrise: nil,
            moonset: nil
        )
        let hourly = (0..<12).map { i in
            HourlyWeatherPoint(
                date: start.addingTimeInterval(Double(i) * 3600),
                cloudCoverTotal: 92, cloudCoverLow: 80, cloudCoverMid: 85, cloudCoverHigh: 60,
                temperatureC: 9, relativeHumidity: 95, dewPointC: 8.2,
                windSpeedKph: 32, windGustsKph: 48, visibilityMeters: 6000,
                precipitationProbability: 70, seeingIndex: 1, transparencyIndex: 1
            )
        }
        let forecast = WeatherForecast(
            fetchedAt: start, sourceName: "Test", elevationMeters: 200,
            hourly: hourly, spaceWeather: nil, sevenTimerAvailable: true
        )
        let summary = NightScorer.evaluate(twilight: twilight, moon: moon, weather: forecast, moonlessDarkHours: 0.0)
        #expect(summary.score <= 25)
        #expect(summary.ratingTier == .terrible || summary.ratingTier == .poor)
        #expect(hourly[0].hasDewWarning)
    }

    @Test func daylightAndSunriseHoursAreNeverPickedAsPeakOrBestWindow() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Phoenix")!
        let ref = cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 19))!
        let lat = 35.1983
        let lon = -111.6513

        let twilight = AstronomyEngine.twilightSchedule(
            for: ref,
            latitudeDegrees: lat,
            longitudeDegrees: lon,
            calendar: cal
        )
        guard let astroDark = twilight.astronomicalNight else {
            Issue.record("Expected astronomical darkness for Flagstaff winter night")
            return
        }

        // Build 24 hourly points spanning afternoon, astro night, and following bright morning (9 AM–2 PM).
        // Make daylight crystal clear (0% clouds) and astro dark moderately cloudy (35% clouds)
        // so any bug that allows daylight hours would wrongly pick 9 AM!
        let baseStart = cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 15))!
        let hourly = (0..<24).map { offset -> HourlyWeatherPoint in
            let dt = baseStart.addingTimeInterval(Double(offset) * 3600)
            let isDark = astroDark.contains(dt)
            return HourlyWeatherPoint(
                date: dt,
                cloudCoverTotal: isDark ? 35 : 0,
                cloudCoverLow: isDark ? 10 : 0,
                cloudCoverMid: isDark ? 15 : 0,
                cloudCoverHigh: isDark ? 20 : 0,
                temperatureC: 4, relativeHumidity: 45, dewPointC: -4,
                windSpeedKph: 8, windGustsKph: 12, visibilityMeters: 24000,
                precipitationProbability: 0, seeingIndex: 5, transparencyIndex: 5
            )
        }

        let moon = AstronomyEngine.moonInfo(for: ref, latitudeDegrees: lat, longitudeDegrees: lon)
        let forecast = WeatherForecast(
            fetchedAt: ref, sourceName: "Test", elevationMeters: 2100,
            hourly: hourly, spaceWeather: nil, sevenTimerAvailable: true
        )

        let summary = NightScorer.evaluate(
            twilight: twilight,
            moon: moon,
            weather: forecast,
            moonlessDarkHours: 6.0,
            latitudeDegrees: lat,
            longitudeDegrees: lon
        )

        #expect(summary.peakTime != nil)
        if let peak = summary.peakTime {
            #expect(astroDark.contains(peak), "Peak time must lie strictly within Astronomical Darkness")
            let sunAlt = AstronomyEngine.sunPosition(for: peak, latitudeDegrees: lat, longitudeDegrees: lon).altitude
            #expect(sunAlt < -18.0)
        }
        if let best = summary.bestWindow {
            #expect(best.start >= astroDark.start && best.end <= astroDark.end)
        }
    }

    @Test func heroScoreMatchesDailyNightForecastAcrossScenarios() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Phoenix")!
        let flagstaff = CLLocationCoordinate2D(latitude: 35.1983, longitude: -111.6513)

        struct Scenario {
            let name: String
            let coord: CLLocationCoordinate2D
            let timeZoneID: String
            let refDateComponents: DateComponents
            let hasSevenTimer: Bool
            let precipChance: Double
            let dewPointOffset: Double
            let windBase: Double
            let windSpike: Double
        }

        let scenarios: [Scenario] = [
            Scenario(
                name: "Clear with 7Timer!",
                coord: flagstaff,
                timeZoneID: "America/Phoenix",
                refDateComponents: DateComponents(year: 2026, month: 12, day: 21, hour: 10),
                hasSevenTimer: true,
                precipChance: 0,
                dewPointOffset: -6,
                windBase: 6,
                windSpike: 6
            ),
            Scenario(
                name: "No 7Timer! fallback",
                coord: flagstaff,
                timeZoneID: "America/Phoenix",
                refDateComponents: DateComponents(year: 2026, month: 12, day: 21, hour: 10),
                hasSevenTimer: false,
                precipChance: 0,
                dewPointOffset: -6,
                windBase: 5,
                windSpike: 5
            ),
            Scenario(
                name: "Gusty wind + rain risk + dew risk",
                coord: flagstaff,
                timeZoneID: "America/Phoenix",
                refDateComponents: DateComponents(year: 2026, month: 12, day: 21, hour: 11),
                hasSevenTimer: true,
                precipChance: 55,
                dewPointOffset: -1.0,
                windBase: 9,
                windSpike: 28
            ),
            Scenario(
                name: "Partial-moon night evaluated from daytime",
                coord: flagstaff,
                timeZoneID: "America/Phoenix",
                refDateComponents: DateComponents(year: 2026, month: 12, day: 16, hour: 9),
                hasSevenTimer: true,
                precipChance: 0,
                dewPointOffset: -5,
                windBase: 8,
                windSpike: 14
            ),
            Scenario(
                name: "High-latitude nautical fallback",
                coord: CLLocationCoordinate2D(latitude: 53.5, longitude: -2.2),
                timeZoneID: "Europe/London",
                refDateComponents: DateComponents(year: 2026, month: 6, day: 21, hour: 14),
                hasSevenTimer: false,
                precipChance: 10,
                dewPointOffset: -4,
                windBase: 10,
                windSpike: 16
            )
        ]

        for scenario in scenarios {
            var scenarioCal = Calendar(identifier: .gregorian)
            scenarioCal.timeZone = TimeZone(identifier: scenario.timeZoneID)!
            let ref = scenarioCal.date(from: scenario.refDateComponents)!
            let startHourly = scenarioCal.startOfDay(for: ref)

            let hourly = (0..<48).map { offset -> HourlyWeatherPoint in
                let dt = startHourly.addingTimeInterval(Double(offset) * 3600)
                let wind = offset % 5 == 0 ? scenario.windSpike : scenario.windBase
                return HourlyWeatherPoint(
                    date: dt,
                    cloudCoverTotal: 15,
                    cloudCoverLow: 8,
                    cloudCoverMid: 12,
                    cloudCoverHigh: 15,
                    temperatureC: 6,
                    relativeHumidity: 55,
                    dewPointC: 6 + scenario.dewPointOffset,
                    windSpeedKph: wind,
                    windGustsKph: wind + 6,
                    visibilityMeters: 20_000,
                    precipitationProbability: scenario.precipChance,
                    seeingIndex: scenario.hasSevenTimer ? (offset % 2 == 0 ? 5 : 3) : nil,
                    transparencyIndex: scenario.hasSevenTimer ? (offset % 3 == 0 ? 4 : 2) : nil
                )
            }

            let activeNight = AstronomyEngine.activeAstroNight(
                for: ref,
                latitudeDegrees: scenario.coord.latitude,
                longitudeDegrees: scenario.coord.longitude,
                calendar: scenarioCal
            )
            let moonNow = AstronomyEngine.moonInfo(
                for: ref,
                latitudeDegrees: scenario.coord.latitude,
                longitudeDegrees: scenario.coord.longitude,
                twilight: activeNight.twilight,
                calendar: scenarioCal
            )
            let moonlessHours = AstronomyEngine.moonlessDarkHours(
                twilight: activeNight.twilight,
                latitudeDegrees: scenario.coord.latitude,
                longitudeDegrees: scenario.coord.longitude
            )
            let daily = CombinedAstroWeatherService.buildDailyNights(
                from: hourly,
                coordinate: scenario.coord,
                maxDays: 2,
                referenceDate: ref,
                calendar: scenarioCal
            )
            let forecast = WeatherForecast(
                fetchedAt: ref,
                sourceName: "Test",
                elevationMeters: 1000,
                hourly: hourly,
                daily: daily,
                spaceWeather: nil,
                sevenTimerAvailable: scenario.hasSevenTimer
            )
            let hero = NightScorer.evaluate(
                twilight: activeNight.twilight,
                moon: moonNow,
                weather: forecast,
                moonlessDarkHours: moonlessHours,
                latitudeDegrees: scenario.coord.latitude,
                longitudeDegrees: scenario.coord.longitude
            )

            #expect(!daily.isEmpty, "Expected daily night for \(scenario.name)")
            if let tonight = daily.first {
                #expect(
                    hero.score == tonight.score,
                    "Mismatch for \(scenario.name): hero=\(hero.score), daily=\(tonight.score)"
                )
                #expect(abs(hero.averageWindKph - tonight.avgWindKph) < 1e-9)
                #expect(hero.usesNauticalFallback == tonight.usesNauticalFallback)
            }
            if scenario.precipChance >= 35 {
                #expect(hero.rationale.localizedCaseInsensitiveContains("rain risk"))
            }
        }
    }

    @Test func nightlyScoreEqualsExactMeanOfDarkHourScoresAndRespectsPeakBounds() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Phoenix")!
        let coord = CLLocationCoordinate2D(latitude: 35.1983, longitude: -111.6513)
        let ref = cal.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 12))!
        let startHourly = cal.startOfDay(for: ref)

        let hourly = (0..<48).map { offset -> HourlyWeatherPoint in
            let dt = startHourly.addingTimeInterval(Double(offset) * 3600)
            let clouds = Double((offset * 17) % 90)
            return HourlyWeatherPoint(
                date: dt,
                cloudCoverTotal: clouds,
                cloudCoverLow: clouds * 0.4,
                cloudCoverMid: clouds * 0.5,
                cloudCoverHigh: clouds * 0.6,
                temperatureC: 5,
                relativeHumidity: 50,
                dewPointC: offset % 4 == 0 ? 4.0 : -3.0,
                windSpeedKph: Double(5 + (offset % 5) * 4),
                windGustsKph: Double(10 + (offset % 5) * 5),
                visibilityMeters: 20_000,
                precipitationProbability: offset % 6 == 0 ? 45 : 0,
                seeingIndex: offset % 2 == 0 ? 4 : 3,
                transparencyIndex: 4
            )
        }

        let activeNight = AstronomyEngine.activeAstroNight(
            for: ref,
            latitudeDegrees: coord.latitude,
            longitudeDegrees: coord.longitude,
            calendar: cal
        )
        let moon = AstronomyEngine.moonInfo(
            for: ref,
            latitudeDegrees: coord.latitude,
            longitudeDegrees: coord.longitude,
            twilight: activeNight.twilight,
            calendar: cal
        )
        let moonless = AstronomyEngine.moonlessDarkHours(
            twilight: activeNight.twilight,
            latitudeDegrees: coord.latitude,
            longitudeDegrees: coord.longitude
        )
        let forecast = WeatherForecast(
            fetchedAt: ref,
            sourceName: "Test",
            elevationMeters: 2100,
            hourly: hourly,
            spaceWeather: nil,
            sevenTimerAvailable: true
        )
        let hero = NightScorer.evaluate(
            twilight: activeNight.twilight,
            moon: moon,
            weather: forecast,
            moonlessDarkHours: moonless,
            latitudeDegrees: coord.latitude,
            longitudeDegrees: coord.longitude
        )

        let darkPoints = NightScorer.darkWindowPoints(
            from: hourly,
            twilight: activeNight.twilight,
            latitudeDegrees: coord.latitude,
            longitudeDegrees: coord.longitude
        )
        let midpointIllum = NightScorer.darkWindowMoonIllumination(
            for: activeNight.twilight,
            fallback: moon.illumination
        )
        let darkScores = darkPoints.map { pt in
            NightScorer.scoreHour(
                pt,
                twilight: activeNight.twilight,
                moonIllumination: midpointIllum,
                latitudeDegrees: coord.latitude,
                longitudeDegrees: coord.longitude
            )
        }
        #expect(!darkScores.isEmpty)
        let expectedMean = Int((Double(darkScores.reduce(0, +)) / Double(darkScores.count)).rounded())
        #expect(hero.score == expectedMean)
        #expect(hero.peakScore == darkScores.max())
        if let minScore = darkScores.min(), let peakScore = hero.peakScore {
            #expect(hero.score >= minScore && hero.score <= peakScore)
        }
    }

    @Test func clearMoonlessHoursOutscoreClearMoonlitHours() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Phoenix")!
        let coord = CLLocationCoordinate2D(latitude: 35.1983, longitude: -111.6513)
        // First-quarter moon night: moon is up in early evening and sets mid-night
        let ref = cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 12))!
        let startHourly = cal.startOfDay(for: ref)

        let activeNight = AstronomyEngine.activeAstroNight(
            for: ref,
            latitudeDegrees: coord.latitude,
            longitudeDegrees: coord.longitude,
            calendar: cal
        )
        let baseDates = (0..<48).map { startHourly.addingTimeInterval(Double($0) * 3600) }
        guard let win = activeNight.twilight.effectiveImagingWindow else {
            Issue.record("Expected astronomical darkness window")
            return
        }
        let darkDates = baseDates.filter { $0 >= win.start && $0 <= win.end }
        let moonUpDark = darkDates.filter {
            AstronomyEngine.moonPosition(for: $0, latitudeDegrees: coord.latitude, longitudeDegrees: coord.longitude).altitude > 0
        }
        let moonDownDark = darkDates.filter {
            AstronomyEngine.moonPosition(for: $0, latitudeDegrees: coord.latitude, longitudeDegrees: coord.longitude).altitude <= 0
        }
        // Pair an EQUAL number of moon-up and moon-down dark hours so the only difference is timing
        let pairCount = min(moonUpDark.count, moonDownDark.count)
        #expect(pairCount >= 2)
        let pairedDates = Array(moonUpDark.prefix(pairCount)) + Array(moonDownDark.prefix(pairCount))
        let moonUpSet = Set(moonUpDark.prefix(pairCount))

        func makePoints(clearWhenMoonUp: Bool) -> [HourlyWeatherPoint] {
            pairedDates.map { dt in
                let isMoonUp = moonUpSet.contains(dt)
                let clouds: Double = (isMoonUp == clearWhenMoonUp) ? 5 : 85
                return HourlyWeatherPoint(
                    date: dt,
                    cloudCoverTotal: clouds,
                    cloudCoverLow: clouds * 0.5,
                    cloudCoverMid: clouds * 0.4,
                    cloudCoverHigh: clouds * 0.3,
                    temperatureC: 4,
                    relativeHumidity: 45,
                    dewPointC: -4,
                    windSpeedKph: 6,
                    windGustsKph: 10,
                    visibilityMeters: 24_000,
                    precipitationProbability: 0,
                    seeingIndex: 4,
                    transparencyIndex: 4
                )
            }
        }

        let illum = NightScorer.darkWindowMoonIllumination(for: activeNight.twilight, fallback: 0.5)
        let clearMoonless = NightScorer.scoreDarkWindow(
            points: makePoints(clearWhenMoonUp: false),
            twilight: activeNight.twilight,
            moonIllumination: illum,
            latitudeDegrees: coord.latitude,
            longitudeDegrees: coord.longitude
        )
        let clearMoonlit = NightScorer.scoreDarkWindow(
            points: makePoints(clearWhenMoonUp: true),
            twilight: activeNight.twilight,
            moonIllumination: illum,
            latitudeDegrees: coord.latitude,
            longitudeDegrees: coord.longitude
        )
        #expect(clearMoonless.totalScore > clearMoonlit.totalScore)
    }

    @Test func isolatedStormHourDoesNotPoisonClearNight() {
        let start = Date(timeIntervalSince1970: 1_766_360_000)
        let twilight = TwilightSchedule(
            sunset: start,
            civilDusk: start.addingTimeInterval(1800),
            nauticalDusk: start.addingTimeInterval(3600),
            astronomicalDusk: start.addingTimeInterval(5400),
            astronomicalDawn: start.addingTimeInterval(5400 + 7 * 3600),
            nauticalDawn: start.addingTimeInterval(7200 + 7 * 3600),
            civilDawn: start.addingTimeInterval(9000 + 7 * 3600),
            sunrise: start.addingTimeInterval(10800 + 7 * 3600),
            nightWindow: DateInterval(start: start, duration: 10800 + 7 * 3600)
        )
        // 8 dark-window ticks: 7 pristine clear hours + 1 rainy/humid/overcast hour
        let darkStart = start.addingTimeInterval(5400)
        let hourly = (0..<8).map { i -> HourlyWeatherPoint in
            let isStorm = (i == 0)
            return HourlyWeatherPoint(
                date: darkStart.addingTimeInterval(Double(i) * 3600),
                cloudCoverTotal: isStorm ? 95 : 5,
                cloudCoverLow: isStorm ? 85 : 0,
                cloudCoverMid: isStorm ? 80 : 0,
                cloudCoverHigh: isStorm ? 70 : 5,
                temperatureC: 5,
                relativeHumidity: isStorm ? 95 : 40,
                dewPointC: isStorm ? 4.5 : -5,
                windSpeedKph: isStorm ? 28 : 6,
                windGustsKph: isStorm ? 40 : 10,
                visibilityMeters: isStorm ? 8_000 : 24_000,
                precipitationProbability: isStorm ? 80 : 0,
                seeingIndex: isStorm ? 1 : 5,
                transparencyIndex: isStorm ? 1 : 5
            )
        }
        let breakdown = NightScorer.scoreDarkWindow(
            points: hourly,
            twilight: twilight,
            moonIllumination: 0.05,
            isMoonAboveHorizonFallback: false
        )
        // 7 hours ~97 + 1 storm hour ~0 => ~85 (still Excellent), never crushed by maxPrecip/minDew
        #expect(breakdown.totalScore >= 80)
        #expect(breakdown.tier == .excellent)
    }

    @Test func splitClearNightOutscoresUniformCloudyNightWithSmoothCeiling() {
        let start = Date(timeIntervalSince1970: 1_766_360_000)
        let twilight = TwilightSchedule(
            sunset: start,
            civilDusk: start.addingTimeInterval(1800),
            nauticalDusk: start.addingTimeInterval(3600),
            astronomicalDusk: start.addingTimeInterval(5400),
            astronomicalDawn: start.addingTimeInterval(5400 + 7 * 3600),
            nauticalDawn: start.addingTimeInterval(7200 + 7 * 3600),
            civilDawn: start.addingTimeInterval(9000 + 7 * 3600),
            sunrise: start.addingTimeInterval(10800 + 7 * 3600),
            nightWindow: DateInterval(start: start, duration: 10800 + 7 * 3600)
        )
        let darkStart = start.addingTimeInterval(5400)
        let makePoint: (Int, Double) -> HourlyWeatherPoint = { i, clouds in
            HourlyWeatherPoint(
                date: darkStart.addingTimeInterval(Double(i) * 3600),
                cloudCoverTotal: clouds,
                cloudCoverLow: clouds * 0.4,
                cloudCoverMid: clouds * 0.5,
                cloudCoverHigh: clouds * 0.6,
                temperatureC: 5,
                relativeHumidity: 45,
                dewPointC: -4,
                windSpeedKph: 6,
                windGustsKph: 10,
                visibilityMeters: 24_000,
                precipitationProbability: 0,
                seeingIndex: clouds >= 80 ? 1 : 5,
                transparencyIndex: clouds >= 80 ? 2 : 5
            )
        }

        let splitPoints = (0..<8).map { makePoint($0, $0 < 4 ? 5 : 95) }
        let hazyPoints = (0..<8).map { makePoint($0, 55) }

        let splitBreakdown = NightScorer.scoreDarkWindow(
            points: splitPoints,
            twilight: twilight,
            moonIllumination: 0.0,
            isMoonAboveHorizonFallback: false
        )
        let hazyBreakdown = NightScorer.scoreDarkWindow(
            points: hazyPoints,
            twilight: twilight,
            moonIllumination: 0.0,
            isMoonAboveHorizonFallback: false
        )
        #expect(splitBreakdown.totalScore > hazyBreakdown.totalScore)

        // Verify smooth cloud curve: no >6-point cliff around 60% or 80%
        let s59 = NightScorer.scoreHour(makePoint(0, 59), moonIllumination: 0, isMoonAboveHorizon: false, solarPhase: .astronomical)
        let s62 = NightScorer.scoreHour(makePoint(0, 62), moonIllumination: 0, isMoonAboveHorizon: false, solarPhase: .astronomical)
        let s79 = NightScorer.scoreHour(makePoint(0, 79), moonIllumination: 0, isMoonAboveHorizon: false, solarPhase: .astronomical)
        let s82 = NightScorer.scoreHour(makePoint(0, 82), moonIllumination: 0, isMoonAboveHorizon: false, solarPhase: .astronomical)
        #expect(abs(s59 - s62) <= 6)
        #expect(abs(s79 - s82) <= 6)
        #expect(s59 >= s62 && s62 >= s79 && s79 >= s82)
    }

    @Test func shortHighLatitudeNauticalFallbackScoresMidpointAsNautical() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/London")!
        let lat = 53.5
        let lon = -2.2
        let solstice = cal.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 18))!
        let realTwilight = AstronomyEngine.twilightSchedule(
            for: solstice,
            latitudeDegrees: lat,
            longitudeDegrees: lon,
            calendar: cal
        )
        guard let realWindow = realTwilight.effectiveImagingWindow else {
            Issue.record("Expected nautical fallback window at 53.5°N on summer solstice")
            return
        }
        // Construct a very short (30-min) nautical-only window centered at real solar midnight
        // so an hourly tick 10 min after dawn is outside -12° but within the 1h midpoint fallback.
        let midpoint = realWindow.start.addingTimeInterval(realWindow.duration / 2.0)
        let twilight = TwilightSchedule(
            sunset: realTwilight.sunset,
            civilDusk: realTwilight.civilDusk,
            nauticalDusk: midpoint.addingTimeInterval(-900),
            astronomicalDusk: nil,
            astronomicalDawn: nil,
            nauticalDawn: midpoint.addingTimeInterval(900),
            civilDawn: realTwilight.civilDawn,
            sunrise: realTwilight.sunrise,
            nightWindow: realTwilight.nightWindow
        )
        #expect(twilight.usesNauticalFallback)

        let outsideTick = HourlyWeatherPoint(
            date: midpoint.addingTimeInterval(1500), // 25 min from midpoint, 10 min past nauticalDawn
            cloudCoverTotal: 5,
            cloudCoverLow: 0,
            cloudCoverMid: 0,
            cloudCoverHigh: 5,
            temperatureC: 10,
            relativeHumidity: 50,
            dewPointC: 2,
            windSpeedKph: 6,
            windGustsKph: 10,
            visibilityMeters: 24_000,
            precipitationProbability: 0,
            seeingIndex: 5,
            transparencyIndex: 5
        )
        let pts = NightScorer.darkWindowPoints(
            from: [outsideTick],
            twilight: twilight,
            latitudeDegrees: lat,
            longitudeDegrees: lon
        )
        #expect(pts.count == 1)
        let breakdown = NightScorer.scoreDarkWindow(
            points: pts,
            twilight: twilight,
            moonIllumination: 0.0,
            latitudeDegrees: lat,
            longitudeDegrees: lon
        )
        let expectedNautical = NightScorer.scoreHour(
            outsideTick,
            moonIllumination: 0.0,
            isMoonAboveHorizon: AstronomyEngine.moonPosition(for: outsideTick.date, latitudeDegrees: lat, longitudeDegrees: lon).altitude > 0,
            solarPhase: .nautical,
            allowsNauticalFallback: true
        )
        #expect(breakdown.totalScore == expectedNautical)
        #expect(breakdown.totalScore > 70) // Confirms it was NOT crushed to civil ceiling (18)
    }
}

struct RigAndCatalogTests {
    @Test func seestarS50ProModesAndFramingFit() {
        var rig = RigProfile.seestarS50Pro
        #expect(rig.apertureMm == 50)
        #expect(rig.focalLengthMm == 260)
        #expect(abs(rig.fieldOfViewWidthDegrees - 2.8) < 0.05)

        let m42 = rig.evaluateFraming(targetWidthArcmin: 85, targetHeightArcmin: 60)
        #expect(m42.fit == .fitsFrame)

        let m31 = rig.evaluateFraming(targetWidthArcmin: 178, targetHeightArcmin: 63)
        #expect(m31.fit == .mosaic)

        let jup = rig.evaluateFraming(targetWidthArcmin: 0.7, targetHeightArcmin: 0.7)
        #expect(jup.fit == .tooSmall)

        rig.activeOpticsMode = .wideAngle
        #expect(abs(rig.fieldOfViewWidthDegrees - 63.0) < 0.05)
        let mw = rig.evaluateFraming(targetWidthArcmin: 1800, targetHeightArcmin: 900)
        #expect(mw.fit == .wideField)
    }

    @Test func catalogLoadsFullOpenNGCOfflineAndBuildsShowcaseReports() {
        let targets = TargetCatalog.allTargets
        #expect(targets.count > 10_000, "Expected full bundled OpenNGC catalog (>10,000 objects)")
        let ids = targets.map(\.id)
        #expect(Set(ids).count == ids.count)

        let ngc7000Hits = TargetCatalog.search("NGC 7000", limit: 10)
        #expect(!ngc7000Hits.isEmpty)

        let now = Date(timeIntervalSince1970: 1_766_361_600)
        let loc = ObservingLocation.presets[0]
        let twilight = AstronomyEngine.twilightSchedule(for: now, latitudeDegrees: loc.latitude, longitudeDegrees: loc.longitude)
        let moon = AstronomyEngine.moonInfo(for: now, latitudeDegrees: loc.latitude, longitudeDegrees: loc.longitude)
        let reports = TargetCatalog.buildReports(
            referenceDate: now,
            location: loc,
            twilight: twilight,
            moon: moon,
            rig: .seestarS50Pro
        )
        #expect(reports.count == TargetCatalog.showcaseTargets.count)
        #expect(reports.first!.score >= reports.last!.score)
    }

    @Test func filterAutoRecommenderMatchesTargetPhysicsAndMoon() {
        let m42 = TargetCatalog.search("M42", limit: 5).first(where: { $0.catalogID == "M42" })
        let m31 = TargetCatalog.search("M31", limit: 5).first(where: { $0.catalogID == "M31" })
        #expect(m42 != nil)
        #expect(m31 != nil)

        if let m42 {
            let m42BrightMoon = FilterRecommendation.recommend(
                for: m42,
                moonIllumination: 0.85,
                moonSeparationDegrees: 35.0
            )
            #expect(m42BrightMoon.choice == .dualBand)
            #expect(m42BrightMoon.isMoonDriven == true)
        }

        if let m31 {
            let m31DarkMoon = FilterRecommendation.recommend(
                for: m31,
                moonIllumination: 0.10,
                moonSeparationDegrees: 110.0
            )
            #expect(m31DarkMoon.choice == .uvIrCut)

            let m31BrightMoon = FilterRecommendation.recommend(
                for: m31,
                moonIllumination: 0.90,
                moonSeparationDegrees: 40.0
            )
            // Galaxies are broadband continuum emitters — should still recommend UV/IR-Cut, not narrowband
            #expect(m31BrightMoon.choice == .uvIrCut)
        }
    }

    @Test func sevenTimerScaleNormalization() {
        #expect(SevenTimerService.normalizeSevenTimerScale(1) == 5)
        #expect(SevenTimerService.normalizeSevenTimerScale(4) == 4)
        #expect(SevenTimerService.normalizeSevenTimerScale(5) == 3)
        #expect(SevenTimerService.normalizeSevenTimerScale(6) == 2)
        #expect(SevenTimerService.normalizeSevenTimerScale(8) == 1)
    }
}

@MainActor
struct ExtendedFeaturesTests {
    @Test func dailyNightsBuildsFourteenNightsWithPeakSeeing() async throws {
        let mock = MockWeatherService(profile: .clearNight)
        let loc = ObservingLocation.presets[0]
        let forecast = try await mock.fetchForecast(for: loc.coordinate)
        #expect(forecast.daily.count == 14)
        #expect(forecast.daily.first?.peakSeeingIndex != nil)
        #expect(forecast.daily.last?.peakSeeingIndex != nil)
    }

    @Test func spaceWeatherAuroraStatusAndSolarWindBzParsing() {
        let observedJSON = """
        [["time_tag","Kp","a_running","station_count"],["2026-12-21 18:00:00","5.33","56","8"]]
        """.data(using: .utf8)!
        let parsedKp = SpaceWeatherService.parseObservedKp(from: observedJSON)
        #expect(parsedKp == 5.33)

        let magJSON = """
        [
          {"time_tag":"2026-12-21T17:58:00","bt":8.1,"bz_gsm":1.4},
          {"time_tag":"2026-12-21T17:59:00","bt":9.4,"bz_gsm":-6.8}
        ]
        """.data(using: .utf8)!
        let mag = SpaceWeatherService.parseSolarWindMag(from: magJSON)
        #expect(mag != nil)
        #expect(abs((mag?.bzGsm ?? 0) - (-6.8)) < 0.01)
        #expect(abs((mag?.bt ?? 0) - 9.4) < 0.01)

        let stormSnapshot = SpaceWeatherSnapshot(
            fetchedAt: Date(),
            kpIndex: 5.33,
            sourceName: "NOAA SWPC",
            forecast: [],
            imfBzNt: -6.8,
            imfBtNt: 9.4
        )
        #expect(stormSnapshot.globalStatus == .g1Minor)
        #expect(stormSnapshot.isSouthwardBz == true)
        #expect(stormSnapshot.isStronglySouthwardBz == true)

        let activeSnapshot = SpaceWeatherSnapshot(
            fetchedAt: Date(),
            kpIndex: 4.3,
            sourceName: "NOAA SWPC",
            forecast: []
        )
        #expect(activeSnapshot.globalStatus == .active)

        let unsettledSnapshot = SpaceWeatherSnapshot(
            fetchedAt: Date(),
            kpIndex: 3.7,
            sourceName: "NOAA SWPC",
            forecast: []
        )
        #expect(unsettledSnapshot.globalStatus == .unsettled)

        let quietSnapshot = SpaceWeatherSnapshot(
            fetchedAt: Date(),
            kpIndex: 1.7,
            sourceName: "NOAA SWPC",
            forecast: []
        )
        #expect(quietSnapshot.globalStatus == .quiet)
    }

    @Test func meteorShowerFeaturedBannerWindow() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let aug10 = cal.date(from: DateComponents(year: 2026, month: 8, day: 10, hour: 12))!
        let featured = MeteorShowerCatalog.featuredShowers(from: aug10, withinDays: 7, calendar: cal)
        #expect(featured.contains(where: { $0.id == "perseids" }))
    }

    @Test func meteorShowerVisibilityYearBoundaryAndPeakStatuses() {
        let mst = TimeZone(identifier: "America/Phoenix")!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = mst
        let lat = 35.1983
        let lon = -111.6513

        func local(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
            cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
        }

        let ursids = MeteorShowerCatalog.allShowers.first(where: { $0.id == "ursids" })!
        let quadrantids = MeteorShowerCatalog.allShowers.first(where: { $0.id == "quadrantids" })!

        // 1. Quiet gap (Feb 15): NO shower should appear.
        let feb15 = local(2027, 2, 15, 10)
        #expect(MeteorShowerCatalog.featuredShowers(from: feb15, withinDays: 7, latitudeDegrees: lat, longitudeDegrees: lon, calendar: cal).isEmpty)

        // 2. Quadrantids 7-day lead-in before Dec 28, 2026 (starts Dec 21 00:00 local).
        let dec20Late = local(2026, 12, 20, 23, 59)
        let dec21Start = local(2026, 12, 21, 0, 0)
        #expect(!quadrantids.isVisibleInBanner(at: dec20Late, leadInDays: 7, latitudeDegrees: lat, longitudeDegrees: lon, calendar: cal))
        #expect(quadrantids.isVisibleInBanner(at: dec21Start, leadInDays: 7, latitudeDegrees: lat, longitudeDegrees: lon, calendar: cal))

        // 3. Dec 23 morning after Ursids peak (Dec 22): ONLY Ursids shows while it is still active.
        //    Quadrantids must NOT appear until after Ursids ends (morning dawn Dec 27).
        let dec23Morning = local(2026, 12, 23, 10, 32)
        let dec23Featured = MeteorShowerCatalog.featuredShowers(from: dec23Morning, withinDays: 7, latitudeDegrees: lat, longitudeDegrees: lon, calendar: cal)
        #expect(dec23Featured.count == 1)
        #expect(dec23Featured.first?.id == "ursids")
        #expect(ursids.bannerStatusLabel(from: dec23Morning, latitudeDegrees: lat, longitudeDegrees: lon, calendar: cal) == "Peaked Dec 22")
        #expect(ursids.relevantOccurrence(at: dec23Morning, latitudeDegrees: lat, longitudeDegrees: lon, calendar: cal).activeRangeLabel(timeZone: mst) == "Active Dec 17–26")
        #expect(quadrantids.bannerStatusLabel(from: dec23Morning, latitudeDegrees: lat, longitudeDegrees: lon, calendar: cal) == "Peaks Jan 3")
        #expect(quadrantids.relevantOccurrence(at: dec23Morning, latitudeDegrees: lat, longitudeDegrees: lon, calendar: cal).activeRangeLabel(timeZone: mst) == "Active Dec 28–Jan 12")

        // 3b. Dec 27 morning after Ursids ends: Quadrantids (7 days before Jan 3 peak) now takes over.
        let dec27Morning = local(2026, 12, 27, 9, 0)
        let dec27Featured = MeteorShowerCatalog.featuredShowers(from: dec27Morning, withinDays: 7, latitudeDegrees: lat, longitudeDegrees: lon, calendar: cal)
        #expect(dec27Featured.count == 1)
        #expect(dec27Featured.first?.id == "quadrantids")

        // 3c. Overlapping October showers: Draconids (peaked Oct 8, active through dawn Oct 11)
        //     stays shown until it ends; Orionids takes over on Oct 11 morning.
        let oct9Morning = local(2026, 10, 9, 10, 0)
        let oct11Morning = local(2026, 10, 11, 10, 0)
        #expect(MeteorShowerCatalog.featuredShowers(from: oct9Morning, withinDays: 7, latitudeDegrees: lat, longitudeDegrees: lon, calendar: cal).map(\.id) == ["draconids"])
        #expect(MeteorShowerCatalog.featuredShowers(from: oct11Morning, withinDays: 7, latitudeDegrees: lat, longitudeDegrees: lon, calendar: cal).map(\.id) == ["orionids"])

        // 4. During Ursids peak astro night (evening dusk Dec 22 through pre-dawn Dec 23).
        let dec22Evening = local(2026, 12, 22, 21, 0)
        let dec23PreDawn = local(2026, 12, 23, 3, 0)
        #expect(ursids.bannerStatusLabel(from: dec22Evening, latitudeDegrees: lat, longitudeDegrees: lon, calendar: cal) == "Peaks Tonight")
        #expect(ursids.bannerStatusLabel(from: dec23PreDawn, latitudeDegrees: lat, longitudeDegrees: lon, calendar: cal) == "Peaks Tonight")

        // 5. Quadrantids across year boundary: peak night Jan 3–4, morning after, final night, and removed after dawn Jan 13.
        let jan3Night = local(2027, 1, 3, 23, 0)
        let jan4PreDawn = local(2027, 1, 4, 2, 0)
        let jan4Morning = local(2027, 1, 4, 9, 0)
        let jan12Night = local(2027, 1, 12, 23, 0)
        let jan13Morning = local(2027, 1, 13, 9, 0)
        #expect(quadrantids.bannerStatusLabel(from: jan3Night, latitudeDegrees: lat, longitudeDegrees: lon, calendar: cal) == "Peaks Tonight")
        #expect(quadrantids.bannerStatusLabel(from: jan4PreDawn, latitudeDegrees: lat, longitudeDegrees: lon, calendar: cal) == "Peaks Tonight")
        #expect(quadrantids.bannerStatusLabel(from: jan4Morning, latitudeDegrees: lat, longitudeDegrees: lon, calendar: cal) == "Peaked Jan 3")
        #expect(quadrantids.isVisibleInBanner(at: jan12Night, leadInDays: 7, latitudeDegrees: lat, longitudeDegrees: lon, calendar: cal))
        #expect(!quadrantids.isVisibleInBanner(at: jan13Morning, leadInDays: 7, latitudeDegrees: lat, longitudeDegrees: lon, calendar: cal))
    }

    @Test func rollingHourlyWindowContainsSeventeenSlotsFromCurrentHour() {
        var cal = Calendar(identifier: .gregorian)
        let mst = TimeZone(identifier: "America/Phoenix")!
        cal.timeZone = mst
        let start = cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 0))!
        let hourly = (0..<48).map { offset in
            HourlyWeatherPoint(
                date: start.addingTimeInterval(Double(offset) * 3600),
                cloudCoverTotal: 10,
                cloudCoverLow: 5,
                cloudCoverMid: 5,
                cloudCoverHigh: 0,
                temperatureC: 4,
                relativeHumidity: 45,
                dewPointC: -4,
                windSpeedKph: 6,
                windGustsKph: 10,
                visibilityMeters: 24_000,
                precipitationProbability: 0,
                seeingIndex: 4,
                transparencyIndex: 5
            )
        }
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 9, minute: 32))!
        let window = DashboardViewModel.rollingHourlyPoints(from: hourly, startingAt: now, hoursAhead: 16, calendar: cal)
        #expect(window.count == 17)
        #expect(AstroTimeFormat.hour(window.first!.date, timeZone: mst) == "9 AM")
        #expect(AstroTimeFormat.hour(window.last!.date, timeZone: mst) == "1 AM")
        #expect(!cal.isDate(window.first!.date, inSameDayAs: window.last!.date))
    }

    @Test func skyProjectionCentersLookDirectionAndCullsBehindCamera() {
        let camera = SkyCameraBasis.from(azimuthDeg: 180.0, altitudeDeg: 30.0)
        let viewport = CGSize(width: 400, height: 800)

        let centerPt = SkyProjection.project(
            horizontal: HorizontalCoordinate(altitude: 30.0, azimuth: 180.0),
            camera: camera,
            viewportSize: viewport,
            verticalFovDeg: 60.0
        )
        #expect(centerPt != nil)
        if let pt = centerPt {
            #expect(abs(pt.x - 200) < 1.0)
            #expect(abs(pt.y - 400) < 1.0)
        }

        let behindPt = SkyProjection.project(
            horizontal: HorizontalCoordinate(altitude: -30.0, azimuth: 0.0),
            camera: camera,
            viewportSize: viewport,
            verticalFovDeg: 60.0
        )
        #expect(behindPt == nil)
    }
}

struct AstroTimeFormatTests {
    private static let utc = TimeZone(secondsFromGMT: 0)!

    private func utcDate(year: Int = 2026, month: Int = 12, day: Int = 21, hour: Int, minute: Int = 0) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = Self.utc
        return cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test func strictTwelveHourFormatting() {
        #expect(AstroTimeFormat.time(utcDate(hour: 0, minute: 0), timeZone: Self.utc) == "12:00 AM")
        #expect(AstroTimeFormat.time(utcDate(hour: 1, minute: 15), timeZone: Self.utc) == "1:15 AM")
        #expect(AstroTimeFormat.time(utcDate(hour: 12, minute: 0), timeZone: Self.utc) == "12:00 PM")
        #expect(AstroTimeFormat.time(utcDate(hour: 22, minute: 30), timeZone: Self.utc) == "10:30 PM")
    }

    @Test func compactHourAndRangeFormatting() {
        let start = utcDate(hour: 21, minute: 0)
        let midnight = utcDate(day: 22, hour: 0, minute: 0)
        let end = utcDate(day: 22, hour: 1, minute: 15)

        #expect(AstroTimeFormat.hour(start, timeZone: Self.utc) == "9 PM")
        #expect(AstroTimeFormat.hour(midnight, timeZone: Self.utc) == "12 AM")
        #expect(AstroTimeFormat.timeRange(utcDate(hour: 22, minute: 30), end, timeZone: Self.utc) == "10:30 PM – 1:15 AM")
    }

    @Test func polarClockReadoutUsesTwelveHourAmPm() {
        #expect(AstroTimeFormat.clockReadout(hours24: 0.0) == "12:00 AM")
        #expect(AstroTimeFormat.clockReadout(hours24: 12.5) == "12:30 PM")
        #expect(AstroTimeFormat.clockReadout(hours24: 22.5) == "10:30 PM")
        #expect(AstroTimeFormat.clockReadout(hours24: 1.25) == "1:15 AM")
        #expect(AstroTimeFormat.clockReadout(hours24: -1.5) == "10:30 PM")
    }
}

@MainActor
struct SkyCatalogAndNotificationTests {
    @Test func catalogContainsAllOneHundredTenMessierObjects() {
        let targets = TargetCatalog.allTargets
        let idSet = Set(targets.map(\.id))

        for number in 1...110 {
            #expect(idSet.contains("m\(number)"), "Missing Messier object M\(number)")
        }
        #expect(targets.count > 10_000)
        #expect(targets.contains(where: { $0.category == .planet && $0.planetKey == "saturn" }))
    }

    @Test func hygStarCatalogLoadsFifteenThousandStarsAndConstellations() {
        let stars = SkyCatalog.stars
        #expect(stars.count > 10_000)
        #expect(stars.contains(where: { $0.name == "Sirius" && $0.magnitude < -1.0 }))
        #expect(stars.contains(where: { $0.name == "Polaris" && $0.decDeg > 89.0 }))
        #expect(stars.contains(where: { $0.magnitude >= 6.5 && $0.magnitude <= 7.0 }))
        #expect(SkyCatalog.constellationSegments.count >= 300)
        #expect(SkyCatalog.constellationLabels.count >= 45)
    }

    @Test func equatorialTransformMatchesHorizontalCoordinate() {
        let date = Date(timeIntervalSince1970: 1_766_361_600)
        let lat = 45.0
        let lon = -111.6513
        let transform = SkyEquatorialTransform(date: date, latitudeDegrees: lat, longitudeDegrees: lon)

        let testCoords = [
            EquatorialCoordinate(rightAscensionHours: 5.9195, declinationDegrees: 7.4071),
            EquatorialCoordinate(rightAscensionHours: 18.6156, declinationDegrees: 38.7837),
            EquatorialCoordinate(rightAscensionHours: 6.7525, declinationDegrees: -16.7161),
            EquatorialCoordinate(rightAscensionHours: 2.5303, declinationDegrees: 89.2641)
        ]

        for coord in testCoords {
            let eqVec = SkyProjection.equatorialUnitVector(
                raHours: coord.rightAscensionHours,
                decDeg: coord.declinationDegrees
            )
            let fastNWU = transform.toWorldNWU(eqVec)
            let horiz = AstronomyEngine.horizontalCoordinate(
                for: coord,
                at: date,
                latitudeDegrees: lat,
                longitudeDegrees: lon
            )
            let refNWU = SkyProjection.worldVector(altitudeDeg: horiz.altitude, azimuthDeg: horiz.azimuth)

            #expect(abs(fastNWU.x - refNWU.x) < 1e-6)
            #expect(abs(fastNWU.y - refNWU.y) < 1e-6)
            #expect(abs(fastNWU.z - refNWU.z) < 1e-6)
        }
    }

    @Test func auroraAlertEvaluatorEnforcesDarknessKpCloudsAndBuiltInBzWithFailSafe() {
        // 2025-12-22 06:00:00 UTC -> ~10:25 PM local solar time in Glacier, MT (deep astronomical darkness)
        let nightNow = Date(timeIntervalSince1970: 1_766_383_200)
        // 2025-12-22 19:00:00 UTC -> ~11:25 AM local solar time in Glacier, MT (broad daylight)
        let dayNow = Date(timeIntervalSince1970: 1_766_430_000)

        let northernLoc = ObservingLocation(
            id: "test-north",
            name: "Glacier, MT",
            latitude: 48.5,
            longitude: -113.8,
            elevationMeters: 1500,
            bortleClass: 2,
            isCurrentLocation: false
        )
        let southernLoc = ObservingLocation(
            id: "test-south",
            name: "Miami, FL",
            latitude: 25.8,
            longitude: -80.2,
            elevationMeters: 5,
            bortleClass: 8,
            isCurrentLocation: false
        )
        let southwardKp = SpaceWeatherSnapshot(
            fetchedAt: nightNow,
            kpIndex: 5.2,
            sourceName: "NOAA SWPC",
            forecast: [KpForecastPoint(time: nightNow.addingTimeInterval(1800), kp: 5.5, status: "predicted")],
            imfBzNt: -6.2,
            imfBzRollingAvgNt: -6.2,
            imfBtNt: 8.5,
            imfObservedAt: nightNow.addingTimeInterval(-120)
        )
        let weakBzKp = SpaceWeatherSnapshot(
            fetchedAt: nightNow,
            kpIndex: 5.2,
            sourceName: "NOAA SWPC",
            forecast: [KpForecastPoint(time: nightNow.addingTimeInterval(1800), kp: 5.5, status: "predicted")],
            imfBzNt: -3.5,
            imfBzRollingAvgNt: -3.5,
            imfBtNt: 6.0,
            imfObservedAt: nightNow.addingTimeInterval(-120)
        )
        let unavailableBzKp = SpaceWeatherSnapshot(
            fetchedAt: nightNow,
            kpIndex: 5.4,
            sourceName: "NOAA SWPC",
            forecast: [],
            imfBzNt: nil,
            imfBzRollingAvgNt: nil,
            imfBtNt: nil,
            imfObservedAt: nil
        )
        let staleBzKp = SpaceWeatherSnapshot(
            fetchedAt: nightNow,
            kpIndex: 5.4,
            sourceName: "NOAA SWPC",
            forecast: [],
            imfBzNt: 2.0,
            imfBzRollingAvgNt: 2.0,
            imfBtNt: 5.0,
            imfObservedAt: nightNow.addingTimeInterval(-60 * 60) // 60 min old (> 45 min stale threshold)
        )
        let majorStormNorthwardBz = SpaceWeatherSnapshot(
            fetchedAt: nightNow,
            kpIndex: 7.3,
            sourceName: "NOAA SWPC",
            forecast: [],
            imfBzNt: 1.5,
            imfBzRollingAvgNt: 1.5,
            imfBtNt: 14.0,
            imfObservedAt: nightNow.addingTimeInterval(-120)
        )
        let clearNightHour = [
            HourlyWeatherPoint(
                date: nightNow,
                cloudCoverTotal: 15, cloudCoverLow: 5, cloudCoverMid: 5, cloudCoverHigh: 10,
                temperatureC: 2, relativeHumidity: 50, dewPointC: -5,
                windSpeedKph: 8, windGustsKph: 12, visibilityMeters: 20000,
                precipitationProbability: 0, seeingIndex: 4, transparencyIndex: 4
            )
        ]
        let clearDayHour = [
            HourlyWeatherPoint(
                date: dayNow,
                cloudCoverTotal: 10, cloudCoverLow: 0, cloudCoverMid: 5, cloudCoverHigh: 10,
                temperatureC: 5, relativeHumidity: 45, dewPointC: -4,
                windSpeedKph: 8, windGustsKph: 12, visibilityMeters: 20000,
                precipitationProbability: 0, seeingIndex: 4, transparencyIndex: 4
            )
        ]
        let cloudyAbove70Hour = [
            HourlyWeatherPoint(
                date: nightNow,
                cloudCoverTotal: 78, cloudCoverLow: 70, cloudCoverMid: 65, cloudCoverHigh: 50,
                temperatureC: 2, relativeHumidity: 90, dewPointC: 1,
                windSpeedKph: 15, windGustsKph: 25, visibilityMeters: 6000,
                precipitationProbability: 40, seeingIndex: 2, transparencyIndex: 2
            )
        ]

        // 1. Dark night + auto dipole threshold reached (Glacier, MT ~55° mag -> ~Kp 4.7 horizon) + clear sky + sustained southward rolling Bz <= -5.0 nT -> triggers
        let hit = NotificationService.evaluateAuroraAlert(
            spaceWeather: southwardKp,
            hourly: clearNightHour,
            location: northernLoc,
            now: nightNow
        )
        #expect(hit != nil)
        #expect(hit?.isWithinNextHour == true)
        #expect((hit?.kp ?? 0) >= 5.0)
        #expect((hit?.tier ?? .unlikely) >= .possible)
        #expect(hit?.bzStatus == NotificationService.BzStatus.sustainedSouthward(-6.2))
        if let hit {
            let body = hit.formattedNotificationBody(location: northernLoc)
            #expect(body.contains("Bz −6.2 nT southward"))
            #expect(body.contains("Clear skies"))
            #expect(body.contains("northern horizon"))
        }

        // 2. Daytime (sunAlt >= -12°) suppresses aurora alert even with strong Kp + southward Bz
        let daySuppressed = NotificationService.evaluateAuroraAlert(
            spaceWeather: SpaceWeatherSnapshot(
                fetchedAt: dayNow,
                kpIndex: 6.0,
                sourceName: "NOAA SWPC",
                forecast: [],
                imfBzNt: -8.0,
                imfBzRollingAvgNt: -8.0,
                imfBtNt: 10.0,
                imfObservedAt: dayNow.addingTimeInterval(-60)
            ),
            hourly: clearDayHour,
            location: northernLoc,
            now: dayNow
        )
        #expect(daySuppressed == nil)

        // 3. Built-in Bz gate: Bz > -5.0 nT (-3.5 nT) suppressed for Kp < 7.0
        let weakBzSuppressed = NotificationService.evaluateAuroraAlert(
            spaceWeather: weakBzKp,
            hourly: clearNightHour,
            location: northernLoc,
            now: nightNow
        )
        #expect(weakBzSuppressed == nil)

        // 4. Cloud cover > dynamic cap suppresses aurora alert
        let cloudy = NotificationService.evaluateAuroraAlert(
            spaceWeather: southwardKp,
            hourly: cloudyAbove70Hour,
            location: northernLoc,
            now: nightNow
        )
        #expect(cloudy == nil)

        // 5. Too far south (Miami) for Kp 5.2 -> suppressed automatically by dipole geomagnetic latitude
        let tooSouth = NotificationService.evaluateAuroraAlert(
            spaceWeather: southwardKp,
            hourly: clearNightHour,
            location: southernLoc,
            now: nightNow
        )
        #expect(tooSouth == nil)

        // 6. Fail-safe: unavailable Bz feed allows alert through and notes Bz status
        let unavailableHit = NotificationService.evaluateAuroraAlert(
            spaceWeather: unavailableBzKp,
            hourly: clearNightHour,
            location: northernLoc,
            now: nightNow
        )
        #expect(unavailableHit?.bzStatus == NotificationService.BzStatus.feedUnavailable)
        #expect(unavailableHit?.formattedNotificationBody(location: northernLoc).contains("Bz feed unavailable") == true)

        // 7. Fail-safe: stale (> 45 min) Bz feed allows alert through and notes stale status
        let staleHit = NotificationService.evaluateAuroraAlert(
            spaceWeather: staleBzKp,
            hourly: clearNightHour,
            location: northernLoc,
            now: nightNow
        )
        #expect(staleHit?.bzStatus == NotificationService.BzStatus.feedStale(2.0))
        #expect(staleHit?.formattedNotificationBody(location: northernLoc).contains("Bz feed stale") == true)

        // 8. Fail-safe: Major geomagnetic storm Kp >= 7.0 overrides northward Bz
        let stormHit = NotificationService.evaluateAuroraAlert(
            spaceWeather: majorStormNorthwardBz,
            hourly: clearNightHour,
            location: northernLoc,
            now: nightNow
        )
        #expect(stormHit?.bzStatus == NotificationService.BzStatus.stormOverride(1.5))
        #expect(stormHit?.formattedNotificationBody(location: northernLoc).contains("G3+ storm") == true)
    }

    @Test func solarWindMagParserComputesTwentyMinuteRollingAverageBz() {
        let json = """
        [
          {"time_tag": "2026-12-21T05:30:00Z", "active": true, "bz_gsm": 4.0, "bt": 7.0},
          {"time_tag": "2026-12-21T05:45:00Z", "active": true, "bz_gsm": -6.0, "bt": 9.0},
          {"time_tag": "2026-12-21T05:50:00Z", "active": false, "bz_gsm": 12.0, "bt": 14.0},
          {"time_tag": "2026-12-21T05:55:00Z", "active": true, "bz_gsm": -8.0, "bt": 10.0},
          {"time_tag": "2026-12-21T06:00:00Z", "active": true, "bz_gsm": -7.0, "bt": 9.5}
        ]
        """.data(using: .utf8)!

        let reading = SpaceWeatherService.parseSolarWindMag(from: json, rollingWindowMinutes: 20)
        #expect(reading != nil)
        #expect(reading?.bzGsm == -7.0)
        // Rolling 20-min window [05:40...06:00] active samples: -6.0, -8.0, -7.0 -> mean = -7.0 nT
        #expect(abs((reading?.bzRollingAvg ?? 0) - (-7.0)) < 0.01)
    }

    @Test func meteorShowerBestViewingTimeUsesAmPm() {
        let perseids = MeteorShowerCatalog.allShowers.first(where: { $0.id == "perseids" })
        #expect(perseids != nil)
        if let perseids {
            let formatted = perseids.bestViewingTimeFormatted(
                latitudeDegrees: 35.1983,
                longitudeDegrees: -111.6513
            )
            #expect(formatted.hasSuffix("AM") || formatted.hasSuffix("PM"))
        }
    }

    @Test func noaaKpParsesLatestValidEntryAndUtcTimestamp() {
        let observedJSON = """
        [
          ["time_tag","Kp","a_running","station_count"],
          ["2026-12-21 12:00:00.000","2.33","9","8"],
          ["2026-12-21 15:00:00.000","4.67","39","8"],
          ["2026-12-21 18:00:00.000","invalid","0","0"]
        ]
        """.data(using: .utf8)!

        let reading = SpaceWeatherService.parseObservedReading(from: observedJSON)
        #expect(reading != nil)
        #expect(reading?.kp == 4.67)
        #expect(reading?.time != nil)
        if let utcTime = reading?.time {
            let utc = TimeZone(secondsFromGMT: 0)!
            #expect(AstroTimeFormat.time(utcTime, timeZone: utc) == "3:00 PM")
        }

        let snapshot = SpaceWeatherSnapshot(
            fetchedAt: Date(),
            kpIndex: 4.67,
            sourceName: "NOAA SWPC",
            forecast: [],
            kpObservedAt: reading?.time,
            isObservedKp: true
        )
        #expect(snapshot.kpSourceCaption == "3h Observed")
        #expect(snapshot.kpLocalTimeLabel?.hasSuffix("AM") == true || snapshot.kpLocalTimeLabel?.hasSuffix("PM") == true)
    }

    @Test func fiveTierSkyConditionScaleBoundariesAndHourlyScoring() {
        #expect(SkyConditionTier.from(score: 0) == .terrible)
        #expect(SkyConditionTier.from(score: 19) == .terrible)
        #expect(SkyConditionTier.from(score: 20) == .poor)
        #expect(SkyConditionTier.from(score: 39) == .poor)
        #expect(SkyConditionTier.from(score: 40) == .average)
        #expect(SkyConditionTier.from(score: 59) == .average)
        #expect(SkyConditionTier.from(score: 60) == .good)
        #expect(SkyConditionTier.from(score: 79) == .good)
        #expect(SkyConditionTier.from(score: 80) == .excellent)
        #expect(SkyConditionTier.from(score: 100) == .excellent)

        let clearPoint = HourlyWeatherPoint(
            date: Date(),
            cloudCoverTotal: 4, cloudCoverLow: 0, cloudCoverMid: 2, cloudCoverHigh: 4,
            temperatureC: 5, relativeHumidity: 42, dewPointC: -2,
            windSpeedKph: 6, windGustsKph: 10, visibilityMeters: 24000,
            precipitationProbability: 0, seeingIndex: 5, transparencyIndex: 5
        )
        let clearScore = NightScorer.scoreHour(
            clearPoint,
            moonIllumination: 0.05,
            isMoonAboveHorizon: false,
            isAstronomicalDark: true
        )
        #expect(SkyConditionTier.from(score: clearScore) == .excellent)

        let overcastPoint = HourlyWeatherPoint(
            date: Date(),
            cloudCoverTotal: 95, cloudCoverLow: 90, cloudCoverMid: 85, cloudCoverHigh: 70,
            temperatureC: 8, relativeHumidity: 95, dewPointC: 7.5,
            windSpeedKph: 30, windGustsKph: 45, visibilityMeters: 5000,
            precipitationProbability: 80, seeingIndex: 1, transparencyIndex: 1
        )
        let overcastScore = NightScorer.scoreHour(
            overcastPoint,
            moonIllumination: 0.95,
            isMoonAboveHorizon: true,
            isAstronomicalDark: true
        )
        #expect(SkyConditionTier.from(score: overcastScore) == .terrible)
    }

    @Test func auroraOvalMetadataParsesTimestampsLeadTimeAndHemisphereURLs() throws {
        let json = """
        {
          "Observation Time": "2026-12-21T23:00:00Z",
          "Forecast Time": "2026-12-21T23:30:00Z",
          "coordinates": [[250, 66, 20]]
        }
        """.data(using: .utf8)!

        let metadata = try AuroraOvalService.parseMetadata(data: json)
        #expect(metadata.observationTime != nil)
        #expect(metadata.forecastTime != nil)
        #expect(metadata.leadTimeMinutes == 30)

        let northURL = AuroraOvalMetadata.polarOvalImageURL(northernHemisphere: true)
        let southURL = AuroraOvalMetadata.polarOvalImageURL(northernHemisphere: false)
        #expect(northURL.absoluteString.contains("northern-hemisphere"))
        #expect(southURL.absoluteString.contains("southern-hemisphere"))
    }

    @Test func offlineLightPollutionEstimatorHandlesDarkUrbanAndBounds() {
        // Known dark-sky reserve (Big Bend) -> Bortle 1, SQM >= 21.9
        let dark = LightPollutionSample.estimated(latitude: 29.2500, longitude: -103.2500)
        #expect(dark.bortleClass == 1)
        #expect(dark.sqm >= 21.9)

        // Major urban core (New York City) -> Bortle >= 8, SQM <= 18.2
        let urban = LightPollutionSample.estimated(latitude: 40.7128, longitude: -74.0060)
        #expect(urban.bortleClass >= 8)
        #expect(urban.sqm <= 18.2)

        // Representative mid-size dark-sky city (Flagstaff) returns valid Bortle & SQM bounds
        let sample = LightPollutionSample.estimated(latitude: 35.1983, longitude: -111.6513)
        #expect((1...9).contains(sample.bortleClass))
        #expect(sample.sqm >= 17.0 && sample.sqm <= 22.0)
    }

    @Test func sessionLoggerSubExposureCalculatorAndCsvExport() {
        let mins = ImagingSession.computeIntegrationMinutes(frameCount: 120, exposureSeconds: 30)
        #expect(abs(mins - 60.0) < 0.001)

        let session = ImagingSession(
            targetName: "M42 Orion Nebula",
            targetCatalogID: "M42",
            totalIntegrationMinutes: mins,
            frameCount: 120,
            exposureSeconds: 30,
            filterUsed: "Dual-Band Ha/OIII",
            rigName: "Seestar S50 Pro",
            mountMode: "EQ",
            bortleClass: 4,
            seeingIndex: 5,
            notes: "Crisp trapezium, light breeze"
        )
        #expect(session.formattedIntegration == "1h")
        #expect(session.subExposureSummary == "120 × 30s")

        let csv = SessionLogStore.csvContent(for: [session])
        #expect(csv.contains("M42 Orion Nebula"))
        #expect(csv.contains("Dual-Band Ha/OIII"))
        #expect(csv.contains("\"Crisp trapezium, light breeze\""))
        #expect(csv.contains("AM") || csv.contains("PM"))
    }

    @Test func coreMotionRotationMatrixMapsRearCameraFacingNorth() {
        let matrix = CMRotationMatrix(
            m11: 0, m12: -1, m13: 0,
            m21: 0, m22: 0, m23: 1,
            m31: -1, m32: 0, m33: 0
        )

        let portrait = SkyMotionController.cameraBasis(from: matrix, orientation: .portrait)
        #expect(abs(portrait.forward.x - 1.0) < 1e-6)
        #expect(abs(portrait.forward.y - 0.0) < 1e-6)
        #expect(abs(portrait.forward.z - 0.0) < 1e-6)
        #expect(abs(portrait.right.y - (-1.0)) < 1e-6)
        #expect(abs(portrait.up.z - 1.0) < 1e-6)
    }

    @Test func tileOverzoomHelperCropsExactSubRectAtHighZoom() {
        // Verify ancestor coordinate math for z=12 & z=18 overzoomed from maxNativeZ=6
        let p12 = TileOverzoomHelper.parentTile(reqZ: 12, reqX: 704, reqY: 1472, maxNativeZ: 6)
        #expect(p12.z == 6)
        #expect(p12.dz == 6)
        #expect(p12.x == (704 >> 6))
        #expect(p12.y == (1472 >> 6))

        let p18 = TileOverzoomHelper.parentTile(reqZ: 18, reqX: 45_120, reqY: 94_250, maxNativeZ: 8)
        #expect(p18.z == 8)
        #expect(p18.dz == 10)
        #expect(p18.x == (45_120 >> 10))
        #expect(p18.y == (94_250 >> 10))

        // Synthesize a 256×256 native parent image and verify overzoom cropping produces valid 256×256 PNGs at z=12 & z=18
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let synthetic = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: format).image { ctx in
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
        }
        guard let cg = synthetic.cgImage else {
            Issue.record("Failed to create synthetic parent CGImage")
            return
        }

        for dz in [2, 6, 12] {
            let cropped = TileOverzoomHelper.cropAndUpscale(
                parentImage: cg,
                dz: dz,
                reqX: (1 << dz) / 2,
                reqY: (1 << dz) / 2,
                outputSize: 256
            )
            #expect(cropped != nil)
            if let data = cropped, let img = UIImage(data: data), let outCG = img.cgImage {
                #expect(outCG.width == 256)
                #expect(outCG.height == 256)
            }
        }
    }

    @Test func forecastCacheRoundTripsAtomicallyOffMain() async {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("astro_forecast_cache_test_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let writerCache = ForecastCache(fileURL: tempURL)
        let now = Date()
        let forecast = WeatherForecast(
            fetchedAt: now,
            sourceName: "Test-Meteo",
            elevationMeters: 1450,
            hourly: [
                HourlyWeatherPoint(
                    date: now,
                    cloudCoverTotal: 10, cloudCoverLow: 4, cloudCoverMid: 4, cloudCoverHigh: 6,
                    temperatureC: 4, relativeHumidity: 48, dewPointC: -2,
                    windSpeedKph: 7, windGustsKph: 12, visibilityMeters: 24000,
                    precipitationProbability: 0, seeingIndex: 5, transparencyIndex: 5
                )
            ],
            daily: [],
            spaceWeather: nil,
            sevenTimerAvailable: true
        )

        await writerCache.save(forecast, for: "site-a")
        let fromMem = await writerCache.load(for: "site-a")
        #expect(fromMem?.forecast.sourceName == "Test-Meteo")
        #expect(fromMem?.forecast.hourly.count == 1)

        // Fresh cache actor reading from disk verifies atomic persistence
        let readerCache = ForecastCache(fileURL: tempURL)
        let fromDisk = await readerCache.load(for: "site-a")
        #expect(fromDisk?.forecast.sourceName == "Test-Meteo")
        #expect(fromDisk?.forecast.elevationMeters == 1450)
    }

    @Test @MainActor func rapidLocationSwitchingDebouncesCancelsAndUsesMemoryCache() async throws {
        actor FetchRecorder {
            var fetchedCoordinates: [(Double, Double)] = []
            func record(_ coord: CLLocationCoordinate2D) {
                fetchedCoordinates.append((coord.latitude, coord.longitude))
            }
            func count() -> Int { fetchedCoordinates.count }
        }

        nonisolated struct CountingMockWeatherService: WeatherProviding {
            let recorder: FetchRecorder
            let delegate = MockWeatherService(profile: .clearNight)

            @concurrent
            func fetchForecast(for coordinate: CLLocationCoordinate2D) async throws -> WeatherForecast {
                try Task.checkCancellation()
                await recorder.record(coordinate)
                return try await delegate.fetchForecast(for: coordinate)
            }
        }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("astro_switch_test_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let recorder = FetchRecorder()
        let mockService = CountingMockWeatherService(recorder: recorder)
        let cache = ForecastCache(fileURL: tempURL)
        let vm = DashboardViewModel(
            weatherService: mockService,
            cache: cache,
            locationSwitchDebounceMs: 60
        )

        let presets = ObservingLocation.presets
        guard presets.count >= 3 else {
            Issue.record("Expected at least 3 preset observing locations")
            return
        }
        let siteA = presets[0]
        let siteB = presets[1]
        let siteC = presets[2]

        // Spam-switch across 3 locations rapidly on the main thread
        vm.selectLocation(siteA)
        vm.selectLocation(siteB)
        vm.selectLocation(siteC)

        // Active location title/ID updates synchronously and immediately
        #expect(vm.activeLocation.id == siteC.id)

        // Wait deterministically for debounce (60ms) + off-main forecast computation to settle
        func waitUntilSettled(for locationId: String) async throws {
            let deadline = Date().addingTimeInterval(3.0)
            while Date() < deadline {
                if vm.snapshot?.location.id == locationId,
                   vm.snapshot?.isUsingCachedWeather == false,
                   !vm.dashboard.isRefreshing {
                    return
                }
                try await Task.sleep(for: .milliseconds(25))
            }
        }

        try await waitUntilSettled(for: siteC.id)

        #expect(vm.snapshot?.location.id == siteC.id)
        let countAfterSpam = await recorder.count()
        #expect(countAfterSpam == 1)

        // Switch to siteA, let it load into memory cache, then switch back to siteC
        vm.selectLocation(siteA)
        try await waitUntilSettled(for: siteA.id)
        #expect(vm.snapshot?.location.id == siteA.id)
        let countAfterA = await recorder.count()
        #expect(countAfterA == 2)

        // Switching back to siteC should serve instantaneously from in-memory snapshot cache
        // and not trigger another live fetch within the freshness window
        vm.selectLocation(siteC)
        #expect(vm.activeLocation.id == siteC.id)
        #expect(vm.snapshot?.location.id == siteC.id)
        try await Task.sleep(for: .milliseconds(180))
        let countAfterMemoryHit = await recorder.count()
        #expect(countAfterMemoryHit == 2)
    }
}
struct PerformanceAndOpacityTests {
    @Test func bortleLayerDefaultOpacitiesMatchSpec() {
        #expect(LightPollutionLayerSource.allCases == [.blackMarble])
        #expect(abs(LightPollutionLayerSource.blackMarble.defaultOpacity - 0.50) < 1e-9)
    }

    @Test func openNGCBinaryCacheRoundTripsAndSearchesOffMain() async {
        // First load guarantees binary cache is populated in Caches; second direct load exercises the binary reader.
        let first = await TargetCatalogLoader.shared.loadPayload()
        #expect(first.allTargets.count > 10_000)
        #expect(first.showcaseTargets.count >= 200)

        let second = await Task.detached(priority: .userInitiated) {
            TargetCatalog.loadPayloadOffMain()
        }.value
        #expect(second.loadedFromBinaryCache == true)
        #expect(second.allTargets.count == first.allTargets.count)
        #expect(second.showcaseTargets.count == first.showcaseTargets.count)

        let hits = await TargetCatalogLoader.shared.search("NGC 7000", limit: 5)
        #expect(hits.contains(where: { $0.catalogID.uppercased().contains("NGC 7000") || ($0.alternateIDs?.uppercased().contains("NGC 7000") == true) }))
    }

    @Test func hygStarCatalogBinaryCacheAndBrightStageSplit() async {
        let first = await SkyCatalogLoader.shared.loadPayload()
        #expect(first.stars.count > 10_000)
        #expect(first.brightStarCount > 500)
        #expect(first.brightStarCount < first.stars.count)
        #expect(first.brightStars.allSatisfy { $0.magnitude <= SkyCatalog.brightStageMagnitudeCutoff + 1e-6 })

        let second = await Task.detached(priority: .userInitiated) {
            SkyCatalog.loadPayloadOffMain()
        }.value
        #expect(second.loadedFromBinaryCache == true)
        #expect(second.stars.count == first.stars.count)
        #expect(second.constellationSegments.count == first.constellationSegments.count)

        let siriusHits = await SkyCatalogLoader.shared.searchStars("Sirius", limit: 3)
        #expect(siriusHits.contains(where: { $0.name == "Sirius" }))
    }

    @Test func sessionThumbnailDownsamplerBoundsDimensionsTo240px() {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let largeImage = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 800), format: format).image { ctx in
            UIColor.systemIndigo.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
        }

        let thumb = SessionLogStore.downsampleThumbnail(from: largeImage, maxPixelSize: 240)
        let thumbW = thumb.size.width * thumb.scale
        let thumbH = thumb.size.height * thumb.scale
        #expect(abs(thumbW - 240.0) <= 1.0)
        #expect(abs(thumbH - 160.0) <= 1.0)

        if let jpegData = largeImage.jpegData(compressionQuality: 0.8),
           let ioThumb = SessionLogStore.downsampleThumbnail(from: jpegData, maxPixelSize: 240),
           let cg = ioThumb.cgImage {
            #expect(max(cg.width, cg.height) <= 240)
            #expect(cg.width > cg.height)
        } else {
            Issue.record("Failed to downsample JPEG data via ImageIO")
        }
    }

    @Test func starBlackbodyColorIndexProgressionAndSpectralBins() {
        // O/B blue-white (Rigel/Spica ci ≈ -0.23): blue > red
        let ob = BrightStar.rgbFromBV(-0.23, fallback: .blueWhite)
        #expect(ob.b > ob.r + 0.20)

        // A pure white (Sirius/Vega ci ≈ 0.05): nearly balanced white
        let aStar = BrightStar.rgbFromBV(0.05, fallback: .white)
        #expect(abs(aStar.r - aStar.b) < 0.08 && aStar.g > 0.94)

        // F/G pale cream (Polaris/Sun ci ≈ 0.65): warm ivory (r > g > b)
        let fg = BrightStar.rgbFromBV(0.65, fallback: .yellowWhite)
        #expect(fg.r > fg.g && fg.g > fg.b)

        // K soft amber (Arcturus ci ≈ 1.24): stronger warm amber
        let kStar = BrightStar.rgbFromBV(1.24, fallback: .orange)
        #expect(kStar.r > 0.98 && kStar.g < 0.80 && kStar.b < 0.55)

        // M warm orange-red (Antares ci ≈ 1.86): warmest deep orange-red
        let mStar = BrightStar.rgbFromBV(1.86, fallback: .orange)
        #expect(mStar.r > 0.98 && mStar.g < kStar.g && mStar.b < kStar.b)
    }

    @Test func galacticToEquatorialTransformMatchesGalacticCenterAndCygnus() {
        // Galactic Center (l=0°, b=0°): J2000 RA ≈ 17.760h (266.405°), Dec ≈ -28.936°
        let gcVec = SkyProjection.galacticToEquatorialVector(lDeg: 0.0, bDeg: 0.0)
        let gcCoord = SkyProjection.equatorialCoordinate(from: gcVec)
        #expect(abs(gcCoord.rightAscensionHours - 17.760) < 0.02)
        #expect(abs(gcCoord.declinationDegrees - (-28.936)) < 0.1)

        // Cygnus direction (l=90°, b=0°): J2000 RA ≈ 21.20h, Dec ≈ +48.33°
        let cygVec = SkyProjection.galacticToEquatorialVector(lDeg: 90.0, bDeg: 0.0)
        let cygCoord = SkyProjection.equatorialCoordinate(from: cygVec)
        #expect(abs(cygCoord.rightAscensionHours - 21.20) < 0.05)
        #expect(abs(cygCoord.declinationDegrees - 48.33) < 0.15)

        // Procedural Milky Way cloud model includes all 4 layers (outerHalo, starCloud, coreKnot, darkRift)
        let puffs = SkyCatalog.milkyWayCloudPuffs
        #expect(puffs.count >= 150)
        #expect(puffs.contains(where: { $0.layer == .outerHalo }))
        #expect(puffs.contains(where: { $0.layer == .starCloud }))
        #expect(puffs.contains(where: { $0.layer == .coreKnot }))
        #expect(puffs.contains(where: { $0.layer == .darkRift }))
    }

    @Test func atmosphericExtinctionBortleAndLunarSunAngle() {
        #expect(abs(SkyAtmosphere.bortleFactor(for: 1) - 0.0) < 1e-6)
        #expect(abs(SkyAtmosphere.bortleFactor(for: 9) - 1.0) < 1e-6)

        // High altitude (45°, sin ≈ 0.707) has full transmittance; near horizon (2°, sin ≈ 0.035) dims noticeably
        let highExt = SkyAtmosphere.extinctionFactor(sinAltitude: sin(45.0 * .pi / 180.0), bortleClass: 4)
        let lowExtB1 = SkyAtmosphere.extinctionFactor(sinAltitude: sin(2.0 * .pi / 180.0), bortleClass: 1)
        let lowExtB9 = SkyAtmosphere.extinctionFactor(sinAltitude: sin(2.0 * .pi / 180.0), bortleClass: 9)
        #expect(abs(highExt - 1.0) < 1e-6)
        #expect(lowExtB1 < 0.65 && lowExtB1 > 0.35)
        #expect(lowExtB9 < lowExtB1)

        // Lunar sunlit limb points right (angle ≈ 0 rad) when Sun is to the right of Moon in camera frame
        let camera = SkyCameraBasis.from(azimuthDeg: 180.0, altitudeDeg: 30.0)
        let moonW = camera.forward
        let sunRightW = SkyVector3(
            x: camera.forward.x * 0.7 + camera.right.x * 0.7,
            y: camera.forward.y * 0.7 + camera.right.y * 0.7,
            z: camera.forward.z * 0.7 + camera.right.z * 0.7
        ).normalized()
        let angleRight = SkyAtmosphere.lunarSunDirectionAngle(moonWorld: moonW, sunWorld: sunRightW, camera: camera)
        #expect(abs(angleRight) < 0.05)

        // Offscreen sprite atlas initializes all 7 spectral bins and cluster stipple tables
        let sprites = SkyRenderSprites.shared
        #expect(sprites.starHalos.count == 7)
        #expect(sprites.diffractionFlares.count == 7)
        #expect(sprites.milkyWayDarkRiftPuffs.count == 3)
        #expect(sprites.globularStippleVariants.first?.count == 22)
        #expect(sprites.openClusterStippleVariants.first?.count == 15)
    }
}

struct AstroNightRolloverTests {
    @Test func inProgressNightBeforeMorningDawnRetainsCurrentNight() {
        var cal = Calendar(identifier: .gregorian)
        let tz = TimeZone(identifier: "America/Phoenix")!
        cal.timeZone = tz
        let lat = 35.1983
        let lon = -111.6513

        // 2:30 AM local on Dec 22 — deep inside the Dec 21–22 astronomical night.
        let at230AM = cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 2, minute: 30))!
        let dec21Start = cal.startOfDay(for: cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 12))!)

        let context = AstronomyEngine.activeAstroNight(
            for: at230AM,
            latitudeDegrees: lat,
            longitudeDegrees: lon,
            calendar: cal
        )

        #expect(context.isInProgress == true)
        #expect(cal.isDate(context.eveningDay, inSameDayAs: dec21Start))
        #expect(at230AM >= context.astroNightStartUTC && at230AM < context.astroNightEndUTC)
        #expect(context.statusLabel(timeZone: tz).hasPrefix("Tonight · In Progress until "))
        #expect(context.statusLabel(timeZone: tz).contains("AM"))
    }

    @Test func morningAfterAstronomicalDawnRollsForwardImmediatelyToUpcomingNight() {
        var cal = Calendar(identifier: .gregorian)
        let tz = TimeZone(identifier: "America/Phoenix")!
        cal.timeZone = tz
        let lat = 35.1983
        let lon = -111.6513

        // First measure the Dec 21–22 astro night so we can test 1 second before vs. 1 second after dawn.
        let midnight = cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 0, minute: 30))!
        let priorNight = AstronomyEngine.activeAstroNight(
            for: midnight,
            latitudeDegrees: lat,
            longitudeDegrees: lon,
            calendar: cal
        )
        let dec22Start = cal.startOfDay(for: midnight)

        // One second before dawn -> still in progress
        let justBeforeDawn = priorNight.astroNightEndUTC.addingTimeInterval(-1)
        let beforeContext = AstronomyEngine.activeAstroNight(
            for: justBeforeDawn,
            latitudeDegrees: lat,
            longitudeDegrees: lon,
            calendar: cal
        )
        #expect(beforeContext.isInProgress == true)
        #expect(beforeContext.astroNightEndUTC == priorNight.astroNightEndUTC)

        // Exact moment of dawn & 10:00 AM -> MUST immediately roll forward to Dec 22–23 upcoming night
        for morningMoment in [
            priorNight.astroNightEndUTC,
            priorNight.astroNightEndUTC.addingTimeInterval(60),
            cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 10, minute: 0))!
        ] {
            let rolled = AstronomyEngine.activeAstroNight(
                for: morningMoment,
                latitudeDegrees: lat,
                longitudeDegrees: lon,
                calendar: cal
            )
            #expect(rolled.isInProgress == false)
            #expect(cal.isDate(rolled.eveningDay, inSameDayAs: dec22Start))
            #expect(rolled.astroNightStartUTC > morningMoment)
            #expect(rolled.astroNightEndUTC > priorNight.astroNightEndUTC)
            #expect(rolled.statusLabel(timeZone: tz) == "Tonight · Dec 22–23")
        }
    }

    @Test func eveningAfterDuskIsInProgress() {
        var cal = Calendar(identifier: .gregorian)
        let tz = TimeZone(identifier: "America/Phoenix")!
        cal.timeZone = tz
        let evening = cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 21, minute: 30))!
        let dec22Start = cal.startOfDay(for: evening)

        let context = AstronomyEngine.activeAstroNight(
            for: evening,
            latitudeDegrees: 35.1983,
            longitudeDegrees: -111.6513,
            calendar: cal
        )
        #expect(context.isInProgress == true)
        #expect(cal.isDate(context.eveningDay, inSameDayAs: dec22Start))
        #expect(evening >= context.astroNightStartUTC && evening < context.astroNightEndUTC)
    }

    @Test func crossTimezoneRolloverEvaluatesStrictlyInSiteLocalTimeZone() {
        // 12:30 UTC on Dec 22:
        // - New York (UTC-5): 7:30 AM EST -> AFTER astro dawn (~5:42 AM EST) -> rolled forward to Dec 22–23
        // - Flagstaff (UTC-7): 5:30 AM MST -> BEFORE astro dawn (~6:02 AM MST) -> still in-progress Dec 21–22
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        let sharedInstant = utcCal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 12, minute: 30))!

        var nyCal = Calendar(identifier: .gregorian)
        nyCal.timeZone = TimeZone(identifier: "America/New_York")!
        let nyContext = AstronomyEngine.activeAstroNight(
            for: sharedInstant,
            latitudeDegrees: 40.7128,
            longitudeDegrees: -74.0060,
            calendar: nyCal
        )

        var azCal = Calendar(identifier: .gregorian)
        azCal.timeZone = TimeZone(identifier: "America/Phoenix")!
        let azContext = AstronomyEngine.activeAstroNight(
            for: sharedInstant,
            latitudeDegrees: 35.1983,
            longitudeDegrees: -111.6513,
            calendar: azCal
        )

        #expect(nyContext.isInProgress == false)
        #expect(nyContext.statusLabel(timeZone: nyCal.timeZone) == "Tonight · Dec 22–23")

        #expect(azContext.isInProgress == true)
        #expect(azContext.statusLabel(timeZone: azCal.timeZone).hasPrefix("Tonight · In Progress until "))
    }

    @Test func cachedForecastExpiresImmediatelyAtAstroNightEndUTC() throws {
        var cal = Calendar(identifier: .gregorian)
        let tz = TimeZone(identifier: "America/Phoenix")!
        cal.timeZone = tz
        let location = ObservingLocation(
            id: "rollover-flagstaff",
            name: "Flagstaff, AZ",
            latitude: 35.1983,
            longitude: -111.6513,
            elevationMeters: 2100,
            bortleClass: 4,
            isCurrentLocation: false,
            timeZoneIdentifier: tz.identifier
        )

        let cachedAt = cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 22, minute: 0))!
        let night = AstronomyEngine.activeAstroNight(
            for: cachedAt,
            latitudeDegrees: location.latitude,
            longitudeDegrees: location.longitude,
            calendar: cal
        )
        let forecast = WeatherForecast(
            fetchedAt: cachedAt,
            sourceName: "Test",
            elevationMeters: 2100,
            hourly: [],
            spaceWeather: nil,
            sevenTimerAvailable: false,
            timeZoneIdentifier: tz.identifier
        )

        let entryWithEnd = CachedLocationForecast(
            locationId: location.id,
            cachedAt: cachedAt,
            forecast: forecast,
            astroNightEndUTC: night.astroNightEndUTC
        )
        #expect(entryWithEnd.isAstroNightExpired(for: location, at: night.astroNightEndUTC.addingTimeInterval(-30)) == false)
        #expect(entryWithEnd.isAstroNightExpired(for: location, at: night.astroNightEndUTC) == true)
        #expect(entryWithEnd.isAstroNightExpired(for: location, at: night.astroNightEndUTC.addingTimeInterval(3600)) == true)

        // Legacy entry without astroNightEndUTC must still expire after morning dawn
        let legacyEntry = CachedLocationForecast(
            locationId: location.id,
            cachedAt: cachedAt,
            forecast: forecast,
            astroNightEndUTC: nil
        )
        #expect(legacyEntry.isAstroNightExpired(for: location, at: night.astroNightEndUTC.addingTimeInterval(-30)) == false)
        #expect(legacyEntry.isAstroNightExpired(for: location, at: night.astroNightEndUTC.addingTimeInterval(10)) == true)
    }

    @Test func dailyNightsAnchorsTonightOnUpcomingEveningAfterMorningDawn() {
        var cal = Calendar(identifier: .gregorian)
        let tz = TimeZone(identifier: "America/Phoenix")!
        cal.timeZone = tz
        let coord = CLLocationCoordinate2D(latitude: 35.1983, longitude: -111.6513)

        // 8:00 AM local on Dec 22 (well after dawn)
        let morning = cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 8, minute: 0))!
        let dec22Start = cal.startOfDay(for: morning)

        // Generate 4 days of hourly samples starting Dec 21 12:00 PM
        let startHourly = cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 12))!
        let hourly = (0..<96).map { offset in
            HourlyWeatherPoint(
                date: startHourly.addingTimeInterval(Double(offset) * 3600),
                cloudCoverTotal: offset < 24 ? 95 : 10, // Yesterday night was overcast; tonight is clear!
                cloudCoverLow: offset < 24 ? 90 : 0,
                cloudCoverMid: 0,
                cloudCoverHigh: 0,
                temperatureC: 2,
                relativeHumidity: 40,
                dewPointC: -6,
                windSpeedKph: 6,
                windGustsKph: 10,
                visibilityMeters: 24000,
                precipitationProbability: 0,
                seeingIndex: 5,
                transparencyIndex: 5
            )
        }

        let nights = CombinedAstroWeatherService.buildDailyNights(
            from: hourly,
            coordinate: coord,
            referenceDate: morning,
            calendar: cal
        )
        #expect(!nights.isEmpty)
        #expect(cal.isDate(nights[0].nightDate, inSameDayAs: dec22Start))
        // Tonight's clear sky should score high (not yesterday's 95% overcast sky)
        #expect(nights[0].cloudCoverPercent < 25)
        #expect(nights[0].score >= 70)
    }
}

struct TargetsAndSessionLoggerIntegrationTests {
    @Test func targetCanonicalizerNormalizesCatalogCodesAndSlugs() {
        #expect(TargetCanonicalizer.normalizeCatalogCode("M 042") == "M42")
        #expect(TargetCanonicalizer.normalizeCatalogCode("m42") == "M42")
        #expect(TargetCanonicalizer.normalizeCatalogCode("NGC0869") == "NGC 869")
        #expect(TargetCanonicalizer.normalizeCatalogCode("ngc  7000") == "NGC 7000")
        #expect(TargetCanonicalizer.normalizeCatalogCode("IC0434") == "IC 434")
        #expect(TargetCanonicalizer.normalizeCatalogCode("C 20") == "C20")
        #expect(TargetCanonicalizer.normalizeCatalogCode("SH2 155") == "SH2-155")

        #expect(TargetCanonicalizer.extractCatalogCode(from: "Orion Nebula (NGC 1976)") == "NGC 1976")
        #expect(TargetCanonicalizer.extractCatalogCode(from: "M 031 Andromeda") == "M31")
        #expect(TargetCanonicalizer.slug(from: "Comet Atlas 2026!") == "comet-atlas-2026")
    }

    @Test func openNGCAliasResolutionLinksMessierNGCAndCommonNames() async {
        let payload = await TargetCatalogLoader.shared.loadPayload()

        // M42 / NGC 1976 / Orion Nebula all unify onto M42
        #expect(payload.canonicalID(forCatalogID: "M 042", name: "Orion Nebula") == "M42")
        #expect(payload.canonicalID(forCatalogID: "NGC1976", name: "") == "M42")
        #expect(payload.canonicalID(forCatalogID: nil, name: "Orion Nebula") == "M42")
        #expect(payload.target(forCanonicalID: "M42")?.catalogID == "M42")

        // North America Nebula: NGC 7000 and C20 unify cleanly
        let ngc7000ID = payload.canonicalID(forCatalogID: "NGC7000", name: "")
        let c20ID = payload.canonicalID(forCatalogID: "C 20", name: "")
        #expect(ngc7000ID == "NGC 7000")
        #expect(c20ID == "NGC 7000")

        // Custom free-text target falls back to deterministic lowercase slug
        #expect(payload.canonicalID(forCatalogID: nil, name: "Comet Atlas 2026") == "comet-atlas-2026")
    }

    @Test func integrationRecommenderSurfaceBrightnessBortleDualBandAndFocalRatio() {
        let emissionNebula = CelestialTarget(
            id: "NGC 7000",
            catalogID: "NGC 7000",
            name: "North America Nebula",
            constellation: "Cyg",
            category: .nebula,
            openNGCType: "EmN",
            rightAscensionHours: 20.98,
            declinationDegrees: 44.33,
            magnitude: 4.0,
            surfaceBrightnessB: nil,
            widthArcmin: 120.0,
            heightArcmin: 100.0,
            recommendedFilter: .dualBand
        )
        let expectedSB = 4.0 + 2.5 * log10(2827.4 * 120.0 * 100.0)
        let computedSB = IntegrationRecommender.estimateSurfaceBrightness(for: emissionNebula)
        #expect(computedSB != nil)
        if let computedSB {
            #expect(abs(computedSB - expectedSB) < 1e-4)
        }

        // Explicit surfaceBrightnessB takes precedence
        let explicitSBTarget = CelestialTarget(
            id: "M31",
            catalogID: "M31",
            name: "Andromeda Galaxy",
            constellation: "And",
            category: .galaxy,
            openNGCType: "G",
            rightAscensionHours: 0.71,
            declinationDegrees: 41.27,
            magnitude: 3.4,
            surfaceBrightnessB: 22.3,
            widthArcmin: 178.0,
            heightArcmin: 63.0,
            recommendedFilter: .uvIrCut
        )
        #expect(IntegrationRecommender.estimateSurfaceBrightness(for: explicitSBTarget) == 22.3)

        let rigF5 = RigProfile(
            id: "test-f5",
            name: "f/5 Rig",
            apertureMm: 50,
            focalLengthMm: 250,
            sensorWidthMm: 5.6,
            sensorHeightMm: 3.2,
            builtInFilters: ["UV/IR-Cut", "Dual-Band OIII/Ha"],
            mountMode: .equatorial,
            supportsDualMode: false,
            activeOpticsMode: .telephoto
        )
        let rigF8 = RigProfile(
            id: "test-f8",
            name: "f/8 Rig",
            apertureMm: 50,
            focalLengthMm: 400,
            sensorWidthMm: 5.6,
            sensorHeightMm: 3.2,
            builtInFilters: ["UV/IR-Cut", "Dual-Band OIII/Ha"],
            mountMode: .equatorial,
            supportsDualMode: false,
            activeOpticsMode: .telephoto
        )
        let rigF28 = RigProfile(
            id: "test-f28",
            name: "f/2.8 Rig",
            apertureMm: 50,
            focalLengthMm: 140,
            sensorWidthMm: 5.6,
            sensorHeightMm: 3.2,
            builtInFilters: ["UV/IR-Cut", "Dual-Band OIII/Ha"],
            mountMode: .equatorial,
            supportsDualMode: false,
            activeOpticsMode: .telephoto
        )

        // Higher Bortle requires more integration time
        let galaxyB2 = IntegrationRecommender.recommend(for: explicitSBTarget, bortleClass: 2, rig: rigF5)
        let galaxyB7 = IntegrationRecommender.recommend(for: explicitSBTarget, bortleClass: 7, rig: rigF5)
        #expect(galaxyB7.recommendedMinutes > galaxyB2.recommendedMinutes)
        #expect(IntegrationRecommender.cleanStepMinutes.contains(galaxyB2.recommendedMinutes))
        #expect(IntegrationRecommender.cleanStepMinutes.contains(galaxyB7.recommendedMinutes))
        #expect(galaxyB7.reasonLine.contains("Bortle 7"))

        // Dual-Band on emission nebula scales more gently in bright skies than broadband
        let nebDualB8 = IntegrationRecommender.recommend(for: emissionNebula, bortleClass: 8, rig: rigF5, filterChoice: .dualBand)
        let nebBroadB8 = IntegrationRecommender.recommend(for: emissionNebula, bortleClass: 8, rig: rigF5, filterChoice: .uvIrCut)
        #expect(nebDualB8.usesDualBandAdjustment == true)
        #expect(nebBroadB8.usesDualBandAdjustment == false)
        #expect(nebDualB8.recommendedMinutes <= nebBroadB8.recommendedMinutes)

        // Slower focal ratio increases recommended time; faster decreases it
        let slowRec = IntegrationRecommender.recommend(for: explicitSBTarget, bortleClass: 4, rig: rigF8)
        let midRec = IntegrationRecommender.recommend(for: explicitSBTarget, bortleClass: 4, rig: rigF5)
        let fastRec = IntegrationRecommender.recommend(for: explicitSBTarget, bortleClass: 4, rig: rigF28)
        #expect(slowRec.recommendedMinutes >= midRec.recommendedMinutes)
        #expect(midRec.recommendedMinutes >= fastRec.recommendedMinutes)

        // Planets always snap to 15m video stack
        let jupiter = CelestialTarget(
            id: "JUPITER",
            catalogID: "JUPITER",
            name: "Jupiter",
            constellation: "Tau",
            category: .planet,
            openNGCType: "Pln",
            rightAscensionHours: 5.0,
            declinationDegrees: 22.0,
            magnitude: -2.5,
            widthArcmin: 0.7,
            heightArcmin: 0.7,
            recommendedFilter: .uvIrCut,
            planetKey: "jupiter"
        )
        let planetRec = IntegrationRecommender.recommend(for: jupiter, bortleClass: 7, rig: rigF5)
        #expect(planetRec.recommendedMinutes == 15)
    }

    @Test @MainActor func sessionLogStoreLegacyMigrationCustomGoalsAndQuickAddSync() async throws {
        // Ensure OpenNGC catalog is loaded so alias lookups resolve NGC 1976 -> M42
        _ = await TargetCatalogLoader.shared.loadPayload()
        TargetCatalogStore.shared.ensureLoaded()
        try await Task.sleep(for: .milliseconds(80))

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AstroPlannerSessionProgressTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Seed a legacy imaging_sessions.json without `canonicalTargetID`, referencing Orion via NGC 1976.
        let legacyJSON = """
        [
          {
            "id": "11111111-1111-1111-1111-111111111111",
            "targetName": "Orion Nebula",
            "targetCatalogID": "NGC 1976",
            "date": "2026-12-20T05:00:00Z",
            "startTime": "2026-12-20T03:00:00Z",
            "endTime": "2026-12-20T04:30:00Z",
            "totalIntegrationMinutes": 90,
            "frameCount": 180,
            "exposureSeconds": 30,
            "filterUsed": "Dual-Band (Ha/OIII)",
            "rigName": "Seestar S50 Pro",
            "mountMode": "Equatorial (EQ)",
            "bortleClass": 5,
            "notes": "Legacy session"
          }
        ]
        """
        try Data(legacyJSON.utf8).write(to: tempDir.appendingPathComponent("imaging_sessions.json"))

        let store = SessionLogStore(baseDirectory: tempDir)
        store.ensureLoaded()
        await store.waitUntilSynced()

        // Legacy session must have migrated automatically to canonical ID "M42"
        #expect(store.sessions.count == 1)
        #expect(store.sessions.first?.canonicalTargetID == "M42")
        let initialSummary = store.progressSummary(forCanonicalID: "M42")
        #expect(initialSummary != nil)
        #expect(abs((initialSummary?.totalLoggedMinutes ?? 0) - 90.0) < 0.01)
        #expect(initialSummary?.sessionCount == 1)
        #expect(store.trackedTargetIDs.contains("M42"))

        // Set a custom 4h (240m) goal on M42 and verify effectiveGoal + percentage
        store.setGoal(minutes: 240, forCanonicalID: "M42")
        await store.waitUntilSynced()
        #expect(store.customGoalMinutes(forCanonicalID: "M42") == 240)
        #expect(store.effectiveGoalMinutes(forCanonicalID: "M42", recommendedMinutes: 120) == 240)

        // Quick Add +1h (60m) on M42 using UV/IR Cut filter -> total becomes 150m across 2 sessions & 2 filters
        let m42 = TargetCatalogStore.shared.target(forCanonicalID: "M42") ?? CelestialTarget(
            id: "M42",
            catalogID: "M42",
            name: "Orion Nebula",
            constellation: "Ori",
            category: .nebula,
            openNGCType: "EmN",
            rightAscensionHours: 5.588,
            declinationDegrees: -5.391,
            magnitude: 4.0,
            widthArcmin: 85,
            heightArcmin: 60,
            recommendedFilter: .dualBand
        )
        let quickSession = store.quickAddIntegration(
            for: m42,
            minutes: 60,
            frameCount: 180,
            exposureSeconds: 20,
            filterUsed: "UV/IR Cut (Broadband)",
            rig: RigProfile.seestarS50Pro,
            bortleClass: 5,
            notes: "Quick add test"
        )
        await store.waitUntilSynced()

        let updatedSummary = store.progressSummary(forCanonicalID: "M42")
        #expect(abs((updatedSummary?.totalLoggedMinutes ?? 0) - 150.0) < 0.01)
        #expect(updatedSummary?.sessionCount == 2)
        #expect(updatedSummary?.filterBreakdown.count == 2)
        #expect(store.sessions(forCanonicalID: "M42").count == 2)

        // Delete the quick-added session -> progress drops back to 90m
        store.delete(quickSession)
        await store.waitUntilSynced()
        #expect(abs((store.progressSummary(forCanonicalID: "M42")?.totalLoggedMinutes ?? 0) - 90.0) < 0.01)

        // Setting a custom goal on an unstarted target adds it to trackedTargetIDs (In Progress chip)
        store.setGoal(minutes: 360, forCanonicalID: "NGC 7000")
        await store.waitUntilSynced()
        #expect(store.trackedTargetIDs.contains("NGC 7000"))

        // Allow detached disk writer to finish persisting target_goals.json, then verify reload in fresh store
        try await Task.sleep(for: .milliseconds(120))
        let reloadedStore = SessionLogStore(baseDirectory: tempDir)
        reloadedStore.ensureLoaded()
        await reloadedStore.waitUntilSynced()
        #expect(reloadedStore.customGoalMinutes(forCanonicalID: "M42") == 240)
        #expect(reloadedStore.customGoalMinutes(forCanonicalID: "NGC 7000") == 360)
        #expect(abs((reloadedStore.progressSummary(forCanonicalID: "M42")?.totalLoggedMinutes ?? 0) - 90.0) < 0.01)

        // Clearing the custom goal on unstarted NGC 7000 removes it from trackedTargetIDs
        reloadedStore.clearGoal(forCanonicalID: "NGC 7000")
        await reloadedStore.waitUntilSynced()
        #expect(reloadedStore.customGoalMinutes(forCanonicalID: "NGC 7000") == nil)
        #expect(!reloadedStore.trackedTargetIDs.contains("NGC 7000"))
    }
}

struct AuroraVisibilityAndDynamicRigAuditTests {
    @Test func noaaSwpcGlobalKpStatusBoundariesNeverRound37ToActive() {
        #expect(GeomagneticActivityStatus.from(kp: 0.0) == .quiet)
        #expect(GeomagneticActivityStatus.from(kp: 2.99) == .quiet)
        #expect(GeomagneticActivityStatus.from(kp: 3.0) == .unsettled)
        #expect(GeomagneticActivityStatus.from(kp: 3.7) == .unsettled)
        #expect(GeomagneticActivityStatus.from(kp: 3.99) == .unsettled)
        #expect(GeomagneticActivityStatus.from(kp: 4.0) == .active)
        #expect(GeomagneticActivityStatus.from(kp: 4.33) == .active)
        // NOAA SWPC live JSON G-scale starts G1 at Kp 4.67 (5−), G2 at 5.67 (6−), G3 at 6.67 (7−),
        // G4 at 7.67 (8− through 9− = 8.67), and G5 at 9.00 (9o).
        #expect(GeomagneticActivityStatus.from(kp: 4.67) == .g1Minor)
        #expect(GeomagneticActivityStatus.from(kp: 4.67).gScaleCode == "G1")
        #expect(GeomagneticActivityStatus.from(kp: 5.0) == .g1Minor)
        #expect(GeomagneticActivityStatus.from(kp: 5.33) == .g1Minor)
        #expect(GeomagneticActivityStatus.from(kp: 5.67) == .g2Moderate)
        #expect(GeomagneticActivityStatus.from(kp: 6.0) == .g2Moderate)
        #expect(GeomagneticActivityStatus.from(kp: 6.67) == .g3Strong)
        #expect(GeomagneticActivityStatus.from(kp: 7.0) == .g3Strong)
        #expect(GeomagneticActivityStatus.from(kp: 7.67) == .g4Severe)
        #expect(GeomagneticActivityStatus.from(kp: 8.67) == .g4Severe)
        #expect(GeomagneticActivityStatus.from(kp: 9.0) == .g5Extreme)
    }

    @Test func centeredDipoleGeomagneticLatitudeAndDynamicThresholdsBothHemispheres() {
        // Verify IGRF-14 centered dipole pole (not wandering dip pole) and consistent 66 - 2*Kp + 4.5° reach.
        #expect(abs(GeomagneticLocationModel.northPoleLatitudeDeg - 80.85) < 0.01)
        #expect(abs(GeomagneticLocationModel.northPoleLongitudeDeg - (-72.76)) < 0.01)
        #expect(GeomagneticLocationModel.ovalBaseLatitudeDeg == 66.0)
        #expect(GeomagneticLocationModel.ovalExpansionDegPerKp == 2.0)
        #expect(GeomagneticLocationModel.horizonViewingReachDeg == 4.5)

        // Nanaimo, BC (49.17°N, 123.94°W) -> ~54.3° geomag lat -> ~Kp 3.6 horizon, ~Kp 5.8 overhead
        let nanaimoMag = GeomagneticLocationModel.geomagneticLatitude(latitude: 49.17, longitude: -123.94)
        let nanaimoHorizon = GeomagneticLocationModel.horizonRequiredKp(geomagneticLatitude: nanaimoMag)
        let nanaimoOverhead = GeomagneticLocationModel.overheadRequiredKp(geomagneticLatitude: nanaimoMag)
        #expect(nanaimoMag > 53.0 && nanaimoMag < 56.0)
        #expect(abs(nanaimoHorizon - 3.6) <= 0.15)
        #expect(abs(nanaimoOverhead - 5.8) <= 0.15)
        #expect(nanaimoOverhead > nanaimoHorizon)
        #expect(abs((nanaimoOverhead - nanaimoHorizon) - 2.25) <= 0.15)
        #expect(GeomagneticLocationModel.viewingDirectionLabel(geomagneticLatitude: nanaimoMag) == "northern horizon")

        // Fairbanks, AK (64.84°N, 147.72°W) -> inside auroral oval (~65° mag -> low Kp threshold)
        let fairbanksHorizon = GeomagneticLocationModel.horizonRequiredKp(latitude: 64.84, longitude: -147.72)
        #expect(fairbanksHorizon <= 1.5)

        // Hobart, Tasmania (-42.88°S, 147.33°E) -> ~-49.6° centered dipole geomag lat (~Kp 6.0 horizon, ~Kp 8.2 overhead)
        let hobartMag = GeomagneticLocationModel.geomagneticLatitude(latitude: -42.88, longitude: 147.33)
        let hobartHorizon = GeomagneticLocationModel.horizonRequiredKp(geomagneticLatitude: hobartMag)
        let hobartOverhead = GeomagneticLocationModel.overheadRequiredKp(geomagneticLatitude: hobartMag)
        #expect(hobartMag < -48.0 && hobartMag > -54.0)
        #expect(abs(hobartHorizon - 6.0) <= 0.2)
        #expect(abs(hobartOverhead - 8.2) <= 0.2)
        #expect(GeomagneticLocationModel.viewingDirectionLabel(geomagneticLatitude: hobartMag) == "southern horizon")
        #expect(GeomagneticLocationModel.shortCompassPoleward(geomagneticLatitude: hobartMag) == "South")
    }

    @Test func ovationGridParsingLongitudeWrappingFloorAndHorizonArcSampling() throws {
        // Build a synthetic OVATION JSON grid placing a 55% aurora patch at lon=236 (-124°W), lat=54°N
        // (about ~535 km north of Nanaimo 49.17°N, -123.94°W), 8% overhead at (236, 49),
        // and <= 2% background noise cells at quiet low latitude (250, 35) to verify 0% flooring.
        var coords: [[Int]] = []
        for lon in 230...244 {
            for lat in 53...56 {
                coords.append([lon, lat, 55])
            }
        }
        coords.append([236, 49, 8])
        coords.append([237, 49, 8])
        coords.append([236, 50, 8])
        coords.append([237, 50, 8])
        // Quiet location cells with 1% and 2% OVATION background floor noise -> MUST floor to 0%
        coords.append([249, 35, 2])
        coords.append([250, 35, 2])
        coords.append([249, 36, 1])
        coords.append([250, 36, 2])
        // Just above floor (3%) -> preserved as 3%
        coords.append([120, 45, 3])
        coords.append([121, 45, 3])
        coords.append([120, 46, 3])
        coords.append([121, 46, 3])
        // Also test antimeridian wrapping near 359 / 0
        coords.append([359, 65, 42])
        coords.append([0, 65, 42])

        let payload: [String: Any] = [
            "Observation Time": "2026-12-21T23:00:00Z",
            "Forecast Time": "2026-12-21T23:30:00Z",
            "coordinates": coords
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        let snapshot = try AuroraOvalService.parseGridSnapshot(data: data)

        // Quiet cells <= 2% must floor strictly to 0%
        let quietFloorProb = AuroraOvalService.sampleProbability(
            grid: snapshot.probabilities,
            latitude: 35.5,
            longitude: -110.5
        )
        #expect(quietFloorProb == 0)

        // Raw grid containing 2% also floors to 0% when sampled directly
        var rawGrid = [UInt8](repeating: 0, count: 360 * 181)
        rawGrid[10 * 181 + (40 + 90)] = 2
        #expect(AuroraOvalService.sampleProbability(grid: rawGrid, latitude: 40.0, longitude: 10.0) == 0)

        // 3% above noise floor is preserved
        let aboveFloorProb = AuroraOvalService.sampleProbability(
            grid: snapshot.probabilities,
            latitude: 45.5,
            longitude: 120.5
        )
        #expect(aboveFloorProb == 3)

        // Antimeridian wrapping (-0.5° == 359.5°)
        let antimeridianProb = AuroraOvalService.sampleProbability(
            grid: snapshot.probabilities,
            latitude: 65.0,
            longitude: -0.5
        )
        #expect(antimeridianProb == 42)

        // Nanaimo local sampling: 8% overhead, ~55% poleward horizon peak
        let sample = AuroraOvalService.sampleLocalAurora(
            grid: snapshot.probabilities,
            latitude: 49.17,
            longitude: -123.94,
            observationTime: snapshot.metadata.observationTime,
            forecastTime: snapshot.metadata.forecastTime
        )
        #expect(sample.overheadProbability == 8)
        #expect(sample.horizonPeakProbability >= 50)
        #expect(sample.bestLocalProbability >= 50)

        // Relative validity label checks (Forecast Valid - Now)
        let fcst = snapshot.metadata.forecastTime!
        #expect(snapshot.metadata.relativeValidityLabel(relativeTo: fcst.addingTimeInterval(-20 * 60)) == "in ~20 min")
        #expect(snapshot.metadata.relativeValidityLabel(relativeTo: fcst.addingTimeInterval(2 * 60)) == "Valid now")
        #expect(snapshot.metadata.relativeValidityLabel(relativeTo: fcst.addingTimeInterval(15 * 60)) == "15 min ago")
    }

    @Test func localAuroraVisibilityDaylightTwilightCloudGatingAndTierSeparation() {
        let nanaimo = ObservingLocation(
            id: "nanaimo",
            name: "Nanaimo, BC",
            latitude: 49.17,
            longitude: -123.94,
            elevationMeters: 30,
            bortleClass: 5,
            isCurrentLocation: false,
            timeZoneIdentifier: "America/Vancouver"
        )
        let flagstaff = ObservingLocation(
            id: "flagstaff",
            name: "Flagstaff, AZ",
            latitude: 35.20,
            longitude: -111.65,
            elevationMeters: 2100,
            bortleClass: 4,
            isCurrentLocation: false,
            timeZoneIdentifier: "America/Phoenix"
        )
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Vancouver")!
        let darkNight = cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 23, minute: 0))!
        let noonDay = cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 12, minute: 30))!

        let clearHour = [
            HourlyWeatherPoint(
                date: darkNight, cloudCoverTotal: 10, cloudCoverLow: 0, cloudCoverMid: 5, cloudCoverHigh: 5,
                temperatureC: 4, relativeHumidity: 60, dewPointC: -2, windSpeedKph: 6, windGustsKph: 10,
                visibilityMeters: 24_000, precipitationProbability: 0, seeingIndex: 4, transparencyIndex: 4
            )
        ]
        let overcastHour = [
            HourlyWeatherPoint(
                date: darkNight, cloudCoverTotal: 85, cloudCoverLow: 80, cloudCoverMid: 70, cloudCoverHigh: 40,
                temperatureC: 4, relativeHumidity: 95, dewPointC: 3, windSpeedKph: 14, windGustsKph: 22,
                visibilityMeters: 6_000, precipitationProbability: 50, seeingIndex: 2, transparencyIndex: 2
            )
        ]

        // 1a. Quiet Kp 2.3 at Nanaimo in darkness -> Global Quiet, Local 1/5 Unlikely
        let kp23 = SpaceWeatherSnapshot(
            fetchedAt: darkNight, kpIndex: 2.33, sourceName: "NOAA SWPC", forecast: [],
            kpObservedAt: darkNight.addingTimeInterval(-900), isObservedKp: true, kpSourceKind: .liveEstimated
        )
        let vis23 = LocalAuroraVisibility.evaluate(
            spaceWeather: kp23, location: nanaimo, hourly: clearHour, moon: nil, now: darkNight
        )
        #expect(vis23.globalStatus == .quiet)
        #expect(vis23.potentialTier == .unlikely)
        #expect(vis23.overrideReason == nil)

        // 1b. Kp 3.7 at mid-latitude Flagstaff -> Global Unsettled (NEVER Active!), Local 1/5 Unlikely
        let kp37 = SpaceWeatherSnapshot(
            fetchedAt: darkNight, kpIndex: 3.7, sourceName: "NOAA SWPC", forecast: [],
            kpObservedAt: darkNight.addingTimeInterval(-900), isObservedKp: true, kpSourceKind: .liveEstimated
        )
        let vis37MidLat = LocalAuroraVisibility.evaluate(
            spaceWeather: kp37, location: flagstaff, hourly: clearHour, moon: nil, now: darkNight
        )
        #expect(vis37MidLat.globalStatus == .unsettled)
        #expect(vis37MidLat.potentialTier == .unlikely)
        #expect(vis37MidLat.overrideReason == nil)

        // 2. Strong Kp 7.0 during daylight -> Blocked as Not Visible · Daylight while preserving high potentialTier
        let kp70 = SpaceWeatherSnapshot(
            fetchedAt: noonDay, kpIndex: 7.0, sourceName: "NOAA SWPC", forecast: [],
            kpObservedAt: noonDay.addingTimeInterval(-600), isObservedKp: true
        )
        let visDay = LocalAuroraVisibility.evaluate(
            spaceWeather: kp70, location: nanaimo, hourly: [], moon: nil, now: noonDay
        )
        #expect(visDay.overrideReason == .daylight)
        #expect(visDay.displayBadgeLabel == "Not Visible · Daylight")
        #expect(visDay.potentialTier == .active)

        // 3. Strong Kp 6.8 under 85% overcast at night -> Blocked as Not Visible · Cloudy
        let kp68 = SpaceWeatherSnapshot(
            fetchedAt: darkNight, kpIndex: 6.8, sourceName: "NOAA SWPC", forecast: [],
            kpObservedAt: darkNight.addingTimeInterval(-600), isObservedKp: true
        )
        let visCloudy = LocalAuroraVisibility.evaluate(
            spaceWeather: kp68, location: nanaimo, hourly: overcastHour, moon: nil, now: darkNight
        )
        #expect(visCloudy.overrideReason == .cloudy(percent: 85))
        #expect(visCloudy.displayBadgeLabel == "Not Visible · Cloudy")
        #expect(visCloudy.potentialTier == .active)

        // 4. Same Kp 6.8 under clear dark sky -> Active (5/5) and NOT blocked
        let visClear = LocalAuroraVisibility.evaluate(
            spaceWeather: kp68, location: nanaimo, hourly: clearHour, moon: nil, now: darkNight
        )
        #expect(visClear.overrideReason == nil)
        #expect(visClear.potentialTier == .active)
    }

    @Test func liveOneMinuteKpFractionalDisplayThirdsParsingAndStalenessDetection() {
        // 1. Primary estimated_kp = 4.33 must be read over integer kp_index = 4 and displayed as "4.3" (not "4")
        let liveDecimalJSON = """
        [
          {"time_tag":"2026-12-21T20:15:00","kp_index":4,"estimated_kp":4.33,"kp":"4P"}
        ]
        """.data(using: .utf8)!
        let live433 = SpaceWeatherService.parseLiveEstimatedKp(from: liveDecimalJSON)
        #expect(live433 != nil)
        #expect(abs((live433?.kp ?? 0) - 4.33) < 0.001)
        let snap433 = SpaceWeatherSnapshot(
            fetchedAt: Date(),
            kpIndex: live433?.kp ?? 0,
            sourceName: "NOAA SWPC",
            kpObservedAt: live433?.time,
            isObservedKp: true,
            kpSourceKind: .liveEstimated
        )
        #expect(snap433.formattedKpValue == "4.3")
        #expect(snap433.formattedKp == "Kp 4.3")
        #expect(snap433.kpThirdsLabel == "4+")
        #expect(snap433.globalStatus == .active)

        // 2. Thirds notation parsing (`4+` = 4.33, `5-` = 4.67, `4o` = 4.00, NOAA `4P`/`5M`/`5Z`)
        #expect(abs((SpaceWeatherService.parseKpThirds("4+") ?? 0) - 4.33) < 0.001)
        #expect(abs((SpaceWeatherService.parseKpThirds("5-") ?? 0) - 4.67) < 0.001)
        #expect(abs((SpaceWeatherService.parseKpThirds("5−") ?? 0) - 4.67) < 0.001)
        #expect(abs((SpaceWeatherService.parseKpThirds("4o") ?? 0) - 4.00) < 0.001)
        #expect(abs((SpaceWeatherService.parseKpThirds("4") ?? 0) - 4.00) < 0.001)
        #expect(abs((SpaceWeatherService.parseKpThirds("4P") ?? 0) - 4.33) < 0.001)
        #expect(abs((SpaceWeatherService.parseKpThirds("5M") ?? 0) - 4.67) < 0.001)
        #expect(abs((SpaceWeatherService.parseKpThirds("5Z") ?? 0) - 5.00) < 0.001)
        #expect(SpaceWeatherService.parseKpThirds("0-") == nil)
        #expect(SpaceWeatherService.parseKpThirds("9+") == nil)

        // 3. Out-of-order rows, null/out-of-range filtering, and estimated_kp preference (4.67 -> G1 / 5−)
        let liveJSON = """
        [
          {"time_tag":"2026-12-21T20:16:00","kp_index":4,"estimated_kp":4.67,"kp":"5M"},
          {"time_tag":"2026-12-21T20:15:00","kp_index":1,"estimated_kp":1.00,"kp":"1P"},
          {"time_tag":"2026-12-21T20:17:00","kp_index":9,"estimated_kp":9.8,"kp":"9P"},
          {"time_tag":"2026-12-21T20:18:00","kp_index":null,"estimated_kp":null,"kp":"0Z"}
        ]
        """.data(using: .utf8)!
        let live = SpaceWeatherService.parseLiveEstimatedKp(from: liveJSON)
        #expect(live != nil)
        #expect(abs((live?.kp ?? 0) - 4.67) < 0.01)
        #expect(SpaceWeatherSnapshot.formattedKpValue(live?.kp ?? 0) == "4.7")
        #expect(SpaceWeatherSnapshot.kpThirdsNotation(live?.kp ?? 0) == "5−")
        #expect(GeomagneticActivityStatus.from(kp: live?.kp ?? 0) == .g1Minor)

        // 4. Fallback to thirds `kp` string (preserving 4.67 from "5-") before integer `kp_index` when `estimated_kp` is null
        let thirdsFallbackJSON = """
        [
          {"time_tag":"2026-12-21T20:15:00","kp_index":2,"estimated_kp":2.33,"kp":"2P"},
          {"time_tag":"2026-12-21T20:16:00","kp_index":5,"estimated_kp":null,"kp":"5-"}
        ]
        """.data(using: .utf8)!
        let thirdsFallback = SpaceWeatherService.parseLiveEstimatedKp(from: thirdsFallbackJSON)
        #expect(thirdsFallback != nil)
        #expect(abs((thirdsFallback?.kp ?? 0) - 4.67) < 0.001)

        // 5. Fallback to integer `kp_index` when both `estimated_kp` and `kp` string are null/missing
        let indexFallbackJSON = """
        [
          {"time_tag":"2026-12-21T20:16:00","kp_index":5,"estimated_kp":null}
        ]
        """.data(using: .utf8)!
        let indexFallback = SpaceWeatherService.parseLiveEstimatedKp(from: indexFallbackJSON)
        #expect(indexFallback != nil)
        #expect(abs((indexFallback?.kp ?? 0) - 5.0) < 0.01)

        // 6. Observed 3h feed: mixed numeric/string 2D rows, out-of-order timestamps, out-of-range filtered
        let observedMixedJSON = """
        [
          ["time_tag","Kp","a_running","station_count"],
          ["2026-12-21 15:00:00.000", 4.33, 32, 8],
          ["2026-12-21 12:00:00.000", "1.00", "4", "8"],
          ["2026-12-21 18:00:00.000", 9.9, 400, 8]
        ]
        """.data(using: .utf8)!
        let obsMixed = SpaceWeatherService.parseObservedReading(from: observedMixedJSON)
        #expect(obsMixed != nil)
        #expect(abs((obsMixed?.kp ?? 0) - 4.33) < 0.01)

        // 7. When 3h observed is 5 hours older than 1m live estimated, selectFreshestKp picks live estimated
        // and rejects a future-stamped forecastObserved entry.
        let now = Date(timeIntervalSince1970: 1_766_350_000)
        let staleObs = SpaceWeatherService.ObservedKpReading(time: now.addingTimeInterval(-5 * 3600), kp: 1.00)
        let freshLive = SpaceWeatherService.ObservedKpReading(time: now.addingTimeInterval(-300), kp: 4.67)
        let futureForecastEst = KpForecastPoint(time: now.addingTimeInterval(15 * 60), kp: 1.00, status: "estimated")
        let chosen = SpaceWeatherService.selectFreshestKp(
            observed3h: staleObs,
            liveEstimated1m: freshLive,
            forecastObserved: futureForecastEst,
            upcoming: [],
            allForecast: [],
            now: now
        )
        #expect(chosen != nil)
        #expect(chosen?.kind == KpSourceKind.liveEstimated)
        #expect(abs((chosen?.kp ?? 0) - 4.67) < 0.01)

        // 8. Staleness check (> 4h old)
        let staleSnap = SpaceWeatherSnapshot(
            fetchedAt: now, kpIndex: 2.33, sourceName: "NOAA SWPC",
            kpObservedAt: now.addingTimeInterval(-5 * 3600), isObservedKp: true
        )
        #expect(staleSnap.isKpStale(relativeTo: now) == true)
        let freshSnap = SpaceWeatherSnapshot(
            fetchedAt: now, kpIndex: 4.67, sourceName: "NOAA SWPC",
            kpObservedAt: now.addingTimeInterval(-30 * 60), isObservedKp: true, kpSourceKind: .liveEstimated
        )
        #expect(freshSnap.isKpStale(relativeTo: now) == false)
    }

    @Test func forecastFractionalParsingDay3BackfillKpTrendAndPropagatedSolarWind() {
        // 1. Forecast JSON with mixed numeric & string fractional Kp values
        let fcstJSON = """
        [
          ["time_tag","kp","observed","noaa_scale"],
          ["2026-12-23 12:00:00", 3.67, "observed", null],
          ["2026-12-23 15:00:00", "4.33", "predicted", null],
          ["2026-12-23 18:00:00", 4.67, "predicted", "G1"]
        ]
        """.data(using: .utf8)!
        let parsedFcst = SpaceWeatherService.parseForecastRows(from: fcstJSON)
        #expect(parsedFcst.count == 3)
        #expect(abs(parsedFcst[0].kp - 3.67) < 0.001)
        #expect(abs(parsedFcst[1].kp - 4.33) < 0.001)
        #expect(abs(parsedFcst[2].kp - 4.67) < 0.001)

        // 2. 3-day-forecast.txt parsing & end-of-day-3 backfill without overwriting JSON observed bins
        let threeDayText = """
        :Product: 3-Day Forecast
        :Issued: 2026 Dec 23 1230 UTC
        NOAA Kp index breakdown Dec 23-Dec 25 2026

                     Dec 23       Dec 24       Dec 25
        00-03UT       2.33         3.67         4.33
        03-06UT       2.67         4.00         4.67 (G1)
        06-09UT       3.00         4.33         5.00 (G1)
        09-12UT       3.33         4.67 (G1)    4.33
        12-15UT       3.00         5.33 (G1)    3.67
        15-18UT       3.67         4.67 (G1)    3.33
        18-21UT       4.00         4.00         3.00
        21-00UT       3.67         3.67         2.67
        """
        let refDec23 = SpaceWeatherService.parseUTCDate("2026-12-23 13:00:00")!
        #expect(SpaceWeatherService.needsDay3Backfill(points: parsedFcst, now: refDec23) == true)

        let textPoints = SpaceWeatherService.parseThreeDayForecastText(threeDayText, referenceDate: refDec23)
        #expect(textPoints.count == 24)
        #expect(abs((textPoints.last?.kp ?? 0) - 2.67) < 0.001)

        let merged = SpaceWeatherService.mergeForecastPoints(primary: parsedFcst, backfill: textPoints)
        #expect(merged.count == 24)
        #expect(SpaceWeatherService.needsDay3Backfill(points: merged, now: refDec23) == false)
        // Mid-window gap (e.g. NOAA JSON omitting current day's slots while including Day 3 end) must also trigger backfill
        let gapped = merged.filter { pt in
            pt.time < SpaceWeatherService.parseUTCDate("2026-12-23 18:00:00")!
                || pt.time >= SpaceWeatherService.parseUTCDate("2026-12-24 12:00:00")!
        }
        #expect(SpaceWeatherService.needsDay3Backfill(points: gapped, now: refDec23) == true)
        // Primary observed 12:00 UT point (3.67) must NOT be overwritten by text 3.00
        let noonBin = merged.first(where: { $0.time == parsedFcst[0].time })
        #expect(abs((noonBin?.kp ?? 0) - 3.67) < 0.001)
        #expect(noonBin?.status == "observed")

        // 3. Kp Trend badge classification across Rising, Falling, Sustained, Steady
        func makeSeries(anchor: Date, values: [Double]) -> SpaceWeatherSnapshot {
            let pts = values.enumerated().map { idx, kp in
                KpForecastPoint(time: anchor.addingTimeInterval(Double(idx) * 3 * 3600), kp: kp, status: "predicted")
            }
            return SpaceWeatherSnapshot(fetchedAt: anchor, kpIndex: values[0], sourceName: "NOAA SWPC", forecast: pts)
        }
        let anchor = SpaceWeatherService.parseUTCDate("2026-12-23 12:00:00")!
        let checkNow = anchor.addingTimeInterval(3600) // 13:00 UT inside 12-15 UT bin
        #expect(makeSeries(anchor: anchor, values: [3.0, 3.67, 4.33, 5.0, 5.33]).kpTrend(relativeTo: checkNow) == .rising)
        #expect(makeSeries(anchor: anchor, values: [5.67, 5.0, 4.33, 3.67, 3.33]).kpTrend(relativeTo: checkNow) == .falling)
        #expect(makeSeries(anchor: anchor, values: [4.67, 4.67, 5.0, 4.67, 4.33]).kpTrend(relativeTo: checkNow) == .sustained)
        #expect(makeSeries(anchor: anchor, values: [2.0, 2.33, 2.0, 2.33, 2.0]).kpTrend(relativeTo: checkNow) == .steady)

        // 4. Propagated L1 solar wind parsing (Earth-arrival time_tag + speed + Bz/Bt + Newell coupling)
        let propJSON = """
        [
          ["time_tag","speed","density","temperature","bx","by","bz","bt","vx","vy","vz","propagated_time_tag"],
          ["2026-12-23 18:00:00.000","540.0","6.2","140000","-1.5","2.5","-7.2","7.8","-539.0","10.0","-5.0","2026-12-23 18:45:00.000"],
          ["2026-12-23 18:10:00.000","560.0","6.8","150000","-1.8","3.0","-8.4","9.1","-558.0","12.0","-6.0","2026-12-23 18:55:00.000"]
        ]
        """.data(using: .utf8)!
        let earthNow = SpaceWeatherService.parseUTCDate("2026-12-23 19:00:00")!
        let propReading = SpaceWeatherService.parsePropagatedSolarWind(from: propJSON, now: earthNow)
        #expect(propReading != nil)
        #expect(propReading?.isPropagated == true)
        #expect(propReading?.time == SpaceWeatherService.parseUTCDate("2026-12-23 18:55:00.000"))
        #expect(abs((propReading?.bzGsm ?? 0) - (-8.4)) < 0.01)
        #expect(abs((propReading?.bzRollingAvg ?? 0) - (-7.8)) < 0.01)
        #expect(abs((propReading?.speedKms ?? 0) - 550.0) < 1.0)
        #expect((propReading?.newellCoupling ?? 0) > 12_000)

        // Northward Bz produces much lower Newell coupling than southward Bz at identical speed & Bt
        let southCoupling = SpaceWeatherService.computeNewellCoupling(speedKms: 550, byNt: 2.0, bzNt: -8.0, btNt: 8.2) ?? 0
        let northCoupling = SpaceWeatherService.computeNewellCoupling(speedKms: 550, byNt: 2.0, bzNt: 8.0, btNt: 8.2) ?? 0
        #expect(southCoupling > 12_000)
        #expect(northCoupling < 1_000)
    }

    @Test func alertPreferencesDecodesLegacyJsonWithoutManualAuroraThresholds() throws {
        let legacyJSON = """
        {
          "meteorShowerAlerts": true,
          "clearSkyAlerts": false,
          "auroraAlerts": true,
          "minClearSkyScore": 78,
          "minAuroraKp": 4.5,
          "maxAuroraCloudCoverPercent": 60
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AlertPreferences.self, from: legacyJSON)
        #expect(decoded.meteorShowerAlerts == true)
        #expect(decoded.clearSkyAlerts == false)
        #expect(decoded.auroraAlerts == true)
        #expect(decoded.minClearSkyScore == 78)
    }

    @Test func filterAndIntegrationRecommendersHonorActiveRigSpecs() {
        let m42 = CelestialTarget(
            id: "M42", catalogID: "M42", name: "Orion Nebula", constellation: "Ori",
            category: .nebula, openNGCType: "HII", rightAscensionHours: 5.588, declinationDegrees: -5.391,
            magnitude: 4.0, widthArcmin: 85, heightArcmin: 60, recommendedFilter: .dualBand
        )
        let broadbandOnlyRig = RigProfile(
            id: "rig-broadband", name: "RedCat 51 + OSC",
            apertureMm: 51, focalLengthMm: 250, sensorWidthMm: 23.5, sensorHeightMm: 15.6,
            builtInFilters: ["Optolong L-Pro"], mountMode: .equatorial,
            supportsDualMode: false, activeOpticsMode: .telephoto
        )
        let customNarrowbandRig = RigProfile(
            id: "rig-nb", name: "Askar 103APO",
            apertureMm: 103, focalLengthMm: 535, sensorWidthMm: 23.5, sensorHeightMm: 15.6,
            builtInFilters: ["UV/IR-Cut", "Optolong L-eXtreme"], mountMode: .equatorial,
            supportsDualMode: false, activeOpticsMode: .telephoto
        )

        let bbRec = FilterRecommendation.recommend(
            for: m42, moonIllumination: 0.70, moonSeparationDegrees: 50, rig: broadbandOnlyRig
        )
        #expect(bbRec.choice == .uvIrCut)
        #expect(bbRec.displayName == "Optolong L-Pro")
        #expect(bbRec.isBuiltInOnRig == true)

        let nbRec = FilterRecommendation.recommend(
            for: m42, moonIllumination: 0.70, moonSeparationDegrees: 50, rig: customNarrowbandRig
        )
        #expect(nbRec.choice == .dualBand)
        #expect(nbRec.displayName == "Optolong L-eXtreme")
        #expect(nbRec.isBuiltInOnRig == true)

        // Aperture scaling: 103mm f/5.2 vs 50mm f/5.2 on faint galaxy -> larger aperture requires less/equal integration
        let faintGalaxy = CelestialTarget(
            id: "NGC 891", catalogID: "NGC 891", name: "Silver Sliver", constellation: "And",
            category: .galaxy, openNGCType: "G", rightAscensionHours: 2.37, declinationDegrees: 42.35,
            magnitude: 10.0, surfaceBrightnessB: 23.8, widthArcmin: 13.5, heightArcmin: 2.5,
            recommendedFilter: .uvIrCut
        )
        let smallApRec = IntegrationRecommender.recommend(for: faintGalaxy, bortleClass: 5, rig: .seestarS50Pro)
        let largeApRec = IntegrationRecommender.recommend(for: faintGalaxy, bortleClass: 5, rig: customNarrowbandRig)
        #expect(largeApRec.recommendedMinutes <= smallApRec.recommendedMinutes)
        #expect(largeApRec.reasonLine.contains("103mm"))
    }

    @Test func forecastCacheInvalidatesWhenGPSMovesToDifferentCity() async {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("astro_gps_move_cache_test_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let cache = ForecastCache(fileURL: tempURL)
        let now = Date()
        let forecast = WeatherForecast(
            fetchedAt: now, sourceName: "Open-Meteo", elevationMeters: 2100,
            hourly: [], daily: [], spaceWeather: nil, sevenTimerAvailable: false
        )
        let flagstaffGPS = ObservingLocation(
            id: "current-gps", name: "Flagstaff, AZ", latitude: 35.1983, longitude: -111.6513,
            elevationMeters: 2100, bortleClass: 4, isCurrentLocation: true
        )
        let nearbyFlagstaffGPS = ObservingLocation(
            id: "current-gps", name: "Flagstaff, AZ", latitude: 35.1990, longitude: -111.6520,
            elevationMeters: 2100, bortleClass: 4, isCurrentLocation: true
        )
        let nanaimoGPS = ObservingLocation(
            id: "current-gps", name: "Nanaimo, BC", latitude: 49.1700, longitude: -123.9400,
            elevationMeters: 30, bortleClass: 5, isCurrentLocation: true
        )

        await cache.save(
            forecast,
            for: flagstaffGPS.id,
            astroNightEndUTC: now.addingTimeInterval(6 * 3600),
            latitude: flagstaffGPS.latitude,
            longitude: flagstaffGPS.longitude
        )
        let sameCityHit = await cache.load(for: nearbyFlagstaffGPS)
        #expect(sameCityHit != nil)

        let movedCityMiss = await cache.load(for: nanaimoGPS)
        #expect(movedCityMiss == nil)
    }

    @Test func locationNameResolverHandlesBroadRegionsAndNeverReturnsBlank() {
        // Region/territory with empty cityWithContext & nil cityName (e.g., Nunavut / Alaska)
        let nunavut = LocationNameResolver.resolveDisplayName(
            mapItemName: "Nunavut",
            cityWithContext: "",
            cityName: nil,
            regionName: "Canada",
            shortAddress: "",
            fullAddress: "Nunavut, Canada",
            completionTitle: "Nunavut",
            completionSubtitle: "Canada",
            fallbackQuery: "Nunavut",
            isPointOfInterest: false,
            latitude: 64.28,
            longitude: -95.30
        )
        #expect(nunavut == "Nunavut, Canada")
        #expect(LocationNameResolver.isBroadRegion(cityName: nil, isPointOfInterest: false, latitudeDelta: 18.0, longitudeDelta: 24.0) == true)

        // Alaska with nil mapItem.name falls back cleanly to completion title + subtitle
        let alaska = LocationNameResolver.resolveDisplayName(
            mapItemName: "   ",
            cityWithContext: nil,
            cityName: nil,
            regionName: "United States",
            shortAddress: nil,
            fullAddress: nil,
            completionTitle: "Alaska",
            completionSubtitle: "United States",
            fallbackQuery: "Alaska",
            isPointOfInterest: false,
            latitude: 64.20,
            longitude: -149.49
        )
        #expect(alaska == "Alaska, United States")

        // City prefers cityWithContext and is not a broad region
        let nanaimo = LocationNameResolver.resolveDisplayName(
            mapItemName: "Nanaimo",
            cityWithContext: "Nanaimo, BC",
            cityName: "Nanaimo",
            regionName: "Canada",
            shortAddress: "Nanaimo, BC",
            fullAddress: "Nanaimo, BC, Canada",
            completionTitle: "Nanaimo",
            completionSubtitle: "BC, Canada",
            isPointOfInterest: false,
            latitude: 49.17,
            longitude: -123.94
        )
        #expect(nanaimo == "Nanaimo, BC")
        #expect(LocationNameResolver.isBroadRegion(cityName: "Nanaimo", isPointOfInterest: false, latitudeDelta: 0.15, longitudeDelta: 0.2) == false)

        // All metadata empty -> coordinate fallback (guaranteed never blank)
        let coordFallback = LocationNameResolver.resolveDisplayName(
            mapItemName: "",
            cityWithContext: "",
            cityName: "",
            regionName: "",
            shortAddress: "",
            fullAddress: "",
            completionTitle: "",
            completionSubtitle: "",
            fallbackQuery: "",
            isPointOfInterest: false,
            latitude: 64.28,
            longitude: -95.30
        )
        #expect(!coordFallback.isEmpty)
        #expect(coordFallback.contains("64.28"))
    }

    @Test @MainActor func unstarredSearchSitesStayEphemeralAndUnstarringRemovesDiskCache() async throws {
        let savedActiveBefore = UserDefaults.standard.data(forKey: "AstroPlanner.activeLocation.v2")
        let savedListBefore = UserDefaults.standard.data(forKey: "AstroPlanner.savedLocations.v2")
        defer {
            if let savedActiveBefore {
                UserDefaults.standard.set(savedActiveBefore, forKey: "AstroPlanner.activeLocation.v2")
            } else {
                UserDefaults.standard.removeObject(forKey: "AstroPlanner.activeLocation.v2")
            }
            if let savedListBefore {
                UserDefaults.standard.set(savedListBefore, forKey: "AstroPlanner.savedLocations.v2")
            } else {
                UserDefaults.standard.removeObject(forKey: "AstroPlanner.savedLocations.v2")
            }
        }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("astro_star_save_test_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let cache = ForecastCache(fileURL: tempURL)
        let mock = MockWeatherService(profile: .clearNight)
        let vm = DashboardViewModel(
            weatherService: mock,
            cache: cache,
            locationSwitchDebounceMs: 20
        )

        let initialSavedCount = vm.savedLocations.count
        let nunavut = ObservingLocation(
            id: "place-64.280--95.300",
            name: "Nunavut, Canada",
            latitude: 64.280,
            longitude: -95.300,
            elevationMeters: nil,
            bortleClass: 1,
            isCurrentLocation: false,
            isBroadRegion: true
        )
        let alaska = ObservingLocation(
            id: "place-64.200--149.490",
            name: "Alaska, United States",
            latitude: 64.200,
            longitude: -149.490,
            elevationMeters: nil,
            bortleClass: 1,
            isCurrentLocation: false,
            isBroadRegion: true
        )

        // 1. Selecting an unstarred searched site must NOT add it to savedLocations
        vm.selectLocation(nunavut)
        #expect(vm.activeLocation.id == nunavut.id)
        #expect(vm.isLocationSaved(nunavut) == false)
        #expect(vm.savedLocations.count == initialSavedCount)

        // Wait for live refresh to settle and cache active site
        let deadline1 = Date().addingTimeInterval(3.0)
        while Date() < deadline1 {
            if vm.snapshot?.location.id == nunavut.id, !vm.dashboard.isRefreshing { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(vm.savedLocations.count == initialSavedCount)

        // 2. Switching to another unstarred site prunes the previous unstarred site from disk cache
        vm.selectLocation(alaska)
        let deadline2 = Date().addingTimeInterval(3.0)
        while Date() < deadline2 {
            if vm.snapshot?.location.id == alaska.id, !vm.dashboard.isRefreshing { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let prunedNunavutDisk = await cache.load(for: nunavut.id)
        #expect(prunedNunavutDisk == nil)
        #expect(vm.savedLocations.count == initialSavedCount)

        // 3. Explicitly starring Alaska saves it and persists its disk cache; unstarring deletes both cleanly
        vm.starLocation(alaska)
        #expect(vm.isLocationSaved(alaska) == true)
        #expect(vm.savedLocations.contains(where: { $0.id == alaska.id }))
        try await Task.sleep(for: .milliseconds(120))
        let starredDisk = await cache.load(for: alaska.id)
        #expect(starredDisk != nil)

        vm.unstarLocation(alaska)
        #expect(vm.isLocationSaved(alaska) == false)
        #expect(!vm.savedLocations.contains(where: { $0.id == alaska.id }))
        try await Task.sleep(for: .milliseconds(120))
        let removedDisk = await cache.load(for: alaska.id)
        #expect(removedDisk == nil)
    }
}

struct AuroraStormAndSolarWindTests {
    @Test func noaaScalesCurrentGScaleParsesKeyZeroWithNullForecastFields() {
        let quietPayload = """
        {
          "-1": {"DateStamp":"2026-12-23","TimeStamp":"23:59:00","R":{"Scale":"0","Text":"none"},"S":{"Scale":"0","Text":"none"},"G":{"Scale":"1","Text":"minor"}},
          "0":  {"DateStamp":"2026-12-24","TimeStamp":"03:55:00","R":{"Scale":"0","Text":"none","MinorProb":null,"MajorProb":null},"S":{"Scale":"0","Text":"none","Prob":null},"G":{"Scale":"0","Text":"none"}},
          "1":  {"DateStamp":"2026-12-24","TimeStamp":"00:00:00","R":{"Scale":null,"Text":null,"MinorProb":"5","MajorProb":"1"},"S":{"Scale":null,"Text":null,"Prob":"1"},"G":{"Scale":"1","Text":"minor"}},
          "2":  {"DateStamp":"2026-12-25","TimeStamp":"00:00:00","R":{"Scale":null,"Text":null,"MinorProb":"5","MajorProb":"1"},"S":{"Scale":null,"Text":null,"Prob":"1"},"G":{"Scale":"2","Text":"moderate"}}
        }
        """.data(using: .utf8)!

        let quiet = SpaceWeatherService.parseNoaaCurrentGScale(from: quietPayload)
        #expect(quiet != nil)
        #expect(quiet?.scale == 0)
        #expect(quiet?.text == "none")
        #expect(quiet?.observedAt != nil)

        let stormPayload = """
        {
          "0": {"DateStamp":"2026-12-24","TimeStamp":"04:15:00","R":{"Scale":null,"Text":null},"S":{"Scale":null,"Text":null},"G":{"Scale":"2","Text":"moderate"}},
          "1": {"DateStamp":"2026-12-25","TimeStamp":"00:00:00","R":{"Scale":null,"Text":null},"S":{"Scale":null,"Text":null},"G":{"Scale":"1","Text":"minor"}}
        }
        """.data(using: .utf8)!

        let storm = SpaceWeatherService.parseNoaaCurrentGScale(from: stormPayload)
        #expect(storm?.scale == 2)
        #expect(storm?.text == "moderate")
    }

    @Test func activeStormBannerVisibilityTriggerRespectsKpAndNoaaScale() {
        let now = Date()

        // 1. Quiet Kp (< 4.67) and G0/nil NOAA scale -> banner completely hidden (`activeStorm == nil`)
        let quiet = SpaceWeatherSnapshot(fetchedAt: now, kpIndex: 4.33, sourceName: "NOAA SWPC", noaaGScale: 0)
        #expect(quiet.activeStorm == nil)

        let quietNilScale = SpaceWeatherSnapshot(fetchedAt: now, kpIndex: 3.67, sourceName: "NOAA SWPC", noaaGScale: nil)
        #expect(quietNilScale.activeStorm == nil)

        // 2. Live Kp 4.67 (5−) triggers G1 Minor Storm even if noaa-scales.json lags at G0
        let kpG1 = SpaceWeatherSnapshot(fetchedAt: now, kpIndex: 4.67, sourceName: "NOAA SWPC", noaaGScale: 0)
        #expect(kpG1.activeStorm?.scale == 1)
        #expect(kpG1.activeStorm?.code == "G1")
        #expect(kpG1.activeStorm?.title == "G1 Minor Storm")

        // 3. Official NOAA G2 scale triggers G2 even if live Kp is lower
        let swpcG2 = SpaceWeatherSnapshot(fetchedAt: now, kpIndex: 4.33, sourceName: "NOAA SWPC", noaaGScale: 2)
        #expect(swpcG2.activeStorm?.scale == 2)
        #expect(swpcG2.activeStorm?.title == "G2 Moderate Storm")

        // 4. Takes the higher of Kp G-scale vs noaa-scales.json G-scale
        let higherFromKp = SpaceWeatherSnapshot(fetchedAt: now, kpIndex: 7.0, sourceName: "NOAA SWPC", noaaGScale: 1)
        #expect(higherFromKp.activeStorm?.scale == 3)
        #expect(higherFromKp.activeStorm?.title == "G3 Strong Storm")

        let higherFromNoaa = SpaceWeatherSnapshot(fetchedAt: now, kpIndex: 5.0, sourceName: "NOAA SWPC", noaaGScale: 4)
        #expect(higherFromNoaa.activeStorm?.scale == 4)
        #expect(higherFromNoaa.activeStorm?.title == "G4 Severe Storm")

        // 5. Subtitle conveys Kp + live local relevance (cloudy override)
        let calgary = ObservingLocation(
            id: "calgary",
            name: "Calgary, AB",
            latitude: 51.0447,
            longitude: -114.0719,
            elevationMeters: 1045,
            bortleClass: 6,
            isCurrentLocation: false
        )
        let nightDate = ISO8601DateFormatter().date(from: "2026-12-24T06:00:00Z")!
        let overcast = [
            HourlyWeatherPoint(
                date: nightDate,
                cloudCoverTotal: 90, cloudCoverLow: 80, cloudCoverMid: 60, cloudCoverHigh: 40,
                temperatureC: -5, relativeHumidity: 80, dewPointC: -7,
                windSpeedKph: 10, windGustsKph: 15, visibilityMeters: 10000,
                precipitationProbability: 10, seeingIndex: 2, transparencyIndex: 2
            )
        ]
        let visibility = LocalAuroraVisibility.evaluate(
            spaceWeather: kpG1,
            location: calgary,
            hourly: overcast,
            now: nightDate,
            timeZone: TimeZone(identifier: "America/Edmonton")
        )
        let subtitle = kpG1.activeStormSubtitle(visibility: visibility)
        #expect(subtitle == "Kp 4.7 · Cloudy here right now")
    }

    @Test func rtswActiveSpacecraftSelectionAndL1TransitCalculation() {
        // Descending array matching live NOAA SWPC order, with a newer inactive IMAP/ACE row
        let magJSON = """
        [
          {"time_tag": "2026-12-24T03:55:00", "active": false, "source": "IMAP",   "bt": 99.0,  "bz_gsm": 12.0},
          {"time_tag": "2026-12-24T03:53:00", "active": true,  "source": "SOLAR1", "bt": 14.33, "bz_gsm": -7.14},
          {"time_tag": "2026-12-24T03:52:00", "active": true,  "source": "SOLAR1", "bt": 13.80, "bz_gsm": -6.20},
          {"time_tag": "2026-12-24T03:54:00", "active": false, "source": "ACE",    "bt": 2.0,   "bz_gsm": 1.5}
        ]
        """.data(using: .utf8)!

        let mag = SpaceWeatherService.parseRTSWMagLatest(from: magJSON)
        #expect(mag != nil)
        #expect(mag?.spacecraft == "SOLAR1")
        #expect(abs((mag?.bzGsm ?? 0) - (-7.14)) < 0.001)
        #expect(abs((mag?.bt ?? 0) - 14.33) < 0.001)

        let windJSON = """
        [
          {"time_tag": "2026-12-24T03:55:00", "active": false, "source": "ACE",    "proton_speed": 310.0, "proton_density": 1.2},
          {"time_tag": "2026-12-24T03:53:00", "active": true,  "source": "SOLAR1", "proton_speed": 528.9, "proton_density": 5.14},
          {"time_tag": "2026-12-24T03:51:00", "active": true,  "source": "SOLAR1", "proton_speed": 505.0, "proton_density": 4.80}
        ]
        """.data(using: .utf8)!

        let wind = SpaceWeatherService.parseRTSWWindLatest(from: windJSON)
        #expect(wind != nil)
        #expect(wind?.spacecraft == "SOLAR1")
        #expect(abs((wind?.speedKms ?? 0) - 528.9) < 0.001)
        #expect(abs((wind?.densityPcm3 ?? 0) - 5.14) < 0.001)

        // Fallback when no row is flagged active
        let noActiveWindJSON = """
        [
          {"time_tag": "2026-12-24T03:50:00", "active": false, "source": "DSCOVR", "proton_speed": 410.0, "proton_density": 6.0},
          {"time_tag": "2026-12-24T03:52:00", "active": false, "source": "DSCOVR", "proton_speed": 425.0, "proton_density": 7.5}
        ]
        """.data(using: .utf8)!
        let fallbackWind = SpaceWeatherService.parseRTSWWindLatest(from: noActiveWindJSON)
        #expect(fallbackWind?.spacecraft == "DSCOVR")
        #expect(abs((fallbackWind?.speedKms ?? 0) - 425.0) < 0.001)

        // L1 -> Earth transit calculation + spacecraft normalization + summary line
        let liveSnapshot = LiveSolarWindSnapshot(
            bzGsm: mag?.bzGsm,
            bt: mag?.bt,
            speedKms: wind?.speedKms,
            densityPcm3: wind?.densityPcm3,
            magObservedAt: mag?.time,
            windObservedAt: wind?.time,
            magSpacecraft: mag?.spacecraft,
            windSpacecraft: wind?.spacecraft
        )
        #expect(liveSnapshot.spacecraftDisplayName == "SOLAR-1")
        #expect(liveSnapshot.bzStatusLabel == "Favorable")
        #expect(liveSnapshot.speedStatusLabel == "Elevated")
        #expect(liveSnapshot.densityStatusLabel == "Normal")
        // 1,500,000 / 528.9 / 60 = 47.26 -> 47 min
        #expect(liveSnapshot.estimatedArrivalMinutes == 47)
        #expect(liveSnapshot.summaryLine.contains("~47 min L1 → Earth"))

        // Clamping checks for extreme speeds
        #expect(LiveSolarWindSnapshot.estimatedL1TransitMinutes(speedKms: 2500.0) == 15)
        #expect(LiveSolarWindSnapshot.estimatedL1TransitMinutes(speedKms: 150.0) == 120)
        #expect(LiveSolarWindSnapshot.estimatedL1TransitMinutes(speedKms: nil) == nil)
    }

    @Test func threeDayOutlookAggregatesLocalTimezoneMinMaxAndPeakSeverity() {
        let mst = TimeZone(secondsFromGMT: -7 * 3600)!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = mst

        // Reference: Dec 23, 2026 at 8:00 PM local (MST)
        let ref = cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 20, minute: 0))!

        func localPoint(day: Int, hour: Int, kp: Double, status: String = "predicted") -> KpForecastPoint {
            let d = cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: 0))!
            return KpForecastPoint(time: d, kp: kp, status: status)
        }

        let points: [KpForecastPoint] = [
            // Day 1 (Dec 23 local): min 1.67, max 4.33 -> Active
            localPoint(day: 23, hour: 11, kp: 1.67, status: "observed"),
            localPoint(day: 23, hour: 17, kp: 3.33, status: "observed"),
            localPoint(day: 23, hour: 23, kp: 4.33, status: "predicted"),
            // Day 2 (Dec 24 local): min 2.33, max 5.67 -> G2
            localPoint(day: 24, hour: 2, kp: 4.67),
            localPoint(day: 24, hour: 8, kp: 5.67),
            localPoint(day: 24, hour: 20, kp: 2.33),
            // Day 3 (Dec 25 local): min 1.00, max 2.67 -> Quiet
            localPoint(day: 25, hour: 5, kp: 2.67),
            localPoint(day: 25, hour: 14, kp: 1.00)
        ]

        let outlook = SpaceWeatherSnapshot.threeDayOutlook(
            from: points,
            referenceDate: ref,
            timeZone: mst
        )

        #expect(outlook.count == 3)
        #expect(abs(outlook[0].minKp - 1.67) < 0.001)
        #expect(abs(outlook[0].maxKp - 4.33) < 0.001)
        #expect(outlook[0].peakStatus == .active)
        #expect(outlook[0].peakStatus.outlookLabel == "Active")

        #expect(abs(outlook[1].minKp - 2.33) < 0.001)
        #expect(abs(outlook[1].maxKp - 5.67) < 0.001)
        #expect(outlook[1].peakStatus == .g2Moderate)
        #expect(outlook[1].peakStatus.outlookLabel == "G2")

        #expect(abs(outlook[2].minKp - 1.00) < 0.001)
        #expect(abs(outlook[2].maxKp - 2.67) < 0.001)
        #expect(outlook[2].peakStatus == .quiet)
        #expect(outlook[2].peakStatus.outlookLabel == "Quiet")
    }

    @Test func dynamicG1ThroughG5LabelMappingAndHighSeverityBulletins() {
        // Dynamic G1–G5 official label mapping
        let expected: [(Int, String)] = [
            (1, "G1 Minor"),
            (2, "G2 Moderate"),
            (3, "G3 Strong"),
            (4, "G4 Severe"),
            (5, "G5 Extreme")
        ]
        for (scale, label) in expected {
            let storm = ActiveGeomagneticStorm(scale: scale)
            #expect(storm?.gLabel == label)
        }
        #expect(ActiveGeomagneticStorm(scale: 0) == nil)
        #expect(ActiveGeomagneticStorm(scale: 6) == nil)

        // Parse ALTK08 (G4), ALTK09 (G5), WARK07 with body "NOAA Scale: G4 - Severe", WATA50 (G3), WATA99 (G4/G5)
        let now = ISO8601DateFormatter().date(from: "2026-12-24T22:15:00Z")!
        let json = """
        [
          {
            "product_id": "K09A",
            "issue_datetime": "2026-12-24 21:30:00.000",
            "message": "Space Weather Message Code: ALTK09\\r\\nSerial Number: 101\\r\\nIssue Time: 2026 Dec 24 2130 UTC\\r\\n\\r\\nALERT: Geomagnetic K-index of 9\\nThreshold Reached: 2026 Dec 24 2125 UTC\\nSynoptic Period: 2100-2400 UTC\\nNOAA Scale: G5 - Extreme"
          },
          {
            "product_id": "K08A",
            "issue_datetime": "2026-12-24 21:15:00.000",
            "message": "Space Weather Message Code: ALTK08\\r\\nSerial Number: 201\\r\\nIssue Time: 2026 Dec 24 2115 UTC\\r\\n\\r\\nALERT: Geomagnetic K-index of 8\\nThreshold Reached: 2026 Dec 24 2110 UTC\\nSynoptic Period: 2100-2400\\nNOAA Scale: G4 - Severe"
          },
          {
            "product_id": "K07W",
            "issue_datetime": "2026-12-24 20:00:00.000",
            "message": "Space Weather Message Code: WARK07\\r\\nSerial Number: 301\\r\\nIssue Time: 2026 Dec 24 2000 UTC\\r\\n\\r\\nWARNING: Geomagnetic K-index of 7 or greater expected\\nValid From: 2026 Dec 24 2000 UTC\\nValid To: 2026 Dec 25 0600 UTC\\nNOAA Scale: G4 - Severe"
          },
          {
            "product_id": "A99F",
            "issue_datetime": "2026-12-24 12:00:00.000",
            "message": "Space Weather Message Code: WATA99\\r\\nSerial Number: 401\\r\\nIssue Time: 2026 Dec 24 1200 UTC\\r\\n\\r\\nWATCH: Geomagnetic Storm Category G4 or Greater Predicted\\nHighest Storm Level Predicted by Day:\\nDec 24:  G4 (Severe)   Dec 25:  G5 (Extreme)   Dec 26:  None (Below G1)\\nTHIS SUPERSEDES ANY/ALL PRIOR WATCHES IN EFFECT"
          },
          {
            "product_id": "A50F",
            "issue_datetime": "2026-12-23 12:00:00.000",
            "message": "Space Weather Message Code: WATA50\\r\\nSerial Number: 400\\r\\nIssue Time: 2026 Dec 23 1200 UTC\\r\\n\\r\\nWATCH: Geomagnetic Storm Category G3 Predicted\\nHighest Storm Level Predicted by Day:\\nDec 24:  G3 (Strong)   Dec 25:  G2 (Moderate)\\nTHIS SUPERSEDES ANY/ALL PRIOR WATCHES IN EFFECT"
          }
        ]
        """.data(using: .utf8)!

        let bulletins = SpaceWeatherService.parseActiveGeomagneticBulletins(from: json, now: now)
        // WATA50 must be superseded by newer WATA99 -> 4 active bulletins total
        #expect(bulletins.count == 4)

        let alt9 = bulletins.first(where: { $0.messageCode == "ALTK09" })
        #expect(alt9?.gScale == 5)
        #expect(alt9?.shortTitle(at: now) == "G5 Extreme Storm Alert")

        let alt8 = bulletins.first(where: { $0.messageCode == "ALTK08" })
        #expect(alt8?.gScale == 4)
        #expect(alt8?.shortTitle(at: now) == "G4 Severe Storm Alert")

        let war7 = bulletins.first(where: { $0.messageCode == "WARK07" })
        #expect(war7?.gScale == 4)
        #expect(war7?.shortTitle(at: now) == "G4 Severe Storm Warning")

        // Only WATA99 survives (supersedes WATA50)
        #expect(bulletins.contains(where: { $0.messageCode == "WATA50" }) == false)
        let watch99 = bulletins.first(where: { $0.messageCode == "WATA99" })
        #expect(watch99?.gScale == 5)
        #expect(watch99?.watchDayLevels.map(\.gScale) == [4, 5, 0])
    }

    @Test func perDayWatchParsingSkipsNoneBelowG1AndMatchesLocalAstroNight() {
        let json = """
        [
          {
            "product_id": "A50F",
            "issue_datetime": "2026-12-22 05:38:54.130",
            "message": "Space Weather Message Code: WATA50\\r\\nSerial Number: 1146\\r\\nIssue Time: 2026 Dec 22 0538 UTC\\r\\n\\r\\nWATCH: Geomagnetic Storm Category G3 Predicted\\nHighest Storm Level Predicted by Day:\\nDec 23 :  None (Below G1)   Dec 24:  G3 (Strong)   Dec 25:  None (Below G1)\\nTHIS SUPERSEDES ANY/ALL PRIOR WATCHES IN EFFECT"
          }
        ]
        """.data(using: .utf8)!

        // Daytime Dec 23 UTC with an astro night still entirely on Dec 23 UTC -> must be 0 (None Below G1)
        let morningDec23 = ISO8601DateFormatter().date(from: "2026-12-23T12:00:00Z")!
        let bulletins = SpaceWeatherService.parseActiveGeomagneticBulletins(from: json, now: morningDec23)
        #expect(bulletins.count == 1)
        let watch = bulletins[0]
        #expect(watch.watchDayLevels.count == 3)
        #expect(watch.watchDayLevels[0].gScale == 0)
        #expect(watch.watchDayLevels[1].gScale == 3)
        #expect(watch.watchDayLevels[2].gScale == 0)

        let dec23OnlyNight = DateInterval(
            start: ISO8601DateFormatter().date(from: "2026-12-23T17:00:00Z")!,
            end: ISO8601DateFormatter().date(from: "2026-12-23T23:30:00Z")!
        )
        #expect(watch.watchScale(coveringTodayOrNight: dec23OnlyNight, now: morningDec23) == 0)

        // Local evening astro night spanning Dec 24 01:00 UTC -> Dec 24 13:00 UTC overlaps Dec 24 (G3)!
        let northAmericaNight = DateInterval(
            start: ISO8601DateFormatter().date(from: "2026-12-24T01:00:00Z")!,
            end: ISO8601DateFormatter().date(from: "2026-12-24T13:00:00Z")!
        )
        #expect(watch.watchScale(coveringTodayOrNight: northAmericaNight, now: morningDec23) == 3)
    }

    @Test func cancellationsExtensionsSummariesAndSynopticPeriodMidnightRollover() {
        let nowInsideSynoptic = ISO8601DateFormatter().date(from: "2026-12-23T23:30:00Z")!
        let nowPastMidnight = ISO8601DateFormatter().date(from: "2026-12-24T00:05:00Z")!

        let json = """
        [
          {
            "product_id": "K05W",
            "issue_datetime": "2026-12-23 22:00:00.000",
            "message": "Space Weather Message Code: WARK05\\r\\nSerial Number: 2280\\r\\nIssue Time: 2026 Dec 23 2200 UTC\\r\\n\\r\\nEXTENDED WARNING: Geomagnetic K-index of 5 expected\\nExtension to Serial Number: 2279\\nValid From: 2026 Dec 23 1713 UTC\\nNow Valid Until: 2026 Dec 24 0900 UTC\\nNOAA Scale: G1 - Minor"
          },
          {
            "product_id": "K05W",
            "issue_datetime": "2026-12-23 17:14:00.000",
            "message": "Space Weather Message Code: WARK05\\r\\nSerial Number: 2279\\r\\nIssue Time: 2026 Dec 23 1714 UTC\\r\\n\\r\\nWARNING: Geomagnetic K-index of 5 expected\\nValid From: 2026 Dec 23 1713 UTC\\nValid To: 2026 Dec 24 0300 UTC\\nNOAA Scale: G1 - Minor"
          },
          {
            "product_id": "K06W",
            "issue_datetime": "2026-12-23 21:00:00.000",
            "message": "Space Weather Message Code: WARK06\\r\\nSerial Number: 901\\r\\nIssue Time: 2026 Dec 23 2100 UTC\\r\\n\\r\\nCANCEL WARNING: Geomagnetic K-index of 6 expected\\nCancel Serial Number: 900\\nOriginal Issue Time: 2026 Dec 23 2000 UTC"
          },
          {
            "product_id": "K06W",
            "issue_datetime": "2026-12-23 20:00:00.000",
            "message": "Space Weather Message Code: WARK06\\r\\nSerial Number: 900\\r\\nIssue Time: 2026 Dec 23 2000 UTC\\r\\n\\r\\nWARNING: Geomagnetic K-index of 6 expected\\nValid From: 2026 Dec 23 2000 UTC\\nValid To: 2026 Dec 24 0600 UTC\\nNOAA Scale: G2 - Moderate"
          },
          {
            "product_id": "K05A",
            "issue_datetime": "2026-12-23 21:20:00.000",
            "message": "Space Weather Message Code: ALTK05\\r\\nSerial Number: 2066\\r\\nIssue Time: 2026 Dec 23 2120 UTC\\r\\n\\r\\nALERT: Geomagnetic K-index of 5\\nThreshold Reached: 2026 Dec 23 2115 UTC\\nSynoptic Period: 2100-2400 UTC\\nNOAA Scale: G1 - Minor"
          },
          {
            "product_id": "K04A",
            "issue_datetime": "2026-12-23 21:10:00.000",
            "message": "Space Weather Message Code: ALTK04\\r\\nSerial Number: 2705\\r\\nIssue Time: 2026 Dec 23 2110 UTC\\r\\n\\r\\nALERT: Geomagnetic K-index of 4\\nThreshold Reached: 2026 Dec 23 2105 UTC\\nSynoptic Period: 2100-2400"
          },
          {
            "product_id": "SUM1",
            "issue_datetime": "2026-12-23 21:05:00.000",
            "message": "Space Weather Message Code: SUMK05\\r\\nSerial Number: 10\\r\\nIssue Time: 2026 Dec 23 2105 UTC\\r\\n\\r\\nSUMMARY: Geomagnetic K-index of 5"
          },
          {
            "product_id": "K04W",
            "issue_datetime": "2026-12-23 20:00:00.000",
            "message": "Space Weather Message Code: WARK04\\r\\nSerial Number: 5472\\r\\nIssue Time: 2026 Dec 23 2000 UTC\\r\\n\\r\\nWARNING: Geomagnetic K-index of 4 expected\\nValid From: 2026 Dec 23 2000 UTC\\nValid To: 2026 Dec 24 0600 UTC"
          }
        ]
        """.data(using: .utf8)!

        let activeAt2330 = SpaceWeatherService.parseActiveGeomagneticBulletins(from: json, now: nowInsideSynoptic)
        // Cancelled WARK06 (900 & 901), superseded WARK05 (2279), ALTK04, and SUMK05 are all dropped!
        #expect(activeAt2330.contains(where: { $0.serialNumber == 900 || $0.serialNumber == 901 }) == false)
        #expect(activeAt2330.contains(where: { $0.serialNumber == 2279 }) == false)
        #expect(activeAt2330.contains(where: { $0.messageCode == "ALTK04" || $0.messageCode == "SUMK05" }) == false)

        // Extended WARK05 (2280) survives with Now Valid Until: 2026 Dec 24 0900 UTC
        let extWar = activeAt2330.first(where: { $0.serialNumber == 2280 })
        #expect(extWar?.isExtended == true)
        #expect(extWar?.validUntil == ISO8601DateFormatter().date(from: "2026-12-24T09:00:00Z"))

        // Synoptic Period 2100-2400 UTC converts 2400 -> Dec 24 00:00 UTC and is active at 23:30 UTC
        let alert5 = activeAt2330.first(where: { $0.messageCode == "ALTK05" })
        #expect(alert5?.validFrom == ISO8601DateFormatter().date(from: "2026-12-23T21:00:00Z"))
        #expect(alert5?.validUntil == ISO8601DateFormatter().date(from: "2026-12-24T00:00:00Z"))

        // WARK04 is preserved at gScale == 0 for optional Aurora sheet display
        let war4 = activeAt2330.first(where: { $0.messageCode == "WARK04" })
        #expect(war4?.gScale == 0)

        // Past 2400 (00:05 UTC Dec 24): ALTK05 expires, while extended WARK05 (valid until 09:00 UTC) stays active
        let activeAt0005 = SpaceWeatherService.parseActiveGeomagneticBulletins(from: json, now: nowPastMidnight)
        #expect(activeAt0005.contains(where: { $0.messageCode == "ALTK05" }) == false)
        #expect(activeAt0005.contains(where: { $0.serialNumber == 2280 }) == true)

        // Direct check: omitted trailing "UTC" in Synoptic Period parses identically
        let omittedUTC = SpaceWeatherService.parseSynopticPeriod(
            "2100-2400",
            anchorUTCDate: ISO8601DateFormatter().date(from: "2026-12-23T21:15:00Z")!
        )
        #expect(omittedUTC?.start == ISO8601DateFormatter().date(from: "2026-12-23T21:00:00Z"))
        #expect(omittedUTC?.end == ISO8601DateFormatter().date(from: "2026-12-24T00:00:00Z"))
    }

    @Test func tonightStormBannerThreeStatesQuietStateAndTransientOneMinuteDipStability() {
        let mst = TimeZone(secondsFromGMT: -7 * 3600)!
        let now = ISO8601DateFormatter().date(from: "2026-12-24T04:15:00Z")! // 9:15 PM MST (inside 03:00–06:00 UTC bin)
        let binStart = ISO8601DateFormatter().date(from: "2026-12-24T03:00:00Z")!
        let binEnd = ISO8601DateFormatter().date(from: "2026-12-24T06:00:00Z")!
        let astroNight = DateInterval(
            start: ISO8601DateFormatter().date(from: "2026-12-24T01:00:00Z")!,
            end: ISO8601DateFormatter().date(from: "2026-12-24T13:00:00Z")!
        )
        let calgary = ObservingLocation(
            id: "calgary",
            name: "Calgary, AB",
            latitude: 51.0447,
            longitude: -114.0719,
            elevationMeters: 1045,
            bortleClass: 6,
            isCurrentLocation: false
        )
        let clearNight = [
            HourlyWeatherPoint(
                date: now,
                cloudCoverTotal: 10, cloudCoverLow: 0, cloudCoverMid: 5, cloudCoverHigh: 5,
                temperatureC: -4, relativeHumidity: 55, dewPointC: -10,
                windSpeedKph: 8, windGustsKph: 12, visibilityMeters: 24000,
                precipitationProbability: 0, seeingIndex: 4, transparencyIndex: 4
            )
        ]

        // State 1: Warning / Alert (G2 Warning valid until 12:00 UTC = 5:00 AM MST)
        let warningUntil = ISO8601DateFormatter().date(from: "2026-12-24T12:00:00Z")!
        let g2Warning = NoaaGeomagneticBulletin(
            productId: "K06W",
            messageCode: "WARK06",
            serialNumber: 120,
            kind: .warning,
            gScale: 2,
            issueTime: binStart,
            validFrom: binStart,
            validUntil: warningUntil
        )
        let swWarning = SpaceWeatherSnapshot(
            fetchedAt: now,
            kpIndex: 5.67,
            sourceName: "NOAA SWPC",
            forecast: [KpForecastPoint(time: binStart, kp: 5.67, status: "predicted")],
            noaaGScale: 0,
            bulletins: [g2Warning]
        )
        let visWarning = LocalAuroraVisibility.evaluate(spaceWeather: swWarning, location: calgary, hourly: clearNight, now: now, timeZone: mst)
        let banner1 = TonightStormBanner.evaluate(spaceWeather: swWarning, visibility: visWarning, astroNight: astroNight, now: now, timeZone: mst)
        #expect(banner1 != nil)
        #expect(banner1?.storm.scale == 2)
        #expect(banner1?.headline == "G2 Moderate Storm · Warning · Until 5:00 AM")
        #expect(banner1?.subtitle.contains("Kp 5.7") == true)

        // State 2a (Transient 1-min dip to Kp 4.0 during a G1 3-hour window): banner MUST NOT hide or downgrade!
        let swDipG1 = SpaceWeatherSnapshot(
            fetchedAt: now,
            kpIndex: 4.0,
            sourceName: "NOAA SWPC",
            forecast: [KpForecastPoint(time: binStart, kp: 4.67, status: "predicted")],
            noaaGScale: 0,
            bulletins: []
        )
        let visDipG1 = LocalAuroraVisibility.evaluate(spaceWeather: swDipG1, location: calgary, hourly: clearNight, now: now, timeZone: mst)
        let banner2a = TonightStormBanner.evaluate(spaceWeather: swDipG1, visibility: visDipG1, astroNight: astroNight, now: now, timeZone: mst)
        #expect(banner2a?.storm.scale == 1)
        #expect(banner2a?.state == .stormWindow(windowEnd: binEnd, forecastKp: 4.67))
        #expect(banner2a?.headline == "G1 Minor Storm Window · Until 11:00 PM")
        #expect(banner2a?.subtitle.hasPrefix("Live Kp 4.0 · Fcst 4.7") == true)

        // State 2b (Transient 1-min dip to Kp 4.0 during a G3 3-hour window): stays G3 Strong!
        let swDipG3 = SpaceWeatherSnapshot(
            fetchedAt: now,
            kpIndex: 4.0,
            sourceName: "NOAA SWPC",
            forecast: [KpForecastPoint(time: binStart, kp: 7.0, status: "predicted")],
            noaaGScale: 0,
            bulletins: []
        )
        let visDipG3 = LocalAuroraVisibility.evaluate(spaceWeather: swDipG3, location: calgary, hourly: clearNight, now: now, timeZone: mst)
        let banner2b = TonightStormBanner.evaluate(spaceWeather: swDipG3, visibility: visDipG3, astroNight: astroNight, now: now, timeZone: mst)
        #expect(banner2b?.storm.scale == 3)
        #expect(banner2b?.headline == "G3 Strong Storm Window · Until 11:00 PM")
        #expect(banner2b?.subtitle.hasPrefix("Live Kp 4.0 · Fcst 7.0") == true)

        // State 3: Subtle Watch pill (no active alert/warning, quiet current 3h bin, active G2 Watch covering tonight)
        let g2Watch = NoaaGeomagneticBulletin(
            productId: "A30F",
            messageCode: "WATA30",
            serialNumber: 55,
            kind: .watch,
            gScale: 2,
            issueTime: binStart.addingTimeInterval(-3600),
            validFrom: binStart.addingTimeInterval(-3600),
            validUntil: ISO8601DateFormatter().date(from: "2026-12-25T00:00:00Z")!,
            watchDayLevels: [
                NoaaWatchDayLevel(utcYear: 2026, utcMonth: 12, utcDay: 24, gScale: 2)
            ]
        )
        let swWatch = SpaceWeatherSnapshot(
            fetchedAt: now,
            kpIndex: 3.33,
            sourceName: "NOAA SWPC",
            forecast: [
                KpForecastPoint(time: binStart, kp: 3.33, status: "predicted"),
                KpForecastPoint(time: binEnd, kp: 5.67, status: "predicted")
            ],
            noaaGScale: 0,
            bulletins: [g2Watch]
        )
        let visWatch = LocalAuroraVisibility.evaluate(spaceWeather: swWatch, location: calgary, hourly: clearNight, now: now, timeZone: mst)
        let banner3 = TonightStormBanner.evaluate(spaceWeather: swWatch, visibility: visWatch, astroNight: astroNight, now: now, timeZone: mst)
        #expect(banner3?.storm.scale == 2)
        #expect(banner3?.headline == "G2 Moderate Watch · Tonight")
        #expect(banner3?.subtitle == "Live Kp 3.3 · Peak 5.7")

        // State 4: Quiet (including WARK04 K=4 warning which MUST NOT trigger G1–G5 storm banner) -> nil (hidden)
        let warK4 = NoaaGeomagneticBulletin(
            productId: "K04W",
            messageCode: "WARK04",
            serialNumber: 5472,
            kind: .warning,
            gScale: 0,
            issueTime: binStart,
            validFrom: binStart,
            validUntil: warningUntil
        )
        let swQuiet = SpaceWeatherSnapshot(
            fetchedAt: now,
            kpIndex: 3.67,
            sourceName: "NOAA SWPC",
            forecast: [KpForecastPoint(time: binStart, kp: 3.67, status: "predicted")],
            noaaGScale: 0,
            bulletins: [warK4]
        )
        let visQuiet = LocalAuroraVisibility.evaluate(spaceWeather: swQuiet, location: calgary, hourly: clearNight, now: now, timeZone: mst)
        let bannerQuiet = TonightStormBanner.evaluate(spaceWeather: swQuiet, visibility: visQuiet, astroNight: astroNight, now: now, timeZone: mst)
        #expect(bannerQuiet == nil)
    }

    @Test func kpTimelineCompactScaleAndObservedBackfilledBinAlignment() {
        let base = SpaceWeatherService.parseUTCDate("2026-12-23 18:00:00")!
        let moderatePoints = [
            KpForecastPoint(time: base, kp: 3.33, status: "observed"),
            KpForecastPoint(time: base.addingTimeInterval(3 * 3600), kp: 4.00, status: "estimated"),
            KpForecastPoint(time: base.addingTimeInterval(6 * 3600), kp: 4.67, status: "predicted"),
            KpForecastPoint(time: base.addingTimeInterval(9 * 3600), kp: 5.50, status: "predicted")
        ]
        #expect(SpaceWeatherSnapshot.kpTimelineYAxisMax(for: moderatePoints) == 6.0)

        let strongPoints = moderatePoints + [
            KpForecastPoint(time: base.addingTimeInterval(12 * 3600), kp: 5.67, status: "predicted")
        ]
        #expect(SpaceWeatherSnapshot.kpTimelineYAxisMax(for: strongPoints) == 9.0)

        // Verify kpTimeline48h preserves observed/estimated vs backfilled predicted bins cleanly
        let snapshot = SpaceWeatherSnapshot(
            fetchedAt: base.addingTimeInterval(4 * 3600),
            kpIndex: 4.00,
            sourceName: "NOAA SWPC",
            forecast: strongPoints
        )
        let timeline = snapshot.kpTimeline48h(relativeTo: base.addingTimeInterval(4 * 3600))
        #expect(timeline.count == 5)
        #expect(timeline[0].isObservedOrEstimated == true)
        #expect(timeline[1].isObservedOrEstimated == true)
        #expect(timeline[2].isObservedOrEstimated == false)
        #expect(abs(timeline[2].kp - 4.67) < 0.001)
        #expect(abs(timeline[4].kp - 5.67) < 0.001)
    }

    @Test func perSourceCooldownsForceRefreshAndInFlightDeduplication() async {
        actor Counter {
            var calls = 0
            func increment() -> Int {
                calls += 1
                return calls
            }
            func value() -> Int { calls }
        }

        let t0 = SpaceWeatherService.parseUTCDate("2026-12-23 18:00:00")!
        let fastCounter = Counter()
        let slowCounter = Counter()
        let fastSlot = CachedFeedSlot<Int>(ttl: SpaceWeatherCooldown.fast)
        let slowSlot = CachedFeedSlot<Int>(ttl: SpaceWeatherCooldown.slow)

        #expect(SpaceWeatherCooldown.fast == 180)
        #expect(SpaceWeatherCooldown.slow == 600)

        // 1. Concurrent callers while cold/stale MUST deduplicate to exactly 1 network operation
        async let c1 = fastSlot.fetch(forceRefresh: false, now: t0) {
            try? await Task.sleep(for: .milliseconds(30))
            return await fastCounter.increment()
        }
        async let c2 = fastSlot.fetch(forceRefresh: false, now: t0) {
            try? await Task.sleep(for: .milliseconds(30))
            return await fastCounter.increment()
        }
        async let c3 = fastSlot.fetch(forceRefresh: false, now: t0) {
            try? await Task.sleep(for: .milliseconds(30))
            return await fastCounter.increment()
        }
        let results = await [c1, c2, c3]
        #expect(results == [1, 1, 1])
        #expect(await fastCounter.value() == 1)

        // 2. Within 3 minutes (2m 59s), fast slot serves cached value with 0 fetches
        let t2m59 = t0.addingTimeInterval(179)
        let cachedFast = await fastSlot.fetch(forceRefresh: false, now: t2m59) {
            await fastCounter.increment()
        }
        #expect(cachedFast == 1)
        #expect(await fastCounter.value() == 1)

        // 3. Seed slow slot at t0, then verify at +4 min fast slot refreshes while slow slot stays cached
        let slowFirst = await slowSlot.fetch(forceRefresh: false, now: t0) {
            await slowCounter.increment()
        }
        #expect(slowFirst == 1)

        let t4m = t0.addingTimeInterval(4 * 60)
        let refreshedFast = await fastSlot.fetch(forceRefresh: false, now: t4m) {
            await fastCounter.increment()
        }
        let stillCachedSlow = await slowSlot.fetch(forceRefresh: false, now: t4m) {
            await slowCounter.increment()
        }
        #expect(refreshedFast == 2)
        #expect(stillCachedSlow == 1)
        #expect(await fastCounter.value() == 2)
        #expect(await slowCounter.value() == 1)

        // 4. Transient offline error (`nil`) preserves last cached value instead of clearing it
        let t11m = t0.addingTimeInterval(11 * 60)
        let preservedOnFailure = await slowSlot.fetch(forceRefresh: false, now: t11m) {
            nil
        }
        #expect(preservedOnFailure == 1)

        // 5. Manual `forceRefresh: true` bypasses cooldown immediately
        let forcedFast = await fastSlot.fetch(forceRefresh: true, now: t4m.addingTimeInterval(5)) {
            await fastCounter.increment()
        }
        let forcedSlow = await slowSlot.fetch(forceRefresh: true, now: t4m.addingTimeInterval(5)) {
            await slowCounter.increment()
        }
        #expect(forcedFast == 3)
        #expect(forcedSlow == 2)
    }

    @Test func auroraOvalServiceCachesPerHemisphereImagesLazilyAndDeduplicatesOvation() async throws {
        actor RequestLog {
            var urls: [String] = []
            func record(_ url: String) { urls.append(url) }
            func count(containing substring: String) -> Int {
                urls.filter { $0.contains(substring) }.count
            }
        }

        // Tiny valid 1x1 PNG image payload decoded by UIImage(data:)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2))
        let imageData = renderer.pngData { ctx in
            UIColor.cyan.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        let ovationJSON = """
        {
          "Observation Time": "2026-12-23T18:00:00Z",
          "Forecast Time": "2026-12-23T18:30:00Z",
          "coordinates": [[246, 51, 35], [246, 56, 48]]
        }
        """.data(using: .utf8)!

        let log = RequestLog()
        let service = AuroraOvalService(cacheTTL: 3 * 60) { request in
            let urlString = request.url?.absoluteString ?? ""
            await log.record(urlString)
            try? await Task.sleep(for: .milliseconds(25))
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            if urlString.contains("ovation_aurora_latest.json") {
                return (ovationJSON, response)
            }
            return (imageData, response)
        }

        let t0 = SpaceWeatherService.parseUTCDate("2026-12-23 18:05:00")!

        // 1. Fetching Northern image downloads ONLY Northern (never pre-loads Southern)
        _ = try await service.fetchPolarOvalImage(northernHemisphere: true, forceRefresh: false, now: t0)
        #expect(await log.count(containing: "northern-hemisphere") == 1)
        #expect(await log.count(containing: "southern-hemisphere") == 0)
        #expect(service.cachedPolarOvalImage(northernHemisphere: true) != nil)
        #expect(service.cachedPolarOvalImage(northernHemisphere: false) == nil)

        // 2. Reopening sheet within 3-minute cooldown uses cached UIImage with 0 network fetches
        _ = try await service.fetchPolarOvalImage(
            northernHemisphere: true,
            forceRefresh: false,
            now: t0.addingTimeInterval(120)
        )
        #expect(await log.count(containing: "northern-hemisphere") == 1)

        // 3. Toggling to Southern lazy-loads Southern and keeps Northern cached independently
        _ = try await service.fetchPolarOvalImage(
            northernHemisphere: false,
            forceRefresh: false,
            now: t0.addingTimeInterval(120)
        )
        #expect(await log.count(containing: "southern-hemisphere") == 1)
        #expect(service.cachedPolarOvalImage(northernHemisphere: true) != nil)
        #expect(service.cachedPolarOvalImage(northernHemisphere: false) != nil)

        // 4. Manual Refresh (`forceRefresh: true`) re-fetches ONLY the active hemisphere
        _ = try await service.fetchPolarOvalImage(
            northernHemisphere: true,
            forceRefresh: true,
            now: t0.addingTimeInterval(125)
        )
        #expect(await log.count(containing: "northern-hemisphere") == 2)
        #expect(await log.count(containing: "southern-hemisphere") == 1)

        // 5. Concurrent metadata + local sample calls deduplicate OVATION JSON to 1 download
        async let meta = service.fetchMetadata(forceRefresh: false, now: t0)
        async let sample = service.fetchLocalSample(latitude: 51.05, longitude: -114.07, forceRefresh: false, now: t0)
        let (resolvedMeta, resolvedSample) = try await (meta, sample)
        #expect(resolvedMeta.observationTime != nil)
        #expect(resolvedSample.overheadProbability >= 0)
        #expect(await log.count(containing: "ovation_aurora_latest.json") == 1)
        #expect(service.cachedMetadata()?.forecastTime == resolvedMeta.forecastTime)
    }

    @Test("Aurora manual refresh syncs live Kp (5.0 -> 5.3) to Home Tonight, storm banner, and caches both ways")
    @MainActor
    func auroraRefreshSyncsHomeTonightStateAndCachesTwoWay() async throws {
        // Isolated stub space-weather provider honoring the 3-minute cooldown unless forceRefresh == true.
        final class StubSpaceWeatherProvider: SpaceWeatherProviding, @unchecked Sendable {
            private let lock = NSLock()
            private var _nextKp: Double = 5.0
            private var _fetchCount: Int = 0
            private var _latestSnapshot: SpaceWeatherSnapshot?
            private var _latestWind: LiveSolarWindSnapshot?
            private let slot = CachedFeedSlot<SpaceWeatherSnapshot>(ttl: SpaceWeatherCooldown.fast)

            var nextKp: Double {
                get { lock.withLock { _nextKp } }
                set { lock.withLock { _nextKp = newValue } }
            }

            var fetchCount: Int {
                lock.withLock { _fetchCount }
            }

            func fetchCurrentKp(forceRefresh: Bool, now: Date) async throws -> SpaceWeatherSnapshot {
                let result = await slot.fetch(forceRefresh: forceRefresh, now: now) { [self] in
                    let kp: Double = self.lock.withLock {
                        self._fetchCount += 1
                        return self._nextKp
                    }
                    let snap = SpaceWeatherSnapshot(
                        fetchedAt: now,
                        kpIndex: kp,
                        sourceName: "NOAA SWPC",
                        forecast: [
                            KpForecastPoint(time: now.addingTimeInterval(-3600), kp: kp, status: "observed"),
                            KpForecastPoint(time: now.addingTimeInterval(2 * 3600), kp: kp, status: "predicted"),
                            KpForecastPoint(time: now.addingTimeInterval(5 * 3600), kp: max(kp, 5.3), status: "predicted")
                        ],
                        kpObservedAt: now,
                        isObservedKp: true,
                        kpSourceKind: .liveEstimated,
                        imfBzNt: -6.5,
                        imfBzRollingAvgNt: -6.2,
                        imfBtNt: 9.4,
                        imfObservedAt: now,
                        noaaGScale: kp >= 5.665 ? 2 : 1,
                        noaaGScaleText: kp >= 5.665 ? "moderate" : "minor"
                    )
                    self.lock.withLock { self._latestSnapshot = snap }
                    return snap
                }
                guard let result else { throw URLError(.cannotParseResponse) }
                return result
            }

            func fetchLiveSolarWindL1(forceRefresh: Bool, now: Date) async -> LiveSolarWindSnapshot? {
                let wind = LiveSolarWindSnapshot(
                    bzGsm: -6.5,
                    bt: 9.4,
                    speedKms: 540,
                    densityPcm3: 8.2,
                    magObservedAt: now,
                    windObservedAt: now,
                    magSpacecraft: "DSCOVR",
                    windSpacecraft: "DSCOVR"
                )
                lock.withLock { _latestWind = wind }
                return wind
            }

            func cachedSnapshot() -> SpaceWeatherSnapshot? {
                lock.withLock { _latestSnapshot }
            }

            func cachedLiveSolarWindL1() -> LiveSolarWindSnapshot? {
                lock.withLock { _latestWind }
            }

            func storeCachedSnapshot(_ snapshot: SpaceWeatherSnapshot) {
                lock.withLock { _latestSnapshot = snapshot }
            }

            func fastFeedLastSyncedAt() async -> Date? {
                await slot.peek()?.fetchedAt
            }

            func slowFeedLastSyncedAt() async -> Date? {
                await slot.peek()?.fetchedAt
            }
        }

        // Stub Open-Meteo/7Timer weather provider wired to the same shared space-weather provider.
        final class StubWeatherProvider: WeatherProviding, @unchecked Sendable {
            private let lock = NSLock()
            private var _weatherFetchCount: Int = 0
            private let spaceWeather: StubSpaceWeatherProvider

            init(spaceWeather: StubSpaceWeatherProvider) {
                self.spaceWeather = spaceWeather
            }

            var weatherFetchCount: Int {
                lock.withLock { _weatherFetchCount }
            }

            func fetchForecast(for coordinate: CLLocationCoordinate2D) async throws -> WeatherForecast {
                try await fetchForecast(for: coordinate, forceRefreshSpaceWeather: false)
            }

            func fetchForecast(
                for coordinate: CLLocationCoordinate2D,
                forceRefreshSpaceWeather: Bool
            ) async throws -> WeatherForecast {
                lock.withLock { _weatherFetchCount += 1 }
                let now = Date()
                let sw = try await spaceWeather.fetchCurrentKp(forceRefresh: forceRefreshSpaceWeather, now: now)
                let start = now.addingTimeInterval(-6 * 3600)
                let hourly = (0..<48).map { offset in
                    HourlyWeatherPoint(
                        date: start.addingTimeInterval(Double(offset) * 3600),
                        cloudCoverTotal: 8,
                        cloudCoverLow: 2,
                        cloudCoverMid: 4,
                        cloudCoverHigh: 6,
                        temperatureC: 2.0,
                        relativeHumidity: 45,
                        dewPointC: -4.0,
                        windSpeedKph: 9,
                        windGustsKph: 14,
                        visibilityMeters: 24000,
                        precipitationProbability: 0,
                        seeingIndex: 4,
                        transparencyIndex: 5
                    )
                }
                return WeatherForecast(
                    fetchedAt: now,
                    sourceName: "Open-Meteo",
                    elevationMeters: 1045,
                    hourly: hourly,
                    daily: [],
                    spaceWeather: sw,
                    sevenTimerAvailable: true,
                    timeZoneIdentifier: "America/Edmonton"
                )
            }
        }

        actor OvalRequestCounter {
            private(set) var urls: [String] = []
            func record(_ url: String) { urls.append(url) }
            func count(containing needle: String) -> Int {
                urls.filter { $0.contains(needle) }.count
            }
        }

        // Tiny valid PNG + OVATION JSON for isolated AuroraOvalService
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2))
        let imageData = renderer.pngData { ctx in
            UIColor.green.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        let ovationJSON = """
        {
          "Observation Time": "2026-12-23T18:00:00Z",
          "Forecast Time": "2026-12-23T18:30:00Z",
          "coordinates": [[246, 51, 38], [246, 56, 54]]
        }
        """.data(using: .utf8)!

        let ovalLog = OvalRequestCounter()
        let ovalService = AuroraOvalService(cacheTTL: SpaceWeatherCooldown.fast) { request in
            let urlStr = request.url?.absoluteString ?? ""
            await ovalLog.record(urlStr)
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            if urlStr.contains("ovation_aurora_latest.json") {
                return (ovationJSON, response)
            }
            return (imageData, response)
        }

        let tempCacheURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("astro_aurora_sync_test_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempCacheURL) }
        let testCache = ForecastCache(fileURL: tempCacheURL)

        let stubSW = StubSpaceWeatherProvider()
        stubSW.nextKp = 5.0
        let stubWeather = StubWeatherProvider(spaceWeather: stubSW)

        let vm = DashboardViewModel(
            weatherService: stubWeather,
            spaceWeatherService: stubSW,
            auroraOvalService: ovalService,
            cache: testCache,
            locationSwitchDebounceMs: 0
        )

        let calgary = ObservingLocation(
            id: "test-calgary-sync",
            name: "Calgary, AB",
            latitude: 51.0447,
            longitude: -114.0719,
            elevationMeters: 1045,
            bortleClass: 4,
            isCurrentLocation: false,
            timeZoneIdentifier: "America/Edmonton"
        )
        vm.activeLocation = calgary

        // 1. Initial Home (Tonight) load fetches weather + Kp 5.0
        await vm.refreshForecast()
        #expect(stubWeather.weatherFetchCount == 1)
        #expect(stubSW.fetchCount == 1)
        #expect(vm.snapshot?.weather.spaceWeather?.kpIndex == 5.0)
        #expect(vm.activeSpaceWeather?.kpIndex == 5.0)
        #expect(vm.localAuroraVisibility?.currentKp == 5.0)
        #expect(vm.activeStormBanner?.storm.scale == 1)
        #expect(vm.activeStormBanner?.subtitle.contains("5.0") == true)
        #expect(vm.memoryCachedSnapshot(for: calgary.id)?.weather.spaceWeather?.kpIndex == 5.0)
        #expect(await testCache.load(for: calgary)?.forecast.spaceWeather?.kpIndex == 5.0)

        // 2. Live Kp rises to 5.3 -> user taps Refresh inside Aurora sheet (`force: true`)
        let t1 = Date().addingTimeInterval(15)
        stubSW.nextKp = 5.3
        await vm.refreshAuroraSpaceWeather(force: true, northernHemisphere: true, now: t1)

        // Must NOT re-download Open-Meteo/7Timer weather; must refresh space weather + Northern oval only
        #expect(stubWeather.weatherFetchCount == 1)
        #expect(stubSW.fetchCount == 2)
        #expect(await ovalLog.count(containing: "northern-hemisphere") == 1)
        #expect(await ovalLog.count(containing: "southern-hemisphere") == 0)

        // Home Tonight snapshot, local aurora visibility, storm banner, memory cache, and ForecastCache all sync to 5.3
        #expect(vm.activeSpaceWeather?.kpIndex == 5.3)
        #expect(vm.snapshot?.weather.spaceWeather?.kpIndex == 5.3)
        #expect(vm.localAuroraVisibility?.currentKp == 5.3)
        #expect(vm.activeStormBanner?.storm.scale == 1)
        #expect(vm.activeStormBanner?.subtitle.contains("5.3") == true)
        #expect(vm.memoryCachedSnapshot(for: calgary.id)?.weather.spaceWeather?.kpIndex == 5.3)
        #expect(await testCache.load(for: calgary)?.forecast.spaceWeather?.kpIndex == 5.3)
        #expect(vm.spaceWeatherFastLastSyncedAt != nil)

        // 3. Sheet dismissed & reopened within cooldown (`force: false`) keeps 5.3 with 0 extra network fetches
        stubSW.nextKp = 5.9
        await vm.refreshAuroraSpaceWeather(
            force: false,
            northernHemisphere: true,
            now: t1.addingTimeInterval(30)
        )
        #expect(stubWeather.weatherFetchCount == 1)
        #expect(stubSW.fetchCount == 2)
        #expect(await ovalLog.count(containing: "northern-hemisphere") == 1)
        #expect(vm.activeSpaceWeather?.kpIndex == 5.3)
        #expect(vm.snapshot?.weather.spaceWeather?.kpIndex == 5.3)
        #expect(vm.activeStormBanner?.storm.scale == 1)
        #expect(vm.activeStormBanner?.subtitle.contains("5.3") == true)

        // 4. Reverse direction: manual Tonight refresh updates live Kp to 5.7 (G2), and opening Aurora sees 5.7 with 0 re-fetch
        stubSW.nextKp = 5.7
        await vm.refreshForecast()
        #expect(stubWeather.weatherFetchCount == 2)
        #expect(stubSW.fetchCount == 3)
        #expect(vm.snapshot?.weather.spaceWeather?.kpIndex == 5.7)
        #expect(vm.activeSpaceWeather?.kpIndex == 5.7)
        #expect(vm.localAuroraVisibility?.currentKp == 5.7)
        #expect(vm.localAuroraVisibility?.globalStatus == .g2Moderate)
        #expect(vm.activeStormBanner?.storm.scale == 2)
        #expect(vm.activeStormBanner?.subtitle.contains("5.7") == true)

        // Opening Aurora immediately afterward respects cooldown and displays 5.7 with 0 additional Kp fetches
        stubSW.nextKp = 6.3
        await vm.refreshAuroraSpaceWeather(
            force: false,
            northernHemisphere: true,
            now: Date().addingTimeInterval(10)
        )
        #expect(stubSW.fetchCount == 3)
        #expect(vm.activeSpaceWeather?.kpIndex == 5.7)
        #expect(vm.snapshot?.weather.spaceWeather?.kpIndex == 5.7)
    }

    @Test("Shared G-scale helper, asymmetric floor escalation, and WARK07 G3+ warning clarity")
    func sharedGScaleAsymmetricFloorAndWark07Clarity() {
        // 1. Shared helper thirds boundaries: 5.67 (6−) = G2, 8.67 (9−) = G4, 8.99 = G4, 9.0 (9o) = G5
        #expect(GeomagneticActivityStatus.gScale(forKp: 4.66) == 0)
        #expect(GeomagneticActivityStatus.gScale(forKp: 4.67) == 1)
        #expect(GeomagneticActivityStatus.gScale(forKp: 5.66) == 1)
        #expect(GeomagneticActivityStatus.gScale(forKp: 5.67) == 2)
        #expect(GeomagneticActivityStatus.gScale(forKp: 5.7) == 2)
        #expect(GeomagneticActivityStatus.gScale(forKp: 6.66) == 2)
        #expect(GeomagneticActivityStatus.gScale(forKp: 6.67) == 3)
        #expect(GeomagneticActivityStatus.gScale(forKp: 7.66) == 3)
        #expect(GeomagneticActivityStatus.gScale(forKp: 7.67) == 4)
        #expect(GeomagneticActivityStatus.gScale(forKp: 8.67) == 4)
        #expect(GeomagneticActivityStatus.gScale(forKp: 8.99) == 4)
        #expect(GeomagneticActivityStatus.gScale(forKp: 9.0) == 5)
        #expect(GeomagneticActivityStatus.from(kp: 8.67) == .g4Severe)
        #expect(GeomagneticActivityStatus.from(kp: 8.99) == .g4Severe)
        #expect(GeomagneticActivityStatus.from(kp: 9.0) == .g5Extreme)

        let mst = TimeZone(secondsFromGMT: -7 * 3600)!
        let now = ISO8601DateFormatter().date(from: "2026-12-24T04:15:00Z")! // 9:15 PM MST
        let binStart = ISO8601DateFormatter().date(from: "2026-12-24T03:00:00Z")!
        let astroNight = DateInterval(
            start: ISO8601DateFormatter().date(from: "2026-12-24T01:00:00Z")!,
            end: ISO8601DateFormatter().date(from: "2026-12-24T13:00:00Z")!
        )
        let calgary = ObservingLocation(
            id: "calgary-gscale",
            name: "Calgary, AB",
            latitude: 51.0447,
            longitude: -114.0719,
            elevationMeters: 1045,
            bortleClass: 5,
            isCurrentLocation: false,
            timeZoneIdentifier: "America/Edmonton"
        )
        let clearNight = [
            HourlyWeatherPoint(
                date: now,
                cloudCoverTotal: 10, cloudCoverLow: 0, cloudCoverMid: 5, cloudCoverHigh: 5,
                temperatureC: -3, relativeHumidity: 52, dewPointC: -9,
                windSpeedKph: 8, windGustsKph: 12, visibilityMeters: 24000,
                precipitationProbability: 0, seeingIndex: 4, transparencyIndex: 4
            )
        ]

        // 2. Consistent G2 mapping across shared helper, TonightStormBanner, AuroraDarkSkyCardView (LocalAuroraVisibility),
        //    and PolarOvalSheet (SpaceWeatherSnapshot.globalStatus & DailyKpOutlook.peakStatus) at Kp 5.67 / 5.7
        let sw567 = SpaceWeatherSnapshot(
            fetchedAt: now,
            kpIndex: 5.67,
            sourceName: "NOAA SWPC",
            forecast: [KpForecastPoint(time: binStart, kp: 5.0, status: "observed")],
            kpObservedAt: now,
            isObservedKp: true,
            kpSourceKind: .liveEstimated,
            noaaGScale: 1,
            noaaGScaleText: "minor"
        )
        let vis567 = LocalAuroraVisibility.evaluate(spaceWeather: sw567, location: calgary, hourly: clearNight, now: now, timeZone: mst)
        let banner567 = TonightStormBanner.evaluate(spaceWeather: sw567, visibility: vis567, astroNight: astroNight, now: now, timeZone: mst)
        let outlook567 = DailyKpOutlook(dayStart: binStart, minKp: 4.0, maxKp: 5.67, sampleCount: 4)

        #expect(sw567.globalStatus == .g2Moderate)
        #expect(sw567.globalStatus.gScaleCode == "G2")
        #expect(sw567.kpThirdsLabel == "6−")
        #expect(vis567.globalStatus == .g2Moderate)
        #expect(outlook567.peakStatus == .g2Moderate)
        #expect(banner567?.storm.scale == 2)
        #expect(banner567?.badgeCode == "G2")
        #expect(banner567?.headline == "G2 Moderate · Live Est.")
        #expect(banner567?.subtitle.contains("Live Kp 5.7 (6−)") == true)
        #expect(banner567?.subtitle.contains("G1") == true)

        // 3. officialScale = 0 + liveKp = 5.7 escalates to G2 Moderate · Live Est. with "Below official alert"
        let swLiveOnly = SpaceWeatherSnapshot(
            fetchedAt: now,
            kpIndex: 5.7,
            sourceName: "NOAA SWPC",
            forecast: [KpForecastPoint(time: binStart, kp: 4.0, status: "predicted")],
            kpObservedAt: now,
            isObservedKp: true,
            kpSourceKind: .liveEstimated,
            noaaGScale: 0
        )
        let visLiveOnly = LocalAuroraVisibility.evaluate(spaceWeather: swLiveOnly, location: calgary, hourly: clearNight, now: now, timeZone: mst)
        let bannerLiveOnly = TonightStormBanner.evaluate(spaceWeather: swLiveOnly, visibility: visLiveOnly, astroNight: astroNight, now: now, timeZone: mst)
        #expect(bannerLiveOnly?.storm.scale == 2)
        #expect(bannerLiveOnly?.headline == "G2 Moderate · Live Est.")
        #expect(bannerLiveOnly?.subtitle.contains("Live Kp 5.7 (6−) · Below official alert") == true)

        // 4. officialScale = G1 + brief dip to liveKp = 4.0 stays at G1 (asymmetric floor)
        let swG1Dip = SpaceWeatherSnapshot(
            fetchedAt: now,
            kpIndex: 4.0,
            sourceName: "NOAA SWPC",
            forecast: [KpForecastPoint(time: binStart, kp: 5.0, status: "observed")],
            kpObservedAt: now,
            isObservedKp: true,
            kpSourceKind: .liveEstimated,
            noaaGScale: 1,
            noaaGScaleText: "minor"
        )
        let visG1Dip = LocalAuroraVisibility.evaluate(spaceWeather: swG1Dip, location: calgary, hourly: clearNight, now: now, timeZone: mst)
        let bannerG1Dip = TonightStormBanner.evaluate(spaceWeather: swG1Dip, visibility: visG1Dip, astroNight: astroNight, now: now, timeZone: mst)
        #expect(bannerG1Dip?.storm.scale == 1)
        #expect(bannerG1Dip?.badgeCode == "G1")
        #expect(bannerG1Dip?.headline == "G1 Minor Storm · Alert")

        // 5. Parse real WARK07 ("K-index of 7 or greater expected" / "G3 or greater") -> isOpenEnded == true, badge == "G3+"
        let wark07JSON = """
        [
          {
            "product_id": "K07W",
            "issue_datetime": "2026-12-24 03:05:00.000",
            "message": "Space Weather Message Code: WARK07\\r\\nSerial Number: 412\\r\\nIssue Time: 2026 Dec 24 0305 UTC\\r\\n\\r\\nWARNING: Geomagnetic K-index of 7 or greater expected\\nValid From: 2026 Dec 24 0305 UTC\\nValid To: 2026 Dec 24 1200 UTC\\nNOAA Scale: G3 or greater - Strong to Extreme"
          }
        ]
        """.data(using: .utf8)!
        let parsedWark07 = SpaceWeatherService.parseActiveGeomagneticBulletins(from: wark07JSON, now: now)
        #expect(parsedWark07.count == 1)
        let wark07 = parsedWark07[0]
        #expect(wark07.messageCode == "WARK07")
        #expect(wark07.gScale == 3)
        #expect(wark07.isOpenEnded == true)
        #expect(wark07.badgeCode(at: now) == "G3+")
        #expect(wark07.shortTitle(at: now) == "G3+ Strong Storm Warning")

        // 6. Active WARK07 (G3+) + liveKp = 5.3 -> keeps G3+ Strong · Warning with "Live Kp 5.3 (G1) · Surges to G3+ expected"
        let swWark53 = SpaceWeatherSnapshot(
            fetchedAt: now,
            kpIndex: 5.3,
            sourceName: "NOAA SWPC",
            forecast: [KpForecastPoint(time: binStart, kp: 5.3, status: "observed")],
            kpObservedAt: now,
            isObservedKp: true,
            kpSourceKind: .liveEstimated,
            noaaGScale: 1,
            bulletins: [wark07]
        )
        let visWark53 = LocalAuroraVisibility.evaluate(spaceWeather: swWark53, location: calgary, hourly: clearNight, now: now, timeZone: mst)
        let bannerWark53 = TonightStormBanner.evaluate(spaceWeather: swWark53, visibility: visWark53, astroNight: astroNight, now: now, timeZone: mst)
        #expect(bannerWark53?.storm.scale == 3)
        #expect(bannerWark53?.badgeCode == "G3+")
        #expect(bannerWark53?.headline == "G3+ Strong · Warning (Until 5:00 AM)")
        #expect(bannerWark53?.subtitle.contains("Live Kp 5.3 (G1) · Surges to G3+ expected") == true)

        // 6b. Active WARK07 (G3+) + liveKp = 4.0 (below G1) -> "Live Kp 4.0 (Below G1) · Surges to G3+ expected"
        let swWark40 = SpaceWeatherSnapshot(
            fetchedAt: now,
            kpIndex: 4.0,
            sourceName: "NOAA SWPC",
            forecast: [KpForecastPoint(time: binStart, kp: 4.0, status: "observed")],
            kpObservedAt: now,
            isObservedKp: true,
            kpSourceKind: .liveEstimated,
            noaaGScale: 0,
            bulletins: [wark07]
        )
        let visWark40 = LocalAuroraVisibility.evaluate(spaceWeather: swWark40, location: calgary, hourly: clearNight, now: now, timeZone: mst)
        let bannerWark40 = TonightStormBanner.evaluate(spaceWeather: swWark40, visibility: visWark40, astroNight: astroNight, now: now, timeZone: mst)
        #expect(bannerWark40?.storm.scale == 3)
        #expect(bannerWark40?.badgeCode == "G3+")
        #expect(bannerWark40?.subtitle.contains("Live Kp 4.0 (Below G1) · Surges to G3+ expected") == true)

        // 7. Active WARK07 (G3+) + liveKp = 7.5 -> keeps G3+ Strong · Warning with "Live Kp 7.5 (G3) · Meeting warning level"
        let swWark75 = SpaceWeatherSnapshot(
            fetchedAt: now,
            kpIndex: 7.5,
            sourceName: "NOAA SWPC",
            forecast: [KpForecastPoint(time: binStart, kp: 7.0, status: "observed")],
            kpObservedAt: now,
            isObservedKp: true,
            kpSourceKind: .liveEstimated,
            noaaGScale: 3,
            bulletins: [wark07]
        )
        let visWark75 = LocalAuroraVisibility.evaluate(spaceWeather: swWark75, location: calgary, hourly: clearNight, now: now, timeZone: mst)
        let bannerWark75 = TonightStormBanner.evaluate(spaceWeather: swWark75, visibility: visWark75, astroNight: astroNight, now: now, timeZone: mst)
        #expect(bannerWark75?.storm.scale == 3)
        #expect(bannerWark75?.badgeCode == "G3+")
        #expect(bannerWark75?.headline == "G3+ Strong · Warning (Until 5:00 AM)")
        #expect(bannerWark75?.subtitle.contains("Live Kp 7.5 (G3) · Meeting warning level") == true)

        // 8. Active WARK07 (G3+) + liveKp = 8.0 -> escalates to G4 Severe · Live Est. referencing Active NOAA G3+ Warning
        let swWark80 = SpaceWeatherSnapshot(
            fetchedAt: now,
            kpIndex: 8.0,
            sourceName: "NOAA SWPC",
            forecast: [KpForecastPoint(time: binStart, kp: 7.0, status: "observed")],
            kpObservedAt: now,
            isObservedKp: true,
            kpSourceKind: .liveEstimated,
            noaaGScale: 3,
            bulletins: [wark07]
        )
        let visWark80 = LocalAuroraVisibility.evaluate(spaceWeather: swWark80, location: calgary, hourly: clearNight, now: now, timeZone: mst)
        let bannerWark80 = TonightStormBanner.evaluate(spaceWeather: swWark80, visibility: visWark80, astroNight: astroNight, now: now, timeZone: mst)
        #expect(bannerWark80?.storm.scale == 4)
        #expect(bannerWark80?.badgeCode == "G4")
        #expect(bannerWark80?.headline == "G4 Severe · Live Est.")
        #expect(bannerWark80?.subtitle.contains("Live Kp 8.0 (8o) · Active NOAA G3+ Warning") == true)
    }
}

@MainActor
struct P0GlobalStabilityAndQuarantineTests {
    @Test func globalLocationsTwilightAndMeteorShowersNeverTrap() {
        struct GlobalSite {
            let name: String
            let lat: Double
            let lon: Double
            let tzID: String
        }

        let sites: [GlobalSite] = [
            GlobalSite(name: "Russia Centroid (Moscow TZ)", lat: 61.5240, lon: 105.3188, tzID: "Europe/Moscow"),
            GlobalSite(name: "Xinjiang / Urumqi", lat: 43.8256, lon: 87.6168, tzID: "Asia/Shanghai"),
            GlobalSite(name: "McMurdo Station", lat: -77.8419, lon: 166.6863, tzID: "Pacific/Auckland"),
            GlobalSite(name: "South Pole", lat: -90.0, lon: 0.0, tzID: "GMT"),
            GlobalSite(name: "Svalbard / Longyearbyen", lat: 78.2232, lon: 15.6267, tzID: "Arctic/Longyearbyen"),
            GlobalSite(name: "Tromsø", lat: 69.6492, lon: 18.9553, tzID: "Europe/Oslo"),
            GlobalSite(name: "Fiji / Taveuni East", lat: -16.8200, lon: 179.9500, tzID: "Pacific/Fiji"),
            GlobalSite(name: "Fiji / Antimeridian West", lat: -16.8200, lon: -179.9500, tzID: "Pacific/Fiji"),
            GlobalSite(name: "Kiritimati (UTC+14)", lat: 1.8721, lon: -157.4278, tzID: "Pacific/Kiritimati"),
            GlobalSite(name: "Point Nemo (GMT Ocean)", lat: -48.8767, lon: -123.3933, tzID: "GMT"),
            GlobalSite(name: "Buenos Aires", lat: -34.6037, lon: -58.3816, tzID: "America/Argentina/Buenos_Aires")
        ]

        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = .gmt
        let testDates: [Date] = [
            utcCal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 12))!,
            utcCal.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 12))!
        ]

        for site in sites {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: site.tzID) ?? .gmt

            for refDate in testDates {
                let active = AstronomyEngine.activeAstroNight(
                    for: refDate,
                    latitudeDegrees: site.lat,
                    longitudeDegrees: site.lon,
                    calendar: cal
                )
                #expect(active.twilight.nightWindow.end >= active.twilight.nightWindow.start, "Inverted nightWindow for \(site.name)")
                #expect(active.twilight.activeNightInterval.end >= active.twilight.activeNightInterval.start, "Inverted activeNightInterval for \(site.name)")

                // Also exercise the full MeteorShower 3-year twilight evaluation path that trapped on device.
                let upcoming = MeteorShowerCatalog.upcoming(
                    from: refDate,
                    latitudeDegrees: site.lat,
                    longitudeDegrees: site.lon,
                    calendar: cal
                )
                #expect(!upcoming.isEmpty)
                _ = MeteorShowerCatalog.featuredShowers(
                    from: refDate,
                    withinDays: 7,
                    latitudeDegrees: site.lat,
                    longitudeDegrees: site.lon,
                    calendar: cal
                )
            }
        }

        // Verify Russia centroid on Dec 24 produces coherent sunset < sunrise ordering via solar-noon recentering.
        var mskCal = Calendar(identifier: .gregorian)
        mskCal.timeZone = TimeZone(identifier: "Europe/Moscow")!
        let dec24 = mskCal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 12))!
        let russiaSchedule = AstronomyEngine.twilightSchedule(
            forNightStartingOn: dec24,
            latitudeDegrees: 61.5240,
            longitudeDegrees: 105.3188,
            calendar: mskCal
        )
        if let sunset = russiaSchedule.sunset, let sunrise = russiaSchedule.sunrise {
            #expect(sunset < sunrise)
        }
        #expect(russiaSchedule.nightWindow.duration > 0)
    }

    @Test func startupSanitizationClampsOutOfRangeAndRejectsPoisonedCoordinates() {
        // 1. Non-finite coordinates are rejected cleanly.
        let nanLoc = ObservingLocation(
            id: "bad-nan", name: "Broken", latitude: .nan, longitude: 10.0,
            elevationMeters: .infinity, bortleClass: 4, isCurrentLocation: false
        )
        #expect(nanLoc.sanitized() == nil)

        let infLoc = ObservingLocation(
            id: "bad-inf", name: "Broken", latitude: 10.0, longitude: -.infinity,
            elevationMeters: nil, bortleClass: 4, isCurrentLocation: false
        )
        #expect(infLoc.sanitized() == nil)

        // 2. Out-of-range coordinates, invalid TZ, and ocean GMT far from prime meridian are sanitized.
        let extreme = ObservingLocation(
            id: "extreme", name: "   ", latitude: 95.0, longitude: -540.0,
            elevationMeters: .nan, bortleClass: 99, isCurrentLocation: false,
            timeZoneIdentifier: "Mars/Olympus"
        ).sanitized()
        #expect(extreme != nil)
        #expect(extreme?.latitude == 90.0)
        #expect(abs((extreme?.longitude ?? 0)) <= 180.0)
        #expect(extreme?.elevationMeters == nil)
        #expect(extreme?.bortleClass == 9)
        #expect(extreme?.timeZoneIdentifier == nil)
        #expect(extreme?.name == "Observing Site")

        let oceanGMT = ObservingLocation(
            id: "ocean", name: "Point Nemo", latitude: -48.88, longitude: -123.39,
            elevationMeters: 0, bortleClass: 1, isCurrentLocation: false,
            timeZoneIdentifier: "GMT"
        ).sanitized()
        #expect(oceanGMT?.timeZoneIdentifier == nil)

        let londonGMT = ObservingLocation(
            id: "london", name: "London", latitude: 51.5, longitude: -0.12,
            elevationMeters: 15, bortleClass: 8, isCurrentLocation: false,
            timeZoneIdentifier: "GMT"
        ).sanitized()
        #expect(londonGMT?.timeZoneIdentifier == "GMT")

        // 3. Safe Int conversions & raster/Bortle sampling never trap or hang on non-finite inputs.
        #expect(Double.nan.safeRoundedInt(fallback: -1) == -1)
        #expect(Double.infinity.safeRoundedInt(fallback: -1) == -1)
        #expect((-Double.infinity).safeInt(fallback: -1) == -1)
        #expect((1e30).safeRoundedInt() == Int.max)
        #expect((-1e30).safeRoundedInt() == Int.min)
        let sample = LightPollutionSample.estimated(latitude: .nan, longitude: .infinity)
        #expect(sample.latitude.isFinite)
        #expect(sample.longitude.isFinite)
        #expect((1...9).contains(sample.bortleClass))

        // 4. DashboardViewModel.init sanitizes out-of-range persisted activeLocation from UserDefaults.
        let suiteName = "AstroPlanner.Test.Sanitize.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let poisoned = ObservingLocation(
            id: "persisted-bad", name: "Out Of Bounds", latitude: 999.0, longitude: -540.0,
            elevationMeters: 100, bortleClass: 4, isCurrentLocation: false,
            timeZoneIdentifier: "Invalid/Zone"
        )
        defaults.set(try! JSONEncoder().encode(poisoned), forKey: "AstroPlanner.activeLocation.v2")

        let cacheURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("sanitize_cache_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: cacheURL) }

        let vm = DashboardViewModel(
            weatherService: MockWeatherService(profile: .clearNight),
            cache: ForecastCache(fileURL: cacheURL),
            locationSwitchDebounceMs: 0,
            userDefaultsSuiteName: suiteName,
            recordLaunchAttempt: false
        )
        #expect(vm.activeLocation.latitude == 90.0)
        #expect(abs(vm.activeLocation.longitude) <= 180.0)
        #expect(vm.activeLocation.timeZoneIdentifier == nil)
    }

    @Test func twoStrikeLaunchQuarantineResetsActiveLocationAndCacheWhilePreservingUserData() async throws {
        let suiteName = "AstroPlanner.Test.Quarantine.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let cacheURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("quarantine_cache_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: cacheURL) }
        let cache = ForecastCache(fileURL: cacheURL)

        let customActive = ObservingLocation(
            id: "russia-active", name: "Russia", latitude: 61.524, longitude: 105.319,
            elevationMeters: 400, bortleClass: 2, isCurrentLocation: false,
            timeZoneIdentifier: "Europe/Moscow"
        )
        let starredSite = ObservingLocation(
            id: "starred-keep", name: "My Dark Sky Site", latitude: 38.5, longitude: -109.5,
            elevationMeters: 1500, bortleClass: 2, isCurrentLocation: false,
            timeZoneIdentifier: "America/Denver"
        )
        let customRig = RigProfile(
            id: "rig-keep",
            name: "Custom Refractor",
            apertureMm: 80,
            focalLengthMm: 480,
            sensorWidthMm: 23.5,
            sensorHeightMm: 15.7,
            builtInFilters: ["UV/IR-Cut"],
            mountMode: .equatorial,
            supportsDualMode: false,
            activeOpticsMode: .telephoto
        )

        defaults.set(try JSONEncoder().encode(customActive), forKey: "AstroPlanner.activeLocation.v2")
        defaults.set(try JSONEncoder().encode([starredSite]), forKey: "AstroPlanner.savedLocations.v2")
        defaults.set(try JSONEncoder().encode([customRig]), forKey: "AstroPlanner.rigProfiles.v2")

        let mockWeather = MockWeatherService(profile: .clearNight)
        let seededForecast = try await mockWeather.fetchForecast(for: customActive.coordinate)
        await cache.save(seededForecast, for: customActive.id, latitude: customActive.latitude, longitude: customActive.longitude)
        #expect(await cache.load(for: customActive.id) != nil)

        // Strike 1: Launch aborts before first render.
        let vm1 = DashboardViewModel(
            weatherService: mockWeather,
            cache: cache,
            locationSwitchDebounceMs: 0,
            userDefaultsSuiteName: suiteName,
            recordLaunchAttempt: true
        )
        #expect(vm1.didRecoverFromLaunchCrashLoop == false)
        #expect(vm1.activeLocation.id == customActive.id)

        // Strike 2: Second consecutive launch aborts before first render.
        let vm2 = DashboardViewModel(
            weatherService: mockWeather,
            cache: cache,
            locationSwitchDebounceMs: 0,
            userDefaultsSuiteName: suiteName,
            recordLaunchAttempt: true
        )
        #expect(vm2.didRecoverFromLaunchCrashLoop == false)
        #expect(vm2.activeLocation.id == customActive.id)

        // Strike 3: 2-strike quarantine resets activeLocation to safe preset & preserves user data.
        let vm3 = DashboardViewModel(
            weatherService: mockWeather,
            cache: cache,
            locationSwitchDebounceMs: 0,
            userDefaultsSuiteName: suiteName,
            recordLaunchAttempt: true
        )
        #expect(vm3.didRecoverFromLaunchCrashLoop == true)
        #expect(vm3.activeLocation.id == ObservingLocation.presets[0].id)
        #expect(vm3.savedLocations.contains(where: { $0.id == "starred-keep" }))
        #expect(vm3.rigProfiles.contains(where: { $0.id == "rig-keep" }))

        await vm3.bootstrapIfNeeded()
        #expect(await cache.load(for: customActive.id) == nil)

        // Completing first dashboard render clears the crash counter.
        vm3.markFirstDashboardRenderCompleted()
        let vm4 = DashboardViewModel(
            weatherService: mockWeather,
            cache: cache,
            locationSwitchDebounceMs: 0,
            userDefaultsSuiteName: suiteName,
            recordLaunchAttempt: true
        )
        #expect(vm4.didRecoverFromLaunchCrashLoop == false)
    }

    @Test func performLiveRefreshRefusesToOverwriteRegionalTimeZoneWithGMT() async {
        // Direct policy checks
        #expect(DashboardViewModel.shouldAdoptForecastTimeZone("GMT", replacing: "Asia/Krasnoyarsk", longitude: 105.3) == false)
        #expect(DashboardViewModel.shouldAdoptForecastTimeZone("UTC", replacing: "America/Denver", longitude: -111.6) == false)
        #expect(DashboardViewModel.shouldAdoptForecastTimeZone("GMT", replacing: nil, longitude: -123.4) == false)
        #expect(DashboardViewModel.shouldAdoptForecastTimeZone("GMT", replacing: nil, longitude: -0.12) == true)
        #expect(DashboardViewModel.shouldAdoptForecastTimeZone("Asia/Tokyo", replacing: nil, longitude: 139.69) == true)

        // End-to-end live refresh check: weather service returning "GMT" must not overwrite "Asia/Krasnoyarsk" at 105.3°E.
        nonisolated struct GMTOceanWeatherService: WeatherProviding {
            let delegate = MockWeatherService(profile: .clearNight)
            func fetchForecast(for coordinate: CLLocationCoordinate2D) async throws -> WeatherForecast {
                let base = try await delegate.fetchForecast(for: coordinate)
                return WeatherForecast(
                    fetchedAt: base.fetchedAt,
                    sourceName: base.sourceName,
                    elevationMeters: base.elevationMeters,
                    hourly: base.hourly,
                    daily: base.daily,
                    spaceWeather: base.spaceWeather,
                    sevenTimerAvailable: base.sevenTimerAvailable,
                    timeZoneIdentifier: "GMT"
                )
            }
        }

        let suiteName = "AstroPlanner.Test.GMTGuard.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let cacheURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("gmt_guard_cache_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: cacheURL) }

        let siberia = ObservingLocation(
            id: "siberia-site", name: "Krasnoyarsk", latitude: 56.0153, longitude: 92.8932,
            elevationMeters: 280, bortleClass: 4, isCurrentLocation: false,
            timeZoneIdentifier: "Asia/Krasnoyarsk"
        )
        defaults.set(try! JSONEncoder().encode(siberia), forKey: "AstroPlanner.activeLocation.v2")

        let vm = DashboardViewModel(
            weatherService: GMTOceanWeatherService(),
            cache: ForecastCache(fileURL: cacheURL),
            locationSwitchDebounceMs: 0,
            userDefaultsSuiteName: suiteName,
            recordLaunchAttempt: false
        )
        await vm.bootstrapIfNeeded()
        #expect(vm.activeLocation.timeZoneIdentifier == "Asia/Krasnoyarsk")
    }
}

@Suite(.serialized)
struct Batch2MemoryCacheAndConcurrencyTests {

    @Test @MainActor func memorySnapshotCacheCapsEntriesAndEvictsNonActiveOnMemoryWarning() async throws {
        let suiteName = "AstroPlanner.Test.MemCacheCap.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let cacheURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mem_cap_cache_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: cacheURL) }

        let vm = DashboardViewModel(
            weatherService: MockWeatherService(profile: .clearNight),
            cache: ForecastCache(fileURL: cacheURL),
            locationSwitchDebounceMs: 0,
            userDefaultsSuiteName: suiteName,
            recordLaunchAttempt: false
        )
        #expect(vm.memoryCacheLimit <= 5)

        let sites: [ObservingLocation] = (0..<6).map { idx in
            ObservingLocation(
                id: "cap-site-\(idx)",
                name: "Site \(idx)",
                latitude: 30.0 + Double(idx) * 3.0,
                longitude: -115.0 + Double(idx) * 2.0,
                elevationMeters: 500,
                bortleClass: 4,
                isCurrentLocation: false,
                timeZoneIdentifier: "America/Denver"
            )
        }

        for site in sites {
            vm.selectLocation(site)
            let deadline = Date().addingTimeInterval(4.0)
            while Date() < deadline {
                if vm.memoryCachedSnapshot(for: site.id) != nil, !vm.dashboard.isRefreshing {
                    break
                }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(vm.memoryCacheCount <= vm.memoryCacheLimit)
        }

        // Oldest sites should have been evicted while newest site remains cached
        let activeSite = sites[sites.count - 1]
        #expect(vm.memoryCacheCount == vm.memoryCacheLimit)
        #expect(vm.memoryCachedSnapshot(for: activeSite.id) != nil)
        #expect(vm.memoryCachedSnapshot(for: sites[0].id) == nil)

        // Memory warning must evict all non-active cached snapshots while retaining active site
        vm.handleMemoryWarning()
        #expect(vm.memoryCacheCount == 1)
        #expect(vm.memoryCachedSnapshot(for: activeSite.id) != nil)
        #expect(vm.memoryCachedSnapshot(for: sites[sites.count - 2].id) == nil)
    }

    @Test func tileDiskCacheEvictorTrimsExpiredAndOldestFilesToByteCap() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("tile_lru_test_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let now = Date()
        let payload = Data(repeating: 0xAB, count: 1024) // 1 KB per tile

        func writeTile(_ name: String, ageSeconds: TimeInterval) throws -> URL {
            let url = dir.appendingPathComponent(name)
            try payload.write(to: url, options: .atomic)
            let modDate = now.addingTimeInterval(-ageSeconds)
            try fm.setAttributes([.modificationDate: modDate], ofItemAtPath: url.path)
            return url
        }

        // 1 expired (> 30 days), plus 4 fresh tiles of 1 KB each with distinct modification ages
        let expired = try writeTile("tile_expired.png", ageSeconds: 31 * 24 * 3600)
        let oldest = try writeTile("tile_oldest.png", ageSeconds: 4000)
        let secondOldest = try writeTile("tile_second.png", ageSeconds: 3000)
        let newer = try writeTile("tile_newer.png", ageSeconds: 2000)
        let newest = try writeTile("tile_newest.png", ageSeconds: 1000)

        let removed = TileDiskCacheEvictor.evictDiskCache(
            at: dir,
            maxBytes: 2500, // Allows at most 2 of the 1024-byte tiles
            maxAge: 30 * 24 * 3600,
            now: now
        )

        #expect(removed == 3)
        #expect(!fm.fileExists(atPath: expired.path))
        #expect(!fm.fileExists(atPath: oldest.path))
        #expect(!fm.fileExists(atPath: secondOldest.path))
        #expect(fm.fileExists(atPath: newer.path))
        #expect(fm.fileExists(atPath: newest.path))
    }

    @Test func ovationStreamingParserMatchesExpectedGridFloorAndMalformedTuples() throws {
        let json = """
        {
          "Observation Time": "2026-11-15T05:00:00Z",
          "Forecast Time": "2026-11-15T05:30:00Z",
          "coordinates": [
            [0, 65, 2],
            [0, 66, 3],
            [-120, 60, 74.6],
            [359, -70, 145],
            [10, 20],
            [10, 20, 45, 999],
            [15, "bad", 50],
            [null, 25, 60],
            "not-an-array"
          ]
        }
        """
        let data = Data(json.utf8)
        let snapshot = try AuroraOvalService.parseGridSnapshot(data: data)

        #expect(snapshot.probabilities.count == 360 * 181)
        #expect(snapshot.metadata.observationTime != nil)
        #expect(snapshot.metadata.forecastTime != nil)

        // <= 2% background noise floor must clamp to 0
        #expect(snapshot.probabilities[0 * 181 + (65 + 90)] == 0)
        // 3% above floor preserved
        #expect(snapshot.probabilities[0 * 181 + (66 + 90)] == 3)
        // Negative western longitude (-120 -> 240) and rounding (74.6 -> 75)
        #expect(snapshot.probabilities[240 * 181 + (60 + 90)] == 75)
        // Clamped to 100
        #expect(snapshot.probabilities[359 * 181 + (-70 + 90)] == 100)
        // Extra elements drained cleanly, first 3 parsed
        #expect(snapshot.probabilities[10 * 181 + (20 + 90)] == 45)
        // Malformed rows ignored without throwing
        #expect(snapshot.probabilities[15 * 181 + (25 + 90)] == 0)
    }

    @Test func meteorShowerTwilightBoundsMemoizationReturnsIdenticalDatesOnHitVsMiss() {
        MeteorShower.clearNightBoundsCache()
        #expect(MeteorShower.nightBoundsCacheCount == 0)

        let perseids = MeteorShower(
            id: "perseids-test",
            name: "Perseids",
            activeStartMonth: 7,
            activeStartDay: 17,
            activeEndMonth: 8,
            activeEndDay: 24,
            peakMonth: 8,
            peakDay: 12,
            zhr: 100,
            radiantRAHours: 3.1,
            radiantDecDeg: 58.0,
            constellation: "Perseus",
            parentBody: "109P/Swift-Tuttle",
            velocityKmS: 59,
            notes: ""
        )

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Vancouver")!
        let refDate = cal.date(from: DateComponents(year: 2026, month: 8, day: 10, hour: 12))!

        // Cold compute (cache miss)
        let cold = perseids.relevantOccurrence(
            at: refDate,
            latitudeDegrees: 49.2827,
            longitudeDegrees: -123.1207,
            calendar: cal
        )
        let countAfterCold = MeteorShower.nightBoundsCacheCount
        #expect(countAfterCold > 0)

        // Warm compute (cache hit)
        let warm = perseids.relevantOccurrence(
            at: refDate,
            latitudeDegrees: 49.2827,
            longitudeDegrees: -123.1207,
            calendar: cal
        )
        #expect(MeteorShower.nightBoundsCacheCount == countAfterCold)
        #expect(warm == cold)
        #expect(warm.peakNightStart == cold.peakNightStart)
        #expect(warm.peakNightEnd == cold.peakNightEnd)
        #expect(warm.visibilityEnd == cold.visibilityEnd)
    }

    @Test @MainActor func serializedLocationPersistenceLandsLastEnqueuedWriteInStrictOrder() async throws {
        let suiteName = "AstroPlanner.Test.SerialPersist.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let first = ObservingLocation(
            id: "serial-1", name: "First Site", latitude: 35.0, longitude: -111.0,
            elevationMeters: 1000, bortleClass: 4, isCurrentLocation: false,
            timeZoneIdentifier: "America/Phoenix"
        )
        let second = ObservingLocation(
            id: "serial-2", name: "Second Site", latitude: 40.0, longitude: -105.0,
            elevationMeters: 1600, bortleClass: 5, isCurrentLocation: false,
            timeZoneIdentifier: "America/Denver"
        )
        let third = ObservingLocation(
            id: "serial-3", name: "Third Site", latitude: 49.2, longitude: -123.1,
            elevationMeters: 50, bortleClass: 6, isCurrentLocation: false,
            timeZoneIdentifier: "America/Vancouver"
        )

        // 1. Direct monotonic sequence check on LocationPersistenceActor: out-of-order stale write is rejected.
        let actor = LocationPersistenceActor()
        await actor.persist(sequence: 5, active: third, currentGPS: nil, saved: [third], suiteName: suiteName)
        await actor.persist(sequence: 3, active: first, currentGPS: nil, saved: [first], suiteName: suiteName)

        let decodedAfterStale = try JSONDecoder().decode(
            ObservingLocation.self,
            from: try #require(defaults.data(forKey: "AstroPlanner.activeLocation.v2"))
        )
        #expect(decodedAfterStale.id == third.id)

        // 2. Rapid sequential enqueues via DashboardViewModel always land with the final enqueued site.
        let cacheURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("serial_persist_cache_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: cacheURL) }

        let vm = DashboardViewModel(
            weatherService: MockWeatherService(profile: .clearNight),
            cache: ForecastCache(fileURL: cacheURL),
            locationSwitchDebounceMs: 0,
            userDefaultsSuiteName: suiteName,
            recordLaunchAttempt: false
        )

        vm.enqueueLocationPersistence(active: first, currentGPS: nil, saved: [first])
        vm.enqueueLocationPersistence(active: second, currentGPS: nil, saved: [first, second])
        vm.enqueueLocationPersistence(active: third, currentGPS: nil, saved: [first, second, third])
        await vm.waitForLocationPersistence()

        let finalActive = try JSONDecoder().decode(
            ObservingLocation.self,
            from: try #require(defaults.data(forKey: "AstroPlanner.activeLocation.v2"))
        )
        let finalSaved = try JSONDecoder().decode(
            [ObservingLocation].self,
            from: try #require(defaults.data(forKey: "AstroPlanner.savedLocations.v2"))
        )
        #expect(finalActive.id == third.id)
        #expect(finalSaved.map(\.id) == [first.id, second.id, third.id])
    }
}

struct CloudConsensusTests {
    @Test func medianRejectsSingleModelOutliersAndSelectsConsistentLayers() {
        // Case 1: [0, 99, 94, 61, 80] -> median 80%, layers taken from the 80% model
        let samplesA: [CloudModelSample] = [
            CloudModelSample(total: 0, low: 0, mid: 0, high: 0),
            CloudModelSample(total: 99, low: 100, mid: 0, high: 0),
            CloudModelSample(total: 94, low: 64, mid: 0, high: 0),
            CloudModelSample(total: 61, low: 20, mid: 55, high: 10),
            CloudModelSample(total: 80, low: 45, mid: 70, high: 15)
        ]
        let resA = CloudConsensus.aggregate(explicitSamples: samplesA)
        #expect(resA.total == 80.0)
        #expect(resA.low == 45.0)
        #expect(resA.mid == 70.0)
        #expect(resA.high == 15.0)
        #expect(resA.spread == 99.0)
        #expect(resA.modelCount == 5)

        // Case 2: [100, 8, 97, 97, 100] -> median 97%, layers taken from a 97% model
        let samplesB: [CloudModelSample] = [
            CloudModelSample(total: 100, low: 14, mid: 100, high: 100),
            CloudModelSample(total: 8, low: 19, mid: 0, high: 0),
            CloudModelSample(total: 97, low: 64, mid: 50, high: 20),
            CloudModelSample(total: 97, low: 60, mid: 40, high: 30),
            CloudModelSample(total: 100, low: 50, mid: 100, high: 80)
        ]
        let resB = CloudConsensus.aggregate(explicitSamples: samplesB)
        #expect(resB.total == 97.0)
        #expect(resB.low == 64.0)
        #expect(resB.mid == 50.0)
        #expect(resB.high == 20.0)
        #expect(resB.spread == 92.0)
        #expect(resB.modelCount == 5)

        // Missing layer on closest-to-median model falls back to per-layer median
        let missingLayerSamples: [CloudModelSample] = [
            CloudModelSample(total: 80, low: nil, mid: 65, high: 10),
            CloudModelSample(total: 60, low: 30, mid: 40, high: 5),
            CloudModelSample(total: 90, low: 70, mid: 80, high: 20)
        ]
        let resMissing = CloudConsensus.aggregate(explicitSamples: missingLayerSamples)
        #expect(resMissing.total == 80.0)
        #expect(resMissing.low == 50.0) // median of [30, 70]
        #expect(resMissing.mid == 65.0)
        #expect(resMissing.high == 10.0)
    }

    @Test func nilValuesBeyondRegionalHorizonAreNeverCoercedToZero() {
        // Days 11-14: regional/short-horizon models return nil; only ecmwf_ifs returns 85%
        let explicit: [CloudModelSample] = [
            CloudModelSample(total: 85, low: 20, mid: 80, high: 50),
            CloudModelSample(total: nil, low: nil, mid: nil, high: nil),
            CloudModelSample(total: nil, low: nil, mid: nil, high: nil),
            CloudModelSample(total: nil, low: nil, mid: nil, high: nil)
        ]

        // With distinct GFS best_match = 95%, median is 90% (never dragged toward 0%)
        let withDistinctBestMatch = CloudConsensus.aggregate(
            explicitSamples: explicit,
            bestMatchFallback: CloudModelSample(total: 95, low: 30, mid: 90, high: 60)
        )
        #expect(withDistinctBestMatch.total == 90.0)
        #expect(withDistinctBestMatch.spread == 10.0)
        #expect(withDistinctBestMatch.modelCount == 2)

        // When best_match duplicates ecmwf_ifs identically (e.g., Europe/Asia), avoid double-counting
        let withDuplicateBestMatch = CloudConsensus.aggregate(
            explicitSamples: explicit,
            bestMatchFallback: CloudModelSample(total: 85, low: 20, mid: 80, high: 50)
        )
        #expect(withDuplicateBestMatch.total == 85.0)
        #expect(withDuplicateBestMatch.spread == nil)
        #expect(withDuplicateBestMatch.modelCount == 1)

        // Even if best_match is nil, single valid explicit model still yields 85%
        let withNilBestMatch = CloudConsensus.aggregate(
            explicitSamples: explicit,
            bestMatchFallback: CloudModelSample(total: nil, low: nil, mid: nil, high: nil)
        )
        #expect(withNilBestMatch.total == 85.0)
        #expect(withNilBestMatch.modelCount == 1)

        // When >= 2 explicit models are valid, best_match is dropped so a rogue 0% HRRR does not skew consensus
        let twoExplicit: [CloudModelSample] = [
            CloudModelSample(total: 90, low: 80, mid: 50, high: 10),
            CloudModelSample(total: 94, low: 85, mid: 60, high: 20)
        ]
        let droppedBestMatch = CloudConsensus.aggregate(
            explicitSamples: twoExplicit,
            bestMatchFallback: CloudModelSample(total: 0, low: 0, mid: 0, high: 0)
        )
        #expect(droppedBestMatch.total == 92.0)
        #expect(droppedBestMatch.spread == 4.0)
        #expect(droppedBestMatch.modelCount == 2)
    }

    @Test func decodeAndMergeHandlesGlobalOmittedRegionalModelsAndFallbacksCleanly() throws {
        let backboneJSON = """
        {
          "elevation": 14.0,
          "timezone": "America/Vancouver",
          "hourly": {
            "time": [1798221600, 1798225200, 1799100000],
            "temperature_2m": [5.2, 6.4, 4.0],
            "relative_humidity_2m": [89, 82, 85],
            "dew_point_2m": [3.5, 3.4, 1.8],
            "precipitation_probability": [18, 8, 10],
            "cloud_cover": [0, 0, 95],
            "cloud_cover_low": [0, 0, 40],
            "cloud_cover_mid": [0, 0, 90],
            "cloud_cover_high": [0, 0, 50],
            "visibility": [20000, 20000, 18000],
            "wind_speed_10m": [8, 10, 12],
            "wind_gusts_10m": [15, 18, 22]
          }
        }
        """.data(using: .utf8)!

        // Multi-model consensus with Nanaimo HRRR miss at hour 0/1, and days 11-14 nulls at hour 2
        let consensusJSON = """
        {
          "hourly": {
            "time": [1798221600, 1798225200, 1799100000],
            "cloud_cover_ecmwf_ifs": [47, 95, 85],
            "cloud_cover_low_ecmwf_ifs": [12, 40, 20],
            "cloud_cover_mid_ecmwf_ifs": [30, 85, 80],
            "cloud_cover_high_ecmwf_ifs": [10, 50, 45],
            "cloud_cover_icon_seamless": [80, 83, null],
            "cloud_cover_low_icon_seamless": [55, 60, null],
            "cloud_cover_mid_icon_seamless": [40, 75, null],
            "cloud_cover_high_icon_seamless": [5, 10, null],
            "cloud_cover_gem_seamless": [99, 29, null],
            "cloud_cover_low_gem_seamless": [100, 9, null],
            "cloud_cover_mid_gem_seamless": [0, 0, null],
            "cloud_cover_high_gem_seamless": [0, 9, null],
            "cloud_cover_gem_regional": [94, 97, null],
            "cloud_cover_low_gem_regional": [64, 64, null],
            "cloud_cover_mid_gem_regional": [0, 0, null],
            "cloud_cover_high_gem_regional": [0, 0, null]
          }
        }
        """.data(using: .utf8)!

        let merged = try OpenMeteoClient.decodeAndMerge(backboneData: backboneJSON, consensusData: consensusJSON)
        #expect(merged.hourly.count == 3)
        // Hour 0 (11 AM): median([47, 80, 94, 99]) = 87.0, spread = 52.0 (>= 40 -> disagreement)
        #expect(merged.hourly[0].cloudCoverTotal == 87.0)
        #expect(merged.hourly[0].cloudSpread == 52.0)
        #expect(merged.hourly[0].cloudModelCount == 4)
        #expect(merged.hourly[0].hasCloudModelDisagreement == true)
        // Hour 1 (12 PM): median([29, 83, 95, 97]) = 89.0, spread = 68.0
        #expect(merged.hourly[1].cloudCoverTotal == 89.0)
        #expect(merged.hourly[1].cloudSpread == 68.0)
        #expect(merged.hourly[1].cloudModelCount == 4)
        // Hour 2 (Day 11+): only ecmwf_ifs (85) + distinct best_match (95) -> median 90.0, never coerced to 0
        #expect(merged.hourly[2].cloudCoverTotal == 90.0)
        #expect(merged.hourly[2].cloudSpread == 10.0)
        #expect(merged.hourly[2].cloudModelCount == 2)
        #expect(merged.hourly[2].hasCloudModelDisagreement == false)

        // Omitted regional model (e.g., Tokyo without `gem_regional` keys) decodes cleanly
        let tokyoConsensusJSON = """
        {
          "hourly": {
            "time": [1798221600, 1798225200, 1799100000],
            "cloud_cover_ecmwf_ifs": [100, 90, 80],
            "cloud_cover_low_ecmwf_ifs": [80, 70, 50],
            "cloud_cover_mid_ecmwf_ifs": [90, 60, 40],
            "cloud_cover_high_ecmwf_ifs": [20, 10, 10],
            "cloud_cover_icon_seamless": [96, 85, null],
            "cloud_cover_low_icon_seamless": [75, 65, null],
            "cloud_cover_mid_icon_seamless": [85, 55, null],
            "cloud_cover_high_icon_seamless": [15, 5, null],
            "cloud_cover_gem_seamless": [92, 88, null],
            "cloud_cover_low_gem_seamless": [70, 60, null],
            "cloud_cover_mid_gem_seamless": [80, 50, null],
            "cloud_cover_high_gem_seamless": [10, 5, null]
          }
        }
        """.data(using: .utf8)!

        let tokyoMerged = try OpenMeteoClient.decodeAndMerge(backboneData: backboneJSON, consensusData: tokyoConsensusJSON)
        #expect(tokyoMerged.hourly[0].cloudCoverTotal == 96.0)
        #expect(tokyoMerged.hourly[0].cloudModelCount == 3)
        #expect(tokyoMerged.hourly[0].cloudSpread == 8.0)
        #expect(tokyoMerged.hourly[0].hasCloudModelDisagreement == false)

        // Fallback when consensus JSON fails (malformed or nil) degrades cleanly to best_match
        let malformedData = "{ not valid json".data(using: .utf8)!
        let fallbackFromError = try OpenMeteoClient.decodeAndMerge(backboneData: backboneJSON, consensusData: malformedData)
        #expect(fallbackFromError.hourly[0].cloudCoverTotal == 0.0)
        #expect(fallbackFromError.hourly[2].cloudCoverTotal == 95.0)
        #expect(fallbackFromError.hourly[0].cloudSpread == nil)
        #expect(fallbackFromError.hourly[0].cloudModelCount == 1)

        let fallbackFromNil = try OpenMeteoClient.decodeAndMerge(backboneData: backboneJSON, consensusData: nil)
        #expect(fallbackFromNil.hourly == fallbackFromError.hourly)
    }

    @Test func hourlyWeatherPointDecodesLegacyCachedJSONWithoutConsensusFields() throws {
        let legacyJSON = """
        {
          "date": 788313600,
          "cloudCoverTotal": 42,
          "cloudCoverLow": 10,
          "cloudCoverMid": 30,
          "cloudCoverHigh": 20,
          "temperatureC": 5.5,
          "relativeHumidity": 75,
          "dewPointC": 1.5,
          "windSpeedKph": 8,
          "windGustsKph": 14,
          "visibilityMeters": 20000,
          "precipitationProbability": 5
        }
        """.data(using: .utf8)!

        let point = try JSONDecoder().decode(HourlyWeatherPoint.self, from: legacyJSON)
        #expect(point.cloudCoverTotal == 42)
        #expect(point.cloudSpread == nil)
        #expect(point.cloudModelCount == nil)
        #expect(point.hasCloudModelDisagreement == false)
    }
}




