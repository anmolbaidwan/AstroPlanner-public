import Foundation
import Testing
@testable import AstroPlannerTV

struct TVLocationStoreTests {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suiteName = "AstroPlannerTVTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (defaults, suiteName)
    }

    private func makeSampleSite(
        id: String = "site-nanaimo",
        name: String = "Nanaimo, BC",
        latitude: Double = 49.1659,
        longitude: Double = -123.9401,
        bortleClass: Int = 5
    ) -> ObservingLocation {
        ObservingLocation(
            id: id,
            name: name,
            latitude: latitude,
            longitude: longitude,
            elevationMeters: 25,
            bortleClass: bortleClass,
            isCurrentLocation: false,
            timeZoneIdentifier: "America/Vancouver"
        )
    }

    @Test func startsEmptyWithZeroHardcodedPresets() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = TVLocationStore(userDefaults: defaults)
        #expect(store.savedLocations.isEmpty)
        #expect(store.selectedLocation == nil)
        #expect(store.hasSavedSites == false)
        #expect(store.serializedLocationsByteCount < 10_000)
    }

    @Test func migratesLegacyV1CustomSitesWhileDroppingHardcodedPresets() throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let legacyPreset = makeSampleSite(id: "preset-nanaimo", name: "Nanaimo, BC")
        let customSite = makeSampleSite(
            id: "place-35.198--111.651",
            name: "Flagstaff, AZ",
            latitude: 35.1983,
            longitude: -111.6513,
            bortleClass: 4
        )
        let encoded = try JSONEncoder().encode([legacyPreset, customSite])
        defaults.set(encoded, forKey: "AstroPlannerTV.savedLocations.v1")
        defaults.set(legacyPreset.id, forKey: "AstroPlannerTV.selectedLocationID.v1")

        let store = TVLocationStore(userDefaults: defaults)
        #expect(store.savedLocations.count == 1)
        #expect(store.savedLocations[0].id == customSite.id)
        #expect(store.selectedLocation?.id == customSite.id)
    }

    @Test func selectionBortleOverrideRemovalAndDisplayPreferencesPersistAcrossReload() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = TVLocationStore(userDefaults: defaults)
        let siteA = makeSampleSite(id: "place-a", name: "Jasper Dark Sky", latitude: 52.8737, longitude: -118.0814, bortleClass: 2)
        let siteB = makeSampleSite(id: "place-b", name: "Bryce Canyon", latitude: 37.5930, longitude: -112.1871, bortleClass: 2)

        store.selectLocation(siteA)
        store.selectLocation(siteB)
        store.updateBortleClass(1, for: siteB.id)
        store.setNightVision(true)
        store.setUnitSystem(.imperial)

        let reloaded = TVLocationStore(userDefaults: defaults)
        #expect(reloaded.savedLocations.count == 2)
        #expect(reloaded.selectedLocation?.id == siteB.id)
        #expect(reloaded.selectedLocation?.bortleClass == 1)
        #expect(reloaded.selectedLocation?.isBortleManualOverride == true)
        #expect(reloaded.nightVisionEnabled == true)
        #expect(reloaded.unitSystem == .imperial)

        reloaded.resetBortleToEstimate(for: siteB.id)
        #expect(reloaded.selectedLocation?.isBortleManualOverride == false)

        reloaded.removeLocation(siteB)
        #expect(reloaded.savedLocations.count == 1)
        #expect(reloaded.selectedLocation?.id == siteA.id)

        reloaded.removeLocation(siteA)
        #expect(reloaded.savedLocations.isEmpty)
        #expect(reloaded.selectedLocation == nil)
    }

    @Test func invalidCoordinatesAndDuplicatesAreSanitizedOnLoad() throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let nonFinite = ObservingLocation(
            id: "bad-nan",
            name: "NonFinite",
            latitude: .nan,
            longitude: -120,
            elevationMeters: nil,
            bortleClass: 4,
            isCurrentLocation: false
        )
        #expect(nonFinite.sanitized() == nil)

        let outOfRange = ObservingLocation(
            id: "clamped-1",
            name: "  ",
            latitude: 999.0,
            longitude: 200.0,
            elevationMeters: nil,
            bortleClass: 4,
            isCurrentLocation: false,
            timeZoneIdentifier: "GMT"
        )
        let valid = ObservingLocation(
            id: "ok-1",
            name: "Valid Site",
            latitude: 49.0,
            longitude: -123.0,
            elevationMeters: 50,
            bortleClass: 15,
            isCurrentLocation: false
        )
        let duplicate = ObservingLocation(
            id: "ok-1",
            name: "Duplicate Site",
            latitude: 50.0,
            longitude: -124.0,
            elevationMeters: 50,
            bortleClass: 2,
            isCurrentLocation: false
        )
        let encoded = try JSONEncoder().encode([outOfRange, valid, duplicate])
        defaults.set(encoded, forKey: "AstroPlannerTV.savedLocations.v2")

        let store = TVLocationStore(userDefaults: defaults)
        #expect(store.savedLocations.count == 2)
        #expect(store.savedLocations[0].id == "clamped-1")
        #expect(store.savedLocations[0].latitude == 90.0)
        #expect(store.savedLocations[0].longitude == -160.0)
        #expect(store.savedLocations[0].name == "Observing Site")
        #expect(store.savedLocations[0].timeZoneIdentifier == nil)
        #expect(store.savedLocations[1].id == "ok-1")
        #expect(store.savedLocations[1].bortleClass == 9)

        // Selecting a non-finite location must be ignored.
        let previousID = store.selectedLocation?.id
        store.selectLocation(nonFinite)
        #expect(store.selectedLocation?.id == previousID)
    }
}

struct MissionControlParityTests {
    private static let testLocation = ObservingLocation(
        id: "test-nanaimo",
        name: "Nanaimo, BC",
        latitude: 49.1659,
        longitude: -123.9401,
        elevationMeters: 25,
        bortleClass: 5,
        isCurrentLocation: false,
        timeZoneIdentifier: "America/Vancouver"
    )

    @Test func wark07OpenEndedWarningActsAsAsymmetricFloor() {
        let now = Date(timeIntervalSince1970: 1_766_400_000)
        let location = Self.testLocation
        let wark07 = NoaaGeomagneticBulletin(
            productId: "WARK07",
            messageCode: "WARK07",
            serialNumber: 1,
            kind: .warning,
            gScale: 3,
            issueTime: now.addingTimeInterval(-600),
            validFrom: now.addingTimeInterval(-300),
            validUntil: now.addingTimeInterval(3 * 3600),
            isOpenEnded: true
        )
        // Transient live 1-minute dip to Kp 2.3 must NOT drop the active G3+ warning banner.
        let sw = SpaceWeatherSnapshot(
            fetchedAt: now,
            kpIndex: 2.3,
            sourceName: "NOAA",
            forecast: [
                KpForecastPoint(time: now.addingTimeInterval(-1800), kp: 5.0, status: "estimated"),
                KpForecastPoint(time: now.addingTimeInterval(3600), kp: 6.7, status: "predicted")
            ],
            kpObservedAt: now,
            isObservedKp: true,
            kpSourceKind: .liveEstimated,
            noaaGScale: 0,
            bulletins: [wark07]
        )

        let vm = MissionControlViewModel()
        vm.applySnapshotForTesting(location: location, forecast: nil, spaceWeather: sw, now: now)

        #expect(vm.stormBanner != nil)
        #expect(vm.stormBanner?.storm.scale == 3)
        #expect(vm.stormBanner?.isOpenEnded == true)
        #expect(vm.stormBanner?.badgeCode == "G3+")
        #expect(vm.kpYAxisMax == 9.0)
    }

    @Test func kpTimelineYAxisStaysCompactBelow55AndExpandsAbove() {
        let now = Date(timeIntervalSince1970: 1_766_400_000)
        let compactPoints = [
            KpForecastPoint(time: now, kp: 3.3, status: "observed"),
            KpForecastPoint(time: now.addingTimeInterval(3 * 3600), kp: 4.7, status: "predicted")
        ]
        #expect(SpaceWeatherSnapshot.kpTimelineYAxisMax(for: compactPoints) == 6.0)

        let stormPoints = compactPoints + [
            KpForecastPoint(time: now.addingTimeInterval(6 * 3600), kp: 6.0, status: "predicted")
        ]
        #expect(SpaceWeatherSnapshot.kpTimelineYAxisMax(for: stormPoints) == 9.0)
    }

    @Test func nightBreakdownMatchesNightScorerCapsAtSevenDaysAndUnifiesTonightMoon() {
        let location = Self.testLocation
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = location.localTimeZone
        let eveningDay = cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 0))!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 13))!

        let twilight = AstronomyEngine.twilightSchedule(
            forNightStartingOn: eveningDay,
            latitudeDegrees: location.latitude,
            longitudeDegrees: location.longitude,
            calendar: cal
        )
        let window = twilight.effectiveImagingWindow!
        var hourly: [HourlyWeatherPoint] = []
        var cursor = window.start
        while cursor <= window.end {
            hourly.append(
                HourlyWeatherPoint(
                    date: cursor,
                    cloudCoverTotal: 10,
                    cloudCoverLow: 5,
                    cloudCoverMid: 5,
                    cloudCoverHigh: 0,
                    temperatureC: 4,
                    relativeHumidity: 72,
                    dewPointC: 0,
                    windSpeedKph: 8,
                    windGustsKph: 14,
                    visibilityMeters: 20_000,
                    precipitationProbability: 0,
                    seeingIndex: 4,
                    transparencyIndex: 4
                )
            )
            cursor = cursor.addingTimeInterval(3600)
        }

        // Deliberately give daily[0] an arbitrary initial moon illumination to verify canonical normalization.
        let daily = (0..<10).map { offset in
            DailyNightForecast(
                nightDate: cal.date(byAdding: .day, value: offset, to: eveningDay)!,
                cloudCoverPercent: 10,
                avgWindKph: 8,
                minTempC: 3,
                minDewSpreadC: 4,
                precipitationChance: 0,
                moonIllumination: 0.42,
                moonPhaseName: "Full Moon",
                moonSystemImage: "moonphase.full.moon",
                peakSeeingIndex: 4,
                isSeeingEstimated: false,
                score: 88,
                usesNauticalFallback: twilight.usesNauticalFallback,
                darknessStart: window.start,
                darknessEnd: window.end
            )
        }

        let forecast = WeatherForecast(
            fetchedAt: now,
            sourceName: "Test",
            elevationMeters: 25,
            hourly: hourly,
            daily: daily,
            spaceWeather: nil,
            sevenTimerAvailable: true,
            timeZoneIdentifier: location.timeZoneIdentifier
        )

        let vm = MissionControlViewModel()
        vm.applySnapshotForTesting(location: location, forecast: forecast, spaceWeather: nil, now: now)

        #expect(vm.dailyNights.count == 7)
        #expect(!vm.tonightHourlySamples.isEmpty)

        // Hero / Tonight and 7-Day `Tonight` card MUST share the exact same dark-window moon percentage.
        let expectedMoonIllum = NightScorer.darkWindowMoonIllumination(for: twilight, fallback: 0.42)
        let expectedMoonPct = (expectedMoonIllum * 100).safeRoundedInt()
        #expect(vm.tonightMoonIlluminationPercent == expectedMoonPct)
        #expect(vm.dailyNights[0].moonIlluminationPercent == expectedMoonPct)

        let breakdown = vm.hourlyBreakdown(for: vm.dailyNights[0], location: location)
        #expect(!breakdown.isEmpty)

        let expectedFirst = NightScorer.scoreHour(
            hourly.first { $0.date == breakdown[0].date }!,
            twilight: twilight,
            moonIllumination: expectedMoonIllum,
            latitudeDegrees: location.latitude,
            longitudeDegrees: location.longitude
        )
        #expect(breakdown[0].score == expectedFirst)
    }

    @Test func currentKpSlotSelectsActiveThreeHourWindow() {
        let base = Date(timeIntervalSince1970: 1_766_400_000)
        let p0 = KpForecastPoint(time: base.addingTimeInterval(-3 * 3600), kp: 2.0, status: "observed")
        let p1 = KpForecastPoint(time: base, kp: 4.3, status: "estimated")
        let p2 = KpForecastPoint(time: base.addingTimeInterval(3 * 3600), kp: 5.0, status: "predicted")

        let chosen = MissionControlViewModel.currentKpSlotID(
            in: [p0, p1, p2],
            now: base.addingTimeInterval(90 * 60)
        )
        #expect(chosen == p1.id)
    }

    @Test func tvNightHourlySampleFlagsCloudModelDisagreementAtFortyPercentSpread() {
        let now = Date(timeIntervalSince1970: 1_766_400_000)
        let agreed = TVNightHourlySample(
            date: now, score: 80, cloudCoverPercent: 20, windSpeedKph: 8, dewSpreadC: 4, seeingIndex: 4, cloudSpread: 39
        )
        let disagreed = TVNightHourlySample(
            date: now.addingTimeInterval(3600), score: 50, cloudCoverPercent: 60, windSpeedKph: 8, dewSpreadC: 4, seeingIndex: 4, cloudSpread: 40
        )
        let fallback = TVNightHourlySample(
            date: now.addingTimeInterval(7200), score: 70, cloudCoverPercent: 30, windSpeedKph: 8, dewSpreadC: 4, seeingIndex: 4
        )
        #expect(agreed.hasCloudModelDisagreement == false)
        #expect(disagreed.hasCloudModelDisagreement == true)
        #expect(fallback.hasCloudModelDisagreement == false)
    }
}
