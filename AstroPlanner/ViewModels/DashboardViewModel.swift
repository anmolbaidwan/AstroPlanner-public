import CoreLocation
import Foundation
import Observation
import SwiftUI
import UIKit

/// Serialized background persistence actor for location state in `UserDefaults`.
/// Enforces monotonic sequence numbers per suite so rapid location/Bortle/star edits
/// can never overwrite newer state with an earlier delayed write.
actor LocationPersistenceActor {
    static let shared = LocationPersistenceActor()

    private enum Keys {
        static let activeLocation = "AstroPlanner.activeLocation.v2"
        static let currentGPSLocation = "AstroPlanner.currentGPSLocation.v1"
        static let savedLocations = "AstroPlanner.savedLocations.v2"
    }

    private var lastAppliedSequenceBySuite: [String: UInt64] = [:]

    func persist(
        sequence: UInt64,
        active: ObservingLocation,
        currentGPS: ObservingLocation?,
        saved: [ObservingLocation]?,
        suiteName: String? = nil
    ) {
        let suiteKey = suiteName ?? "__standard__"
        if let last = lastAppliedSequenceBySuite[suiteKey], sequence < last {
            return
        }
        lastAppliedSequenceBySuite[suiteKey] = sequence

        let defaults = suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        if let activeData = try? JSONEncoder().encode(active) {
            defaults.set(activeData, forKey: Keys.activeLocation)
        }
        if let currentGPS,
           let gpsData = try? JSONEncoder().encode(currentGPS) {
            defaults.set(gpsData, forKey: Keys.currentGPSLocation)
        }
        if let saved,
           let savedData = try? JSONEncoder().encode(saved) {
            defaults.set(savedData, forKey: Keys.savedLocations)
        }
    }
}

@MainActor
@Observable
final class DashboardViewModel {
    // Location & saved sites (Current GPS is pinned separately; `savedLocations` holds only starred sites)
    var activeLocation: ObservingLocation
    var currentGPSLocation: ObservingLocation?
    var savedLocations: [ObservingLocation]

    // Rig profiles (Seestar S50 Pro pre-populated)
    var rigProfiles: [RigProfile]
    var activeRigId: String

    // Settings, notifications & non-dashboard UI state
    var unitSystem: UnitSystem
    var nightVisionEnabled: Bool
    var alertPreferences: AlertPreferences
    var notificationAuthState: NotificationService.AuthState = .notDetermined
    var pendingAlertsCount: Int = 0

    var isLocating = false
    var needsLocationSetup = false
    var locationNotice: String?
    var alertNotice: String?
    var testNotificationStatus: String?

    /// Single immutable dashboard snapshot published to `@MainActor` in ONE batched assignment
    /// so startup refresh and rapid location switches never trigger sequential redraw storms.
    private(set) var dashboard: DashboardPresentationState = .empty

    /// Shared space-weather / Aurora telemetry state owned by `DashboardViewModel` as the
    /// single source of truth for both Tonight and the Aurora (`PolarOvalSheet`) view.
    private var standaloneSpaceWeather: SpaceWeatherSnapshot?
    private(set) var auroraSolarWindL1: LiveSolarWindSnapshot?
    private(set) var auroraOvalMetadata: AuroraOvalMetadata?
    private(set) var auroraLocalSample: AuroraLocalSample?
    private(set) var auroraPolarImageNorth: UIImage?
    private(set) var auroraPolarImageSouth: UIImage?
    private(set) var isManualRefreshingAurora = false
    private(set) var isLoadingAuroraImage = false
    private(set) var auroraImageLoadFailed = false
    private(set) var isLoadingAuroraMetadata = false
    private(set) var isLoadingAuroraSolarWind = false
    private(set) var didAttemptAuroraSolarWind = false
    private(set) var spaceWeatherFastLastSyncedAt: Date?

    var snapshot: TonightSnapshot? { dashboard.snapshot }
    var formattedLastUpdated: String? { dashboard.formattedLastUpdated }
    var formattedFullLastUpdated: String? { dashboard.formattedFullLastUpdated }
    var weatherNotice: String? { dashboard.weatherNotice }
    var upcomingShowers: [MeteorShower] { dashboard.upcomingShowers }
    var featuredShowers: [MeteorShower] { dashboard.featuredShowers }
    var showerOccurrences: [String: MeteorShowerOccurrence] { dashboard.showerOccurrences }
    var showerBestViewingTimes: [String: String] { dashboard.showerBestViewingTimes }
    var isLoading: Bool { dashboard.isRefreshing }

    /// Single source of truth for live planetary Kp, forecasts, IMF Bz, and NOAA SWPC bulletins.
    var activeSpaceWeather: SpaceWeatherSnapshot? {
        dashboard.snapshot?.weather.spaceWeather ?? standaloneSpaceWeather
    }

    var localAuroraVisibility: LocalAuroraVisibility? {
        dashboard.snapshot?.localAurora
    }

    var activeStormBanner: TonightStormBanner? {
        dashboard.snapshot?.stormBanner
    }

    func auroraPolarImage(northernHemisphere: Bool) -> UIImage? {
        northernHemisphere ? auroraPolarImageNorth : auroraPolarImageSouth
    }

    private struct MemoryCacheEntry {
        let location: ObservingLocation
        let rig: RigProfile
        let state: DashboardPresentationState
        let cachedAt: Date
    }

    private nonisolated struct ComputedDashboardBundle: Sendable {
        let state: DashboardPresentationState
        let widgetSnapshot: AstroWidgetSnapshot
    }

    private let locationService: LocationService
    private let weatherService: any WeatherProviding
    private let spaceWeatherService: any SpaceWeatherProviding
    private let auroraOvalService: AuroraOvalService
    private let cache: ForecastCache
    private let notifications: NotificationService
    private let locationSwitchDebounceMs: Int
    private let hadSavedActiveLocationAtLaunch: Bool
    private var hasUserSelectedLocation = false

    private var hasBootstrapped = false
    private var locationSelectionGeneration: UInt64 = 0
    private var auroraRefreshGeneration: UInt64 = 0
    private var locationLoadTask: Task<Void, Never>?
    private var catalogHydrationTask: Task<Void, Never>?
    private var catalogWarmupTask: Task<Void, Never>?
    private var alertSyncTask: Task<Void, Never>?
    private var widgetSaveTask: Task<Void, Never>?
    private var auroraRefreshTask: Task<Void, Never>?
    private var auroraImageTask: Task<Void, Never>?
    private nonisolated final class ObserverTokenBox: @unchecked Sendable {
        var token: NSObjectProtocol?
    }

    private var locationPersistTask: Task<Void, Never>?
    private var locationPersistSequence: UInt64 = 0
    private nonisolated let memoryWarningObserverBox = ObserverTokenBox()

    /// Bounded in-memory snapshot cache keyed by `location.id` so switching back and forth
    /// between recently viewed saved locations returns instantaneously without disk I/O or JSON parsing.
    private var memorySnapshotCache: [String: MemoryCacheEntry] = [:]
    private var memoryCacheOrder: [String] = []
    private let maxMemoryCacheEntries = 4
    private let liveFreshnessInterval: TimeInterval = 120

    /// Exposed for unit testing cache bounds and memory-warning eviction.
    var memoryCacheCount: Int { memorySnapshotCache.count }
    var memoryCacheLimit: Int { maxMemoryCacheEntries }

    private nonisolated enum Keys {
        static let activeLocation = "AstroPlanner.activeLocation.v2"
        static let currentGPSLocation = "AstroPlanner.currentGPSLocation.v1"
        static let savedLocations = "AstroPlanner.savedLocations.v2"
        static let rigProfiles = "AstroPlanner.rigProfiles.v2"
        static let activeRigId = "AstroPlanner.activeRigId.v2"
        static let unitSystem = "AstroPlanner.unitSystem.v2"
        static let nightVision = "AstroPlanner.nightVision.v2"
        static let alertPrefs = "AstroPlanner.alertPreferences.v1"
        static let consecutiveLaunchCrashes = "AstroPlanner.consecutiveLaunchCrashes.v1"
    }

    private let userDefaultsSuiteName: String?
    private var userDefaults: UserDefaults {
        userDefaultsSuiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }
    private(set) var didRecoverFromLaunchCrashLoop: Bool = false
    private var didMarkFirstRenderClean: Bool = false

    var activeRig: RigProfile {
        rigProfiles.first(where: { $0.id == activeRigId }) ?? rigProfiles.first ?? RigProfile.seestarS50Pro
    }

    init(
        locationService: LocationService? = nil,
        weatherService: (any WeatherProviding)? = nil,
        spaceWeatherService: (any SpaceWeatherProviding)? = nil,
        auroraOvalService: AuroraOvalService = .shared,
        cache: ForecastCache = .shared,
        notifications: NotificationService? = nil,
        locationSwitchDebounceMs: Int = 200,
        userDefaultsSuiteName: String? = nil,
        recordLaunchAttempt: Bool = false
    ) {
        self.userDefaultsSuiteName = userDefaultsSuiteName
        let defaults = userDefaultsSuiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard

        self.locationService = locationService ?? LocationService()
        let resolvedSpaceWeather = spaceWeatherService ?? SpaceWeatherService()
        self.spaceWeatherService = resolvedSpaceWeather
        self.auroraOvalService = auroraOvalService
        self.weatherService = weatherService ?? CombinedAstroWeatherService(
            spaceWeather: resolvedSpaceWeather,
            auroraOval: auroraOvalService
        )
        self.cache = cache
        self.notifications = notifications ?? .shared
        self.locationSwitchDebounceMs = max(0, locationSwitchDebounceMs)

        let decodedSites = Self.decode([ObservingLocation].self, key: Keys.savedLocations, defaults: defaults)
        let rawLoadedSites = decodedSites?.compactMap { $0.sanitized() } ?? ObservingLocation.presets
        let legacyGPS = rawLoadedSites.first(where: \.isCurrentLocation)
        let starredSites = rawLoadedSites.filter { !$0.isCurrentLocation }
        self.savedLocations = starredSites

        var savedActive = Self.decode(ObservingLocation.self, key: Keys.activeLocation, defaults: defaults)?.sanitized()
        let savedGPS = Self.decode(ObservingLocation.self, key: Keys.currentGPSLocation, defaults: defaults)?.sanitized()
            ?? (savedActive?.isCurrentLocation == true ? savedActive : nil)
            ?? legacyGPS
        self.currentGPSLocation = savedGPS

        let safeDefaultLocation = ObservingLocation.presets.first ?? ObservingLocation(
            id: "preset-flagstaff",
            name: "Flagstaff, AZ",
            latitude: 35.1983,
            longitude: -111.6513,
            elevationMeters: 2106,
            bortleClass: 4,
            isCurrentLocation: false,
            timeZoneIdentifier: "America/Phoenix"
        )

        var quarantined = false
        if recordLaunchAttempt {
            let priorIncompleteLaunches = defaults.integer(forKey: Keys.consecutiveLaunchCrashes)
            if priorIncompleteLaunches >= 2 {
                quarantined = true
                savedActive = nil
                defaults.removeObject(forKey: Keys.activeLocation)
                defaults.set(1, forKey: Keys.consecutiveLaunchCrashes)
            } else {
                defaults.set(priorIncompleteLaunches + 1, forKey: Keys.consecutiveLaunchCrashes)
            }
        }
        self.didRecoverFromLaunchCrashLoop = quarantined

        self.hadSavedActiveLocationAtLaunch = (savedActive != nil)
        let initialLocation: ObservingLocation = quarantined
            ? safeDefaultLocation
            : (savedActive ?? savedGPS ?? starredSites.first ?? safeDefaultLocation)
        self.activeLocation = initialLocation

        let loadedRigs = Self.decode([RigProfile].self, key: Keys.rigProfiles, defaults: defaults) ?? RigProfile.defaultProfiles
        let resolvedRigs = loadedRigs.isEmpty ? RigProfile.defaultProfiles : loadedRigs
        self.rigProfiles = resolvedRigs
        self.activeRigId = defaults.string(forKey: Keys.activeRigId) ?? resolvedRigs[0].id

        self.unitSystem = Self.decode(UnitSystem.self, key: Keys.unitSystem, defaults: defaults) ?? .metric
        self.nightVisionEnabled = defaults.bool(forKey: Keys.nightVision)
        self.alertPreferences = Self.decode(AlertPreferences.self, key: Keys.alertPrefs, defaults: defaults) ?? .default

        // Synchronously hydrate shared space-weather / Aurora telemetry from in-memory caches
        // so opening PolarOvalSheet renders frame 0 immediately with zero blank placeholders.
        let cachedSW = resolvedSpaceWeather.cachedSnapshot()
        self.standaloneSpaceWeather = cachedSW
        self.auroraOvalMetadata = auroraOvalService.cachedMetadata()
        self.auroraLocalSample = cachedSW?.ovationSample
            ?? auroraOvalService.cachedLocalSample(
                latitude: initialLocation.latitude,
                longitude: initialLocation.longitude
            )
        let cachedWind = resolvedSpaceWeather.cachedLiveSolarWindL1()
        self.auroraSolarWindL1 = cachedWind
        self.didAttemptAuroraSolarWind = cachedWind != nil
        self.auroraPolarImageNorth = auroraOvalService.cachedPolarOvalImage(northernHemisphere: true)
        self.auroraPolarImageSouth = auroraOvalService.cachedPolarOvalImage(northernHemisphere: false)

        self.memoryWarningObserverBox.token = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleMemoryWarning()
            }
        }
    }

    deinit {
        if let obs = memoryWarningObserverBox.token {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    /// Evicts non-active cached dashboard snapshots and asks map tile caches to release decoded buffers
    /// under memory pressure while keeping the currently visible location snapshot intact.
    func handleMemoryWarning() {
        let activeID = activeLocation.id
        if let activeEntry = memorySnapshotCache[activeID] {
            memorySnapshotCache = [activeID: activeEntry]
            memoryCacheOrder = [activeID]
        } else {
            memorySnapshotCache.removeAll()
            memoryCacheOrder.removeAll()
        }
        OverzoomingTileOverlay.evictAllMemoryCaches()
    }

    // MARK: - Lifecycle

    /// Clears the consecutive-crash launch counter once the first dashboard snapshot renders cleanly,
    /// then warms the full offline OpenNGC catalog on a `.utility` background task so cold-launch
    /// Frame 1 stays uncontested while first-tap Targets remains instant.
    func markFirstDashboardRenderCompleted() {
        guard !didMarkFirstRenderClean else { return }
        didMarkFirstRenderClean = true
        userDefaults.set(0, forKey: Keys.consecutiveLaunchCrashes)
        schedulePostFirstFrameCatalogWarmup()
    }

    private func schedulePostFirstFrameCatalogWarmup() {
        guard !TargetCatalogStore.shared.isLoaded, catalogWarmupTask == nil else { return }
        catalogWarmupTask = Task.detached(priority: .utility) {
            _ = await TargetCatalogLoader.shared.loadPayload()
            await MainActor.run {
                TargetCatalogStore.shared.ensureLoaded()
            }
        }
    }

    func bootstrapIfNeeded() async {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true

        locationSelectionGeneration &+= 1
        let generation = locationSelectionGeneration
        let launchLocation = activeLocation
        let launchRig = activeRig
        let needsInitialGPS = !hadSavedActiveLocationAtLaunch && !didRecoverFromLaunchCrashLoop

        locationLoadTask?.cancel()
        let task = Task { [weak self] in
            guard let self else { return }

            // If 2-strike crash-loop quarantine triggered, wipe ForecastCache before loading.
            if self.didRecoverFromLaunchCrashLoop {
                await self.cache.clearAll()
                guard !Task.isCancelled, self.locationSelectionGeneration == generation else { return }
            }

            // 2. Load any cached forecast from background actor + validate astro-night rollover.
            //    If last night's dawn has passed, recompute tonight's upcoming evening immediately
            //    off @MainActor via @concurrent without displaying expired last-night hero values.
            let cached = await self.cache.load(for: launchLocation)
            guard !Task.isCancelled, self.locationSelectionGeneration == generation else { return }

            let now = Date()
            let usableCache = Self.usableCachedForecast(cached, for: launchLocation, at: now)

            let initialBundle = await Self.computeDashboardBundle(
                location: launchLocation,
                rig: launchRig,
                forecast: usableCache.forecast,
                lastUpdated: usableCache.lastUpdated,
                isCached: usableCache.isCached,
                weatherNotice: nil,
                isRefreshing: true,
                showcaseTargets: nil
            )
            guard !Task.isCancelled, self.locationSelectionGeneration == generation,
                  let initialBundle else { return }

            self.storeInMemoryCache(
                state: initialBundle.state.updating(isRefreshing: false),
                location: launchLocation,
                rig: launchRig
            )
            self.applyDashboardState(initialBundle.state)
            self.persistWidgetSnapshot(initialBundle.widgetSnapshot)

            // 3. Hydrate target reports in background as soon as OpenNGC finishes loading.
            self.scheduleCatalogHydration(for: generation)

            // 4. Refresh notification status + live network forecast concurrently off @MainActor.
            async let notifWork: Void = self.refreshNotificationStatus()
            if needsInitialGPS {
                await self.resolveGPSAndRefresh(generation: generation, fallbackSilently: true)
            } else {
                await self.performLiveRefresh(
                    for: launchLocation,
                    rig: launchRig,
                    generation: generation,
                    fallbackCachedForecast: cached
                )
            }
            _ = await notifWork
        }
        locationLoadTask = task
        await task.value
    }

    private func scheduleCatalogHydration(for expectedGeneration: UInt64) {
        catalogHydrationTask?.cancel()
        catalogHydrationTask = Task { [weak self] in
            let payload = await TargetCatalogLoader.shared.loadPayload()
            guard let self, !Task.isCancelled, self.locationSelectionGeneration == expectedGeneration else { return }
            guard let current = self.dashboard.snapshot else { return }
            if current.isTargetsCatalogReady && !current.targetReports.isEmpty { return }

            let location = self.activeLocation
            let rig = self.activeRig
            let refDate = current.generatedAt
            let twilight = current.twilight
            let moon = current.moon
            let showcase = payload.showcaseTargets

            let reports = await Self.computeTargetReports(
                targets: showcase,
                referenceDate: refDate,
                location: location,
                twilight: twilight,
                moon: moon,
                rig: rig,
                timeZone: current.displayTimeZone
            )

            guard !Task.isCancelled,
                  self.locationSelectionGeneration == expectedGeneration,
                  let latest = self.dashboard.snapshot,
                  latest.location.id == location.id else { return }

            let updatedSnapshot = TonightSnapshot(
                generatedAt: latest.generatedAt,
                location: latest.location,
                twilight: latest.twilight,
                moon: latest.moon,
                weather: latest.weather,
                summary: latest.summary,
                targetReports: reports,
                topVisibleTargets: Array(reports.filter(\.isVisibleTonight).prefix(4)),
                isTargetsCatalogReady: true,
                sunSamples: latest.sunSamples,
                moonSamples: latest.moonSamples,
                hourlyColumns: latest.hourlyColumns,
                formattedBestWindow: latest.formattedBestWindow,
                formattedPeakTime: latest.formattedPeakTime,
                isUsingCachedWeather: latest.isUsingCachedWeather,
                astroNightStartUTC: latest.astroNightStartUTC,
                astroNightEndUTC: latest.astroNightEndUTC,
                isAstroNightInProgress: latest.isAstroNightInProgress,
                astroNightLabel: latest.astroNightLabel,
                locationTimeZoneIdentifier: latest.locationTimeZoneIdentifier,
                localAurora: latest.localAurora,
                stormBanner: latest.stormBanner
            )
            let updatedState = self.dashboard.updating(snapshot: .some(updatedSnapshot))
            self.storeInMemoryCache(
                state: updatedState.updating(isRefreshing: false),
                location: location,
                rig: rig
            )
            self.applyDashboardState(updatedState)
        }
    }

    // MARK: - Locations

    /// Fire-and-track GPS refresh entry point for views (avoids untracked view-owned `Task`s).
    func requestCurrentLocation(fallbackSilently: Bool = false) {
        locationSelectionGeneration &+= 1
        let generation = locationSelectionGeneration
        locationLoadTask?.cancel()
        catalogHydrationTask?.cancel()
        alertSyncTask?.cancel()
        widgetSaveTask?.cancel()
        widgetSaveTask = nil
        auroraRefreshTask?.cancel()
        auroraRefreshTask = nil
        auroraImageTask?.cancel()
        auroraImageTask = nil

        locationLoadTask = Task { [weak self] in
            guard let self else { return }
            await self.resolveGPSAndRefresh(generation: generation, fallbackSilently: fallbackSilently)
        }
    }

    func useCurrentLocation(fallbackSilently: Bool = false) async {
        locationSelectionGeneration &+= 1
        let generation = locationSelectionGeneration
        locationLoadTask?.cancel()
        catalogHydrationTask?.cancel()
        alertSyncTask?.cancel()
        widgetSaveTask?.cancel()
        widgetSaveTask = nil
        auroraRefreshTask?.cancel()
        auroraRefreshTask = nil
        auroraImageTask?.cancel()
        auroraImageTask = nil

        let task = Task { [weak self] in
            guard let self else { return }
            await self.resolveGPSAndRefresh(generation: generation, fallbackSilently: fallbackSilently)
        }
        locationLoadTask = task
        await task.value
    }

    private func resolveGPSAndRefresh(generation: UInt64, fallbackSilently: Bool) async {
        isLocating = true
        locationNotice = nil
        defer { isLocating = false }

        let result = await locationService.fetchCurrentLocation()
        guard !Task.isCancelled, locationSelectionGeneration == generation else { return }

        switch result {
        case .success(var gpsLocation):
            needsLocationSetup = false
            // Preserve a manual Bortle override ONLY if the user is still near the same GPS site (<= 2 km).
            if activeLocation.isCurrentLocation && activeLocation.isBortleManualOverride {
                let prev = CLLocation(latitude: activeLocation.latitude, longitude: activeLocation.longitude)
                let next = CLLocation(latitude: gpsLocation.latitude, longitude: gpsLocation.longitude)
                if prev.distance(from: next) <= 2000 {
                    gpsLocation.bortleClass = activeLocation.bortleClass
                    gpsLocation.isBortleManualOverride = true
                }
            }
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                activeLocation = gpsLocation
                currentGPSLocation = gpsLocation
            }
            let allowedCacheIDs = allowedDiskCacheIDs(including: gpsLocation)
            await enqueueLocationPersistence(
                active: gpsLocation,
                currentGPS: gpsLocation,
                saved: nil
            ).value
            await cache.prune(keeping: allowedCacheIDs)
            guard !Task.isCancelled, locationSelectionGeneration == generation else { return }

            let cached = await cache.load(for: gpsLocation)
            guard !Task.isCancelled, locationSelectionGeneration == generation else { return }
            await performLiveRefresh(
                for: gpsLocation,
                rig: activeRig,
                generation: generation,
                fallbackCachedForecast: cached
            )
        case .failure(let error):
            if !hadSavedActiveLocationAtLaunch && !hasUserSelectedLocation {
                needsLocationSetup = true
            }
            if !fallbackSilently {
                locationNotice = error.localizedDescription
            } else if error == .permissionDenied {
                locationNotice = "Location disabled — using \(activeLocation.name)."
            }
            let currentLoc = activeLocation
            let cached = await cache.load(for: currentLoc)
            guard !Task.isCancelled, locationSelectionGeneration == generation else { return }
            await performLiveRefresh(
                for: currentLoc,
                rig: activeRig,
                generation: generation,
                fallbackCachedForecast: cached
            )
        }
    }

    /// Immediately updates the selected location title/ID so tapping feels instant,
    /// cancels any in-flight location load, serves recently viewed sites straight from memory,
    /// and debounces disk/network/scoring work so rapid spam-switching stays completely smooth.
    /// Does NOT auto-save unstarred sites to persistent Saved Sites storage.
    func selectLocation(_ rawLocation: ObservingLocation) {
        guard let sanitizedRaw = rawLocation.sanitized() else { return }

        // Cancel any in-flight location load, target hydration, aurora refresh/image, widget save, or alert sync immediately.
        locationLoadTask?.cancel()
        catalogHydrationTask?.cancel()
        alertSyncTask?.cancel()
        widgetSaveTask?.cancel()
        widgetSaveTask = nil
        auroraRefreshTask?.cancel()
        auroraRefreshTask = nil
        auroraImageTask?.cancel()
        auroraImageTask = nil

        // If this place matches an already-starred site, reuse the canonical starred entry.
        let location: ObservingLocation = {
            if !sanitizedRaw.isCurrentLocation,
               let starredMatch = savedLocations.first(where: { $0.representsSameSite(as: sanitizedRaw) }) {
                return starredMatch
            }
            return sanitizedRaw
        }()

        locationSelectionGeneration &+= 1
        let generation = locationSelectionGeneration
        let rig = activeRig

        // 1. Apply immediate selection + in-memory snapshot swap (if warm) with animations disabled.
        let cachedMemoryEntry = validMemoryCacheEntry(for: location, rig: rig)
        hasUserSelectedLocation = true
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            activeLocation = location
            if location.isCurrentLocation {
                currentGPSLocation = location
            }
            needsLocationSetup = false
            locationNotice = nil
            if let cachedMemoryEntry {
                dashboard = cachedMemoryEntry.state.updating(isRefreshing: false)
            }
            auroraLocalSample = cachedMemoryEntry?.state.snapshot?.weather.spaceWeather?.ovationSample
                ?? auroraOvalService.cachedLocalSample(
                    latitude: location.latitude,
                    longitude: location.longitude
                )
        }

        let debounceMs = locationSwitchDebounceMs
        let gpsCopy = currentGPSLocation
        let allowedCacheIDs = allowedDiskCacheIDs(including: location)

        // 2. Schedule single cancellable debounced background load for the settled location.
        locationLoadTask = Task { [weak self] in
            if debounceMs > 0 {
                try? await Task.sleep(for: .milliseconds(debounceMs))
            }
            guard let self, !Task.isCancelled, self.locationSelectionGeneration == generation else { return }

            let showcaseTargets: [CelestialTarget]? = TargetCatalogStore.shared.isLoaded
                ? TargetCatalogStore.shared.showcaseTargets
                : nil

            // Check whether our warm in-memory snapshot is already live and fresh (< 2 min old).
            if let memEntry = cachedMemoryEntry {
                // Warm cache entry already proved this location computes cleanly; safe to persist now.
                await self.enqueueLocationPersistence(
                    active: location,
                    currentGPS: gpsCopy,
                    saved: nil
                ).value
                await self.cache.prune(keeping: allowedCacheIDs)
                guard !Task.isCancelled, self.locationSelectionGeneration == generation else { return }

                let isLiveAndFresh = (memEntry.state.snapshot?.isUsingCachedWeather == false)
                    && Date().timeIntervalSince(memEntry.cachedAt) < self.liveFreshnessInterval
                if let snap = memEntry.state.snapshot, !snap.isTargetsCatalogReady {
                    self.scheduleCatalogHydration(for: generation)
                }
                if isLiveAndFresh {
                    self.scheduleAlertSync(for: generation)
                    return
                }
                // Warm cache hit (cached/offline or older than freshness window): quietly refresh live data.
                let fallbackCached = await self.cache.load(for: location)
                guard !Task.isCancelled, self.locationSelectionGeneration == generation else { return }
                await self.performLiveRefresh(
                    for: location,
                    rig: rig,
                    generation: generation,
                    fallbackCachedForecast: fallbackCached,
                    alreadyDisplayingLocation: true
                )
                return
            }

            // Cache miss: load from serialized background disk cache actor, validate astro-night rollover,
            // and compute off-main via @concurrent.
            let diskCached = await self.cache.load(for: location)
            guard !Task.isCancelled, self.locationSelectionGeneration == generation else { return }

            let usableCache = Self.usableCachedForecast(diskCached, for: location, at: Date())
            let initialBundle = await Self.computeDashboardBundle(
                location: location,
                rig: rig,
                forecast: usableCache.forecast,
                lastUpdated: usableCache.lastUpdated,
                isCached: usableCache.isCached,
                weatherNotice: nil,
                isRefreshing: true,
                showcaseTargets: showcaseTargets
            )
            guard !Task.isCancelled, self.locationSelectionGeneration == generation,
                  let initialBundle else { return }

            // Persist activeLocation ONLY AFTER computeDashboardBundle succeeds so a bad location
            // can never poison subsequent app launches.
            await self.enqueueLocationPersistence(
                active: location,
                currentGPS: gpsCopy,
                saved: nil
            ).value
            await self.cache.prune(keeping: allowedCacheIDs)
            guard !Task.isCancelled, self.locationSelectionGeneration == generation else { return }

            self.storeInMemoryCache(
                state: initialBundle.state.updating(isRefreshing: false),
                location: location,
                rig: rig
            )
            self.applyDashboardState(initialBundle.state)
            self.persistWidgetSnapshot(initialBundle.widgetSnapshot)

            if initialBundle.state.snapshot?.isTargetsCatalogReady == false {
                self.scheduleCatalogHydration(for: generation)
            }

            // Proceed to live network fetch for the settled location.
            await self.performLiveRefresh(
                for: location,
                rig: rig,
                generation: generation,
                fallbackCachedForecast: diskCached,
                alreadyDisplayingLocation: true
            )
        }
    }

    /// True if `location` is currently starred in persistent Saved Sites. (`Current GPS` is pinned separately.)
    func isLocationSaved(_ location: ObservingLocation) -> Bool {
        guard !location.isCurrentLocation else { return false }
        return savedLocations.contains(where: { $0.representsSameSite(as: location) })
    }

    /// Heuristic match for autocomplete suggestion rows before coordinate resolution.
    func isSuggestionSaved(_ suggestion: LocationAutocompleteSuggestion) -> Bool {
        let titleNorm = suggestion.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !titleNorm.isEmpty else { return false }
        let fullCandidate = suggestion.subtitle.isEmpty
            ? titleNorm
            : "\(titleNorm), \(suggestion.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
        return savedLocations.contains { site in
            let siteFull = site.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let siteShort = site.name.split(separator: ",").first
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() } ?? siteFull
            return siteFull == fullCandidate || siteFull == titleNorm || siteShort == titleNorm
        }
    }

    /// Explicit Star / Unstar toggle for saved sites.
    func toggleSavedLocation(_ location: ObservingLocation) {
        guard !location.isCurrentLocation else { return }
        if let existing = savedLocations.first(where: { $0.representsSameSite(as: location) }) {
            unstarLocation(existing)
        } else {
            starLocation(location)
        }
    }

    func starLocation(_ location: ObservingLocation) {
        guard !location.isCurrentLocation else { return }
        if let idx = savedLocations.firstIndex(where: { $0.representsSameSite(as: location) }) {
            savedLocations[idx] = location
        } else {
            savedLocations.insert(location, at: 0)
        }
        let updatedSaved = savedLocations
        let currentActive = activeLocation
        let gpsCopy = currentGPSLocation
        let snapshotWeather: (forecast: WeatherForecast, nightEnd: Date?)? = {
            guard let snap = dashboard.snapshot,
                  snap.location.representsSameSite(as: location),
                  !snap.weather.hourly.isEmpty else { return nil }
            return (snap.weather, snap.astroNightEndUTC)
        }()
        let cacheActor = cache
        enqueueLocationPersistence(active: currentActive, currentGPS: gpsCopy, saved: updatedSaved)

        if let snapshotWeather {
            Task.detached(priority: .utility) {
                await cacheActor.save(
                    snapshotWeather.forecast,
                    for: location.id,
                    astroNightEndUTC: snapshotWeather.nightEnd,
                    latitude: location.latitude,
                    longitude: location.longitude
                )
            }
        }
    }

    func unstarLocation(_ location: ObservingLocation) {
        let matchedIDs = Set(
            savedLocations
                .filter { $0.representsSameSite(as: location) }
                .map(\.id)
        ).union([location.id])
        savedLocations.removeAll { $0.representsSameSite(as: location) }

        let updatedSaved = savedLocations
        let currentActive = activeLocation
        let gpsCopy = currentGPSLocation
        let cacheActor = cache
        enqueueLocationPersistence(active: currentActive, currentGPS: gpsCopy, saved: updatedSaved)

        Task.detached(priority: .utility) {
            for id in matchedIDs {
                await cacheActor.remove(for: id)
            }
        }
    }

    func updateBortleClass(_ bortle: Int) {
        activeLocation.bortleClass = max(1, min(9, bortle))
        activeLocation.isBortleManualOverride = true
        if activeLocation.isCurrentLocation {
            currentGPSLocation = activeLocation
        }
        let updatedSaved = updateStarredLocationInPlaceIfPresent(activeLocation)
        memorySnapshotCache.removeValue(forKey: activeLocation.id)
        enqueueLocationPersistence(active: activeLocation, currentGPS: currentGPSLocation, saved: updatedSaved)
        recomputeSnapshotPreservingWeather()
    }

    func resetBortleToEstimate() {
        let estimate = BortleEstimator.estimate(for: activeLocation.coordinate)
        activeLocation.bortleClass = estimate.bortleClass
        activeLocation.isBortleManualOverride = false
        if activeLocation.isCurrentLocation {
            currentGPSLocation = activeLocation
        }
        let updatedSaved = updateStarredLocationInPlaceIfPresent(activeLocation)
        memorySnapshotCache.removeValue(forKey: activeLocation.id)
        enqueueLocationPersistence(
            active: activeLocation,
            currentGPS: currentGPSLocation,
            saved: updatedSaved
        )
        recomputeSnapshotPreservingWeather()
    }

    func resolveSuggestion(_ suggestion: LocationAutocompleteSuggestion) async -> ObservingLocation? {
        guard let resolved = await locationService.resolveSuggestion(suggestion) else { return nil }
        if let starredMatch = savedLocations.first(where: { $0.representsSameSite(as: resolved) }) {
            return starredMatch
        }
        return resolved
    }

    func searchPlaces(_ query: String) async -> [ObservingLocation] {
        let results = await locationService.searchLocations(query: query)
        return results.map { item in
            savedLocations.first(where: { $0.representsSameSite(as: item) }) ?? item
        }
    }

    /// Updates an already-starred site in place (e.g. elevation, timezone, or Bortle override)
    /// without ever auto-inserting unstarred ephemeral locations into `savedLocations`.
    private func updateStarredLocationInPlaceIfPresent(_ location: ObservingLocation) -> [ObservingLocation]? {
        guard !location.isCurrentLocation,
              let idx = savedLocations.firstIndex(where: { $0.representsSameSite(as: location) }) else {
            return nil
        }
        savedLocations[idx] = location
        return savedLocations
    }

    /// Disk cache whitelist: `Current GPS`, all starred sites, and the single currently active site
    /// (for offline relaunch). Unstarred previously-viewed sites are pruned automatically.
    private func allowedDiskCacheIDs(including active: ObservingLocation? = nil) -> Set<String> {
        var ids = Set(savedLocations.map(\.id))
        ids.insert("current-gps")
        if let gps = currentGPSLocation {
            ids.insert(gps.id)
        }
        if let active {
            ids.insert(active.id)
        } else {
            ids.insert(activeLocation.id)
        }
        return ids
    }

    // MARK: - Rig Profiles

    func selectRig(_ rig: RigProfile) {
        activeRigId = rig.id
        UserDefaults.standard.set(rig.id, forKey: Keys.activeRigId)
        invalidateMemorySnapshotCache()
        recomputeSnapshotPreservingWeather()
    }

    func saveRig(_ rig: RigProfile) {
        if let idx = rigProfiles.firstIndex(where: { $0.id == rig.id }) {
            rigProfiles[idx] = rig
        } else {
            rigProfiles.append(rig)
        }
        Self.encode(rigProfiles, key: Keys.rigProfiles)
        if activeRigId == rig.id {
            invalidateMemorySnapshotCache()
            recomputeSnapshotPreservingWeather()
        }
    }

    func deleteRig(_ rig: RigProfile) {
        guard rigProfiles.count > 1 else { return }
        rigProfiles.removeAll { $0.id == rig.id }
        Self.encode(rigProfiles, key: Keys.rigProfiles)
        if activeRigId == rig.id, let first = rigProfiles.first {
            activeRigId = first.id
            UserDefaults.standard.set(first.id, forKey: Keys.activeRigId)
        }
        invalidateMemorySnapshotCache()
        recomputeSnapshotPreservingWeather()
    }

    func setActiveRigOpticsMode(_ mode: SeestarOpticsMode) {
        guard let idx = rigProfiles.firstIndex(where: { $0.id == activeRigId }) else { return }
        rigProfiles[idx].activeOpticsMode = mode
        Self.encode(rigProfiles, key: Keys.rigProfiles)
        invalidateMemorySnapshotCache()
        recomputeSnapshotPreservingWeather()
    }

    func setActiveRigMountMode(_ mode: MountMode) {
        guard let idx = rigProfiles.firstIndex(where: { $0.id == activeRigId }) else { return }
        rigProfiles[idx].mountMode = mode
        Self.encode(rigProfiles, key: Keys.rigProfiles)
        invalidateMemorySnapshotCache()
        recomputeSnapshotPreservingWeather()
    }

    // MARK: - Notifications & Alerts

    func refreshNotificationStatus() async {
        notificationAuthState = await notifications.authorizationStatus()
        pendingAlertsCount = await notifications.pendingManagedCount()
    }

    func updateAlertPreference(_ update: (inout AlertPreferences) -> Void) async {
        var next = alertPreferences
        update(&next)
        alertPreferences = next
        Self.encode(next, key: Keys.alertPrefs)
        alertNotice = nil

        let anyEnabled = next.meteorShowerAlerts || next.clearSkyAlerts || next.auroraAlerts
        if anyEnabled {
            let currentStatus = await notifications.authorizationStatus()
            if currentStatus == .notDetermined {
                let granted = await notifications.requestAuthorization()
                if !granted {
                    alertNotice = "Notifications denied — enable in iOS Settings to receive alerts."
                }
            } else if currentStatus == .denied {
                alertNotice = "Notifications are disabled in iOS Settings."
            }
        }

        await syncAlerts()
    }

    func syncAlerts() async {
        await notifications.syncAllAlerts(
            preferences: alertPreferences,
            location: activeLocation,
            forecast: dashboard.snapshot?.weather,
            showers: dashboard.upcomingShowers.isEmpty ? nil : dashboard.upcomingShowers
        )
        await refreshNotificationStatus()
    }

    func sendTestNotification() async {
        alertNotice = nil
        let result = await notifications.sendTestNotification(
            location: activeLocation,
            spaceWeather: dashboard.snapshot?.weather.spaceWeather,
            nextShower: dashboard.upcomingShowers.first
        )
        await refreshNotificationStatus()

        switch result {
        case .scheduled:
            testNotificationStatus = "Test notification scheduled — banner arriving in 2s."
        case .denied:
            testNotificationStatus = nil
            alertNotice = "Notifications are disabled in iOS Settings."
        case .failed:
            testNotificationStatus = nil
            alertNotice = "Unable to schedule test notification."
        }
    }

    // MARK: - Settings

    func toggleNightVision() {
        nightVisionEnabled.toggle()
        UserDefaults.standard.set(nightVisionEnabled, forKey: Keys.nightVision)
    }

    func setNightVision(_ enabled: Bool) {
        nightVisionEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Keys.nightVision)
    }

    func setUnitSystem(_ system: UnitSystem) {
        unitSystem = system
        Self.encode(system, key: Keys.unitSystem)
    }

    func clearCache() async {
        invalidateMemorySnapshotCache()
        await cache.clearAll()
        applyDashboardState(
            dashboard.updating(
                lastUpdated: .some(nil),
                formattedLastUpdated: .some(nil),
                formattedFullLastUpdated: .some(nil)
            )
        )
    }

    // MARK: - Forecast Fetching

    func refreshForecast(forceRefreshSpaceWeather: Bool = true) async {
        locationLoadTask?.cancel()
        alertSyncTask?.cancel()
        locationSelectionGeneration &+= 1
        let generation = locationSelectionGeneration
        let location = activeLocation
        let rig = activeRig

        let task = Task { [weak self] in
            guard let self else { return }
            let cached = await self.cache.load(for: location)
            guard !Task.isCancelled, self.locationSelectionGeneration == generation else { return }
            await self.performLiveRefresh(
                for: location,
                rig: rig,
                generation: generation,
                fallbackCachedForecast: cached,
                alreadyDisplayingLocation: self.dashboard.snapshot?.location.id == location.id,
                forceRefreshSpaceWeather: forceRefreshSpaceWeather
            )
        }
        locationLoadTask = task
        await task.value
    }

    // MARK: - Unified Aurora & Space Weather Sync (Single Source of Truth)

    /// Refreshes ONLY NOAA SWPC space weather, L1 solar wind, OVATION local probability/metadata,
    /// and the active hemisphere Polar Oval image — never re-downloading Open-Meteo or 7Timer! weather.
    /// Updates `DashboardViewModel`'s shared space-weather state, immediately recomputes
    /// `localAurora` and `stormBanner` for Tonight, refreshes per-source cooldown timestamps,
    /// and syncs both `memorySnapshotCache` and `ForecastCache`.
    func refreshAuroraSpaceWeather(
        force: Bool,
        northernHemisphere: Bool,
        now: Date = Date()
    ) async {
        if let existing = auroraRefreshTask {
            if !force || isManualRefreshingAurora {
                await existing.value
                return
            }
            existing.cancel()
            auroraRefreshTask = nil
        }

        let targetLocation = activeLocation
        let generation = locationSelectionGeneration
        auroraRefreshGeneration &+= 1
        let refreshGen = auroraRefreshGeneration
        let swService = spaceWeatherService
        let ovalService = auroraOvalService

        let task = Task { [weak self] in
            guard let self else { return }

            if force {
                self.isManualRefreshingAurora = true
            }
            if self.auroraPolarImage(northernHemisphere: northernHemisphere) == nil {
                self.isLoadingAuroraImage = true
            }
            if self.auroraOvalMetadata == nil {
                self.isLoadingAuroraMetadata = true
            }
            if self.auroraSolarWindL1 == nil {
                self.isLoadingAuroraSolarWind = true
            }

            defer {
                self.isManualRefreshingAurora = false
                self.isLoadingAuroraImage = false
                self.isLoadingAuroraMetadata = false
                self.isLoadingAuroraSolarWind = false
                self.didAttemptAuroraSolarWind = true
            }

            await withTaskGroup(of: Void.self) { group in
                // 1. Visible hemisphere Polar Oval image ONLY (3-min cooldown; lazy-loads other hemisphere on toggle)
                group.addTask {
                    let fetchedImage = try? await ovalService.fetchPolarOvalImage(
                        northernHemisphere: northernHemisphere,
                        forceRefresh: force,
                        now: now
                    )
                    await MainActor.run {
                        guard !Task.isCancelled else { return }
                        if let fetchedImage {
                            if northernHemisphere {
                                self.auroraPolarImageNorth = fetchedImage
                            } else {
                                self.auroraPolarImageSouth = fetchedImage
                            }
                            self.auroraImageLoadFailed = false
                        } else if self.auroraPolarImage(northernHemisphere: northernHemisphere) == nil {
                            self.auroraImageLoadFailed = true
                        }
                        self.isLoadingAuroraImage = false
                    }
                }

                // 2. OVATION metadata + local location sample (3-min cooldown, single deduplicated download)
                group.addTask {
                    let ovation = try? await ovalService.fetchMetadataAndLocalSample(
                        latitude: targetLocation.latitude,
                        longitude: targetLocation.longitude,
                        forceRefresh: force,
                        now: now
                    )
                    await MainActor.run {
                        guard !Task.isCancelled, self.locationSelectionGeneration == generation else { return }
                        if let ovation {
                            self.auroraOvalMetadata = ovation.metadata
                            self.auroraLocalSample = ovation.sample
                        }
                        self.isLoadingAuroraMetadata = false
                    }
                    if let ovation {
                        await self.applyOvationSampleUpdate(
                            ovation.sample,
                            for: targetLocation,
                            generation: generation,
                            at: now
                        )
                    }
                }

                // 3. Live L1 solar wind (rtsw_mag_1m.json + rtsw_wind_1m.json, 3-min cooldown)
                group.addTask {
                    let wind = await swService.fetchLiveSolarWindL1(forceRefresh: force, now: now)
                    await MainActor.run {
                        guard !Task.isCancelled else { return }
                        if let wind {
                            self.auroraSolarWindL1 = wind
                        }
                        self.isLoadingAuroraSolarWind = false
                        self.didAttemptAuroraSolarWind = true
                    }
                }

                // 4. Space weather snapshot (live 1m Kp 3-min cooldown; 3h Kp + 3-day forecast + alerts + scales 10-min cooldown)
                group.addTask {
                    let fetchedSW = try? await swService.fetchCurrentKp(forceRefresh: force, now: now)
                    guard !Task.isCancelled, let fetchedSW else { return }
                    await self.applyUpdatedSpaceWeather(
                        fetchedSW,
                        for: targetLocation,
                        generation: generation,
                        at: now
                    )
                }
            }

            guard !Task.isCancelled else { return }
            self.spaceWeatherFastLastSyncedAt = await swService.fastFeedLastSyncedAt()
        }

        auroraRefreshTask = task
        await task.value
        if auroraRefreshGeneration == refreshGen {
            auroraRefreshTask = nil
        }
    }

    /// Lazily loads ONLY the requested hemisphere's Polar Oval projection image on toggle,
    /// hydrating immediately from `AuroraOvalService` cache if present.
    func loadAuroraHemisphereImage(northernHemisphere: Bool, force: Bool = false) {
        auroraImageTask?.cancel()
        if auroraPolarImage(northernHemisphere: northernHemisphere) == nil,
           let cached = auroraOvalService.cachedPolarOvalImage(northernHemisphere: northernHemisphere) {
            if northernHemisphere {
                auroraPolarImageNorth = cached
            } else {
                auroraPolarImageSouth = cached
            }
        }
        auroraImageLoadFailed = false
        if auroraPolarImage(northernHemisphere: northernHemisphere) == nil {
            isLoadingAuroraImage = true
        }

        let ovalService = auroraOvalService
        auroraImageTask = Task { [weak self] in
            let fetchedImage = try? await ovalService.fetchPolarOvalImage(
                northernHemisphere: northernHemisphere,
                forceRefresh: force
            )
            guard let self, !Task.isCancelled else { return }
            if let fetchedImage {
                if northernHemisphere {
                    self.auroraPolarImageNorth = fetchedImage
                } else {
                    self.auroraPolarImageSouth = fetchedImage
                }
                self.auroraImageLoadFailed = false
            } else if self.auroraPolarImage(northernHemisphere: northernHemisphere) == nil {
                self.auroraImageLoadFailed = true
            }
            self.isLoadingAuroraImage = false
            self.auroraImageTask = nil
        }
    }

    /// Merges a freshly fetched `SpaceWeatherSnapshot` into `DashboardViewModel`'s active state,
    /// immediately recomputing `localAurora` and `stormBanner` on `@MainActor`, and updating both
    /// `memorySnapshotCache` and `ForecastCache` (under existing disk-cache whitelist rules).
    private func applyUpdatedSpaceWeather(
        _ incomingSpaceWeather: SpaceWeatherSnapshot,
        for location: ObservingLocation,
        generation: UInt64,
        at now: Date
    ) async {
        guard !Task.isCancelled,
              locationSelectionGeneration == generation,
              activeLocation.id == location.id else { return }

        let mergedSample = incomingSpaceWeather.ovationSample ?? auroraLocalSample
        let mergedSW = incomingSpaceWeather.withOvationSample(mergedSample)
        if let sample = mergedSW.ovationSample {
            auroraLocalSample = sample
        }
        standaloneSpaceWeather = mergedSW
        spaceWeatherService.storeCachedSnapshot(mergedSW)

        guard let currentSnapshot = dashboard.snapshot,
              currentSnapshot.location.id == location.id else { return }

        if currentSnapshot.weather.spaceWeather == mergedSW {
            return
        }

        let updatedWeather = currentSnapshot.weather.withSpaceWeather(mergedSW)
        let updatedLocalAurora = LocalAuroraVisibility.evaluate(
            spaceWeather: mergedSW,
            location: currentSnapshot.location,
            hourly: updatedWeather.hourly,
            moon: currentSnapshot.moon,
            now: now,
            timeZone: currentSnapshot.displayTimeZone
        )
        let updatedStormBanner = TonightStormBanner.evaluate(
            spaceWeather: mergedSW,
            visibility: updatedLocalAurora,
            astroNight: currentSnapshot.twilight.activeNightInterval,
            now: now,
            timeZone: currentSnapshot.displayTimeZone
        )
        let updatedSnapshot = currentSnapshot.withUpdatedSpaceWeather(
            weather: updatedWeather,
            localAurora: updatedLocalAurora,
            stormBanner: updatedStormBanner
        )
        let updatedState = dashboard.updating(snapshot: .some(updatedSnapshot))

        storeInMemoryCache(
            state: updatedState.updating(isRefreshing: false),
            location: currentSnapshot.location,
            rig: activeRig
        )
        applyDashboardState(updatedState)
        persistWidgetSnapshot(Self.makeWidgetSnapshot(from: updatedSnapshot))

        let shouldWriteDiskCache = currentSnapshot.location.isCurrentLocation
            || isLocationSaved(currentSnapshot.location)
            || currentSnapshot.location.id == activeLocation.id
        if shouldWriteDiskCache {
            let latestWeather = dashboard.snapshot?.location.id == currentSnapshot.location.id
                ? (dashboard.snapshot?.weather ?? updatedWeather)
                : updatedWeather
            await cache.save(
                latestWeather,
                for: currentSnapshot.location.id,
                astroNightEndUTC: currentSnapshot.astroNightEndUTC,
                latitude: currentSnapshot.location.latitude,
                longitude: currentSnapshot.location.longitude
            )
        }
    }

    private func applyOvationSampleUpdate(
        _ sample: AuroraLocalSample,
        for location: ObservingLocation,
        generation: UInt64,
        at now: Date
    ) async {
        guard !Task.isCancelled,
              locationSelectionGeneration == generation,
              activeLocation.id == location.id,
              let baseSW = activeSpaceWeather else { return }
        guard baseSW.ovationSample != sample else { return }
        await applyUpdatedSpaceWeather(
            baseSW.withOvationSample(sample),
            for: location,
            generation: generation,
            at: now
        )
    }

    private func syncAuroraStateAfterDashboardUpdate(snapshot: TonightSnapshot?) async {
        if let sw = snapshot?.weather.spaceWeather {
            standaloneSpaceWeather = sw
            spaceWeatherService.storeCachedSnapshot(sw)
            if let sample = sw.ovationSample {
                auroraLocalSample = sample
            } else if let loc = snapshot?.location {
                auroraLocalSample = auroraOvalService.cachedLocalSample(
                    latitude: loc.latitude,
                    longitude: loc.longitude
                )
            }
        }
        if let meta = auroraOvalService.cachedMetadata() {
            auroraOvalMetadata = meta
        }
        if let wind = spaceWeatherService.cachedLiveSolarWindL1() {
            auroraSolarWindL1 = wind
            didAttemptAuroraSolarWind = true
        }
        spaceWeatherFastLastSyncedAt = await spaceWeatherService.fastFeedLastSyncedAt()
    }

    /// Exposes the warm in-memory snapshot cache entry for verification in unit tests.
    func memoryCachedSnapshot(for locationId: String) -> TonightSnapshot? {
        memorySnapshotCache[locationId]?.state.snapshot
    }

    private func performLiveRefresh(
        for location: ObservingLocation,
        rig: RigProfile,
        generation: UInt64,
        fallbackCachedForecast: CachedLocationForecast?,
        alreadyDisplayingLocation: Bool = false,
        forceRefreshSpaceWeather: Bool = false
    ) async {
        guard !Task.isCancelled, locationSelectionGeneration == generation else { return }

        if !dashboard.isRefreshing || dashboard.weatherNotice != nil {
            applyDashboardState(dashboard.updating(weatherNotice: .some(nil), isRefreshing: true))
        }

        do {
            let forecast = try await weatherService.fetchForecast(
                for: location.coordinate,
                forceRefreshSpaceWeather: forceRefreshSpaceWeather
            )
            guard !Task.isCancelled, locationSelectionGeneration == generation else { return }

            var resolvedLocation = location
            var locationUpdated = false
            if let elevation = forecast.elevationMeters, elevation.isFinite, resolvedLocation.elevationMeters == nil {
                resolvedLocation.elevationMeters = elevation
                locationUpdated = true
            }
            if let tzID = forecast.timeZoneIdentifier,
               Self.shouldAdoptForecastTimeZone(
                   tzID,
                   replacing: resolvedLocation.timeZoneIdentifier,
                   longitude: resolvedLocation.longitude
               ) {
                resolvedLocation.timeZoneIdentifier = tzID
                locationUpdated = true
            }

            let showcaseTargets: [CelestialTarget]? = TargetCatalogStore.shared.isLoaded
                ? TargetCatalogStore.shared.showcaseTargets
                : nil

            let built = await Self.computeDashboardBundle(
                location: resolvedLocation,
                rig: rig,
                forecast: forecast,
                lastUpdated: forecast.fetchedAt,
                isCached: false,
                weatherNotice: nil,
                isRefreshing: false,
                showcaseTargets: showcaseTargets
            )
            guard !Task.isCancelled, locationSelectionGeneration == generation, let built else { return }

            if locationUpdated {
                activeLocation = resolvedLocation
                if resolvedLocation.isCurrentLocation {
                    currentGPSLocation = resolvedLocation
                }
                let updatedSaved = updateStarredLocationInPlaceIfPresent(resolvedLocation)
                enqueueLocationPersistence(
                    active: resolvedLocation,
                    currentGPS: currentGPSLocation,
                    saved: updatedSaved
                )
            }

            // Persist to serialized background disk cache ONLY for Current GPS, starred sites,
            // and the single currently active site (for offline relaunch), pruning stale unstarred entries.
            let shouldWriteDiskCache = resolvedLocation.isCurrentLocation
                || isLocationSaved(resolvedLocation)
                || resolvedLocation.id == activeLocation.id
            if shouldWriteDiskCache {
                await cache.save(
                    forecast,
                    for: resolvedLocation.id,
                    astroNightEndUTC: built.state.snapshot?.astroNightEndUTC,
                    latitude: resolvedLocation.latitude,
                    longitude: resolvedLocation.longitude
                )
                await cache.prune(keeping: allowedDiskCacheIDs(including: resolvedLocation))
            }
            guard !Task.isCancelled, locationSelectionGeneration == generation else { return }

            storeInMemoryCache(state: built.state, location: resolvedLocation, rig: rig)
            applyDashboardState(built.state)
            persistWidgetSnapshot(built.widgetSnapshot)
            await syncAuroraStateAfterDashboardUpdate(snapshot: built.state.snapshot)

            if built.state.snapshot?.isTargetsCatalogReady == false {
                scheduleCatalogHydration(for: generation)
            }

            scheduleAlertSync(for: generation)
        } catch {
            guard !Task.isCancelled, locationSelectionGeneration == generation else { return }

            let now = Date()
            let usableCache = Self.usableCachedForecast(fallbackCachedForecast, for: location, at: now)
            let isDisplayedSnapshotExpired = dashboard.snapshot?.isAstroNightExpired(at: now) ?? true

            if let cachedForecast = usableCache.forecast {
                let notice = "Offline — showing cached forecast."
                if alreadyDisplayingLocation,
                   !isDisplayedSnapshotExpired,
                   dashboard.snapshot?.location.id == location.id,
                   dashboard.lastUpdated == usableCache.lastUpdated {
                    let settled = dashboard.updating(weatherNotice: .some(notice), isRefreshing: false)
                    storeInMemoryCache(state: settled, location: location, rig: rig)
                    applyDashboardState(settled)
                } else {
                    let showcaseTargets: [CelestialTarget]? = TargetCatalogStore.shared.isLoaded
                        ? TargetCatalogStore.shared.showcaseTargets
                        : nil
                    if let built = await Self.computeDashboardBundle(
                        location: location,
                        rig: rig,
                        forecast: cachedForecast,
                        lastUpdated: usableCache.lastUpdated,
                        isCached: true,
                        weatherNotice: notice,
                        isRefreshing: false,
                        showcaseTargets: showcaseTargets
                    ), !Task.isCancelled, locationSelectionGeneration == generation {
                        storeInMemoryCache(state: built.state, location: location, rig: rig)
                        applyDashboardState(built.state)
                        persistWidgetSnapshot(built.widgetSnapshot)
                        if built.state.snapshot?.isTargetsCatalogReady == false {
                            scheduleCatalogHydration(for: generation)
                        }
                    }
                }
            } else {
                let notice = "Forecast unavailable — offline twilight & targets active."
                if alreadyDisplayingLocation,
                   !isDisplayedSnapshotExpired,
                   dashboard.snapshot?.location.id == location.id {
                    let settled = dashboard.updating(weatherNotice: .some(notice), isRefreshing: false)
                    storeInMemoryCache(state: settled, location: location, rig: rig)
                    applyDashboardState(settled)
                } else {
                    let showcaseTargets: [CelestialTarget]? = TargetCatalogStore.shared.isLoaded
                        ? TargetCatalogStore.shared.showcaseTargets
                        : nil
                    if let built = await Self.computeDashboardBundle(
                        location: location,
                        rig: rig,
                        forecast: nil,
                        lastUpdated: nil,
                        isCached: true,
                        weatherNotice: notice,
                        isRefreshing: false,
                        showcaseTargets: showcaseTargets
                    ), !Task.isCancelled, locationSelectionGeneration == generation {
                        storeInMemoryCache(state: built.state, location: location, rig: rig)
                        applyDashboardState(built.state)
                        persistWidgetSnapshot(built.widgetSnapshot)
                        if built.state.snapshot?.isTargetsCatalogReady == false {
                            scheduleCatalogHydration(for: generation)
                        }
                    }
                }
            }
        }
    }

    private func scheduleAlertSync(for expectedGeneration: UInt64) {
        alertSyncTask?.cancel()
        alertSyncTask = Task { [weak self] in
            guard let self, !Task.isCancelled, self.locationSelectionGeneration == expectedGeneration else { return }
            await self.syncAlerts()
        }
    }

    private func persistWidgetSnapshot(_ widgetSnapshot: AstroWidgetSnapshot) {
        widgetSaveTask?.cancel()
        widgetSaveTask = Task.detached(priority: .utility) {
            guard !Task.isCancelled else { return }
            WidgetDataBridge.save(widgetSnapshot)
        }
    }

    // MARK: - Foreground & Calendar Day Rollover

    /// Validates cached snapshots on foreground resume (`scenePhase == .active`) and `NSCalendarDayChanged`.
    /// If `now >= snapshot.astroNightEndUTC`, immediately rolls forward off `@MainActor` to tonight's upcoming
    /// evening dusk → tomorrow's dawn and triggers a live refresh without blocking scrolling.
    func handleForegroundOrDayRolloverIfNeeded(now: Date = Date()) async {
        pruneExpiredMemoryCacheEntries(at: now)
        guard let current = dashboard.snapshot else { return }

        let nightExpired = current.isAstroNightExpired(at: now)
        let enteredInProgressWindow = !current.isAstroNightInProgress
            && now >= current.astroNightStartUTC
            && now < current.astroNightEndUTC

        if nightExpired {
            invalidateMemorySnapshotCache()
            locationLoadTask?.cancel()
            catalogHydrationTask?.cancel()
            locationSelectionGeneration &+= 1
            let generation = locationSelectionGeneration
            let location = activeLocation
            let rig = activeRig
            let showcaseTargets: [CelestialTarget]? = TargetCatalogStore.shared.isLoaded
                ? TargetCatalogStore.shared.showcaseTargets
                : nil

            // Reuse existing hourly forecast ONLY if it already covers the newly rolled upcoming night;
            // otherwise compute offline twilight immediately while refreshing live data.
            let candidateForecast: WeatherForecast? = Self.forecastCoversActiveNight(
                current.weather,
                for: location,
                at: now
            ) ? current.weather : nil

            if let built = await Self.computeDashboardBundle(
                location: location,
                rig: rig,
                forecast: candidateForecast,
                lastUpdated: candidateForecast != nil ? dashboard.lastUpdated : nil,
                isCached: true,
                weatherNotice: nil,
                isRefreshing: true,
                showcaseTargets: showcaseTargets,
                referenceDate: now
            ), !Task.isCancelled, locationSelectionGeneration == generation {
                storeInMemoryCache(state: built.state.updating(isRefreshing: false), location: location, rig: rig)
                applyDashboardState(built.state)
                persistWidgetSnapshot(built.widgetSnapshot)
                if built.state.snapshot?.isTargetsCatalogReady == false {
                    scheduleCatalogHydration(for: generation)
                }
            }
            await refreshForecast(forceRefreshSpaceWeather: false)
        } else if enteredInProgressWindow || {
            var locCal = Calendar(identifier: .gregorian)
            locCal.timeZone = current.displayTimeZone
            return !locCal.isDate(current.generatedAt, equalTo: now, toGranularity: .hour)
        }() {
            recomputeSnapshotPreservingWeather(referenceDate: now)
        }
    }

    // MARK: - In-Memory Cache & Single Batched State Publish

    private func applyDashboardState(_ nextState: DashboardPresentationState) {
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            self.dashboard = nextState
        }
    }

    private func validMemoryCacheEntry(
        for location: ObservingLocation,
        rig: RigProfile,
        at now: Date = Date()
    ) -> MemoryCacheEntry? {
        guard let entry = memorySnapshotCache[location.id],
              entry.location == location,
              entry.rig == rig else {
            return nil
        }
        if let snap = entry.state.snapshot {
            let expired = snap.isAstroNightExpired(at: now)
            let enteredInProgress = !snap.isAstroNightInProgress
                && now >= snap.astroNightStartUTC
                && now < snap.astroNightEndUTC
            var locCal = Calendar(identifier: .gregorian)
            locCal.timeZone = snap.displayTimeZone
            let hourChanged = !locCal.isDate(snap.generatedAt, equalTo: now, toGranularity: .hour)
            if expired || enteredInProgress || hourChanged {
                memorySnapshotCache.removeValue(forKey: location.id)
                memoryCacheOrder.removeAll { $0 == location.id }
                return nil
            }
        }
        return entry
    }

    private func pruneExpiredMemoryCacheEntries(at now: Date) {
        let expiredKeys = memorySnapshotCache.compactMap { key, entry -> String? in
            guard let snap = entry.state.snapshot else { return nil }
            return snap.isAstroNightExpired(at: now) ? key : nil
        }
        for key in expiredKeys {
            memorySnapshotCache.removeValue(forKey: key)
            memoryCacheOrder.removeAll { $0 == key }
        }
    }

    private nonisolated static func forecastCoversActiveNight(
        _ forecast: WeatherForecast,
        for location: ObservingLocation,
        at now: Date
    ) -> Bool {
        guard !forecast.hourly.isEmpty else { return false }
        var cal = location.localCalendar
        if let tzID = forecast.timeZoneIdentifier, let tz = TimeZone(identifier: tzID) {
            cal.timeZone = tz
        }
        let activeNight = AstronomyEngine.activeAstroNight(
            for: now,
            latitudeDegrees: location.latitude,
            longitudeDegrees: location.longitude,
            calendar: cal
        )
        let targetWindow = activeNight.twilight.effectiveImagingWindow ?? activeNight.twilight.nightWindow
        return !forecast.points(in: targetWindow).isEmpty
    }

    private nonisolated static func usableCachedForecast(
        _ cached: CachedLocationForecast?,
        for location: ObservingLocation,
        at now: Date
    ) -> (forecast: WeatherForecast?, lastUpdated: Date?, isCached: Bool) {
        guard let cached else { return (nil, nil, false) }
        if !cached.isAstroNightExpired(for: location, at: now) {
            return (cached.forecast, cached.cachedAt, true)
        }
        // Last night's hero score/window has passed dawn. Only reuse the cached 14-day hourly array
        // if it already has hourly samples covering the NEW upcoming evening astro night;
        // `computeDashboardBundleSync` will strictly score the newly rolled upcoming night.
        if forecastCoversActiveNight(cached.forecast, for: location, at: now) {
            return (cached.forecast, cached.cachedAt, true)
        }
        return (nil, nil, false)
    }

    private func storeInMemoryCache(
        state: DashboardPresentationState,
        location: ObservingLocation,
        rig: RigProfile
    ) {
        memorySnapshotCache[location.id] = MemoryCacheEntry(
            location: location,
            rig: rig,
            state: state,
            cachedAt: Date()
        )
        memoryCacheOrder.removeAll { $0 == location.id }
        memoryCacheOrder.append(location.id)
        while memoryCacheOrder.count > maxMemoryCacheEntries {
            let evicted = memoryCacheOrder.removeFirst()
            memorySnapshotCache.removeValue(forKey: evicted)
        }
    }

    private func invalidateMemorySnapshotCache() {
        memorySnapshotCache.removeAll()
        memoryCacheOrder.removeAll()
    }

    // MARK: - Off-Main Snapshot Assembly (@concurrent)

    private func recomputeSnapshotPreservingWeather(referenceDate: Date = Date()) {
        locationLoadTask?.cancel()
        catalogHydrationTask?.cancel()
        locationSelectionGeneration &+= 1
        let generation = locationSelectionGeneration
        let location = activeLocation
        let rig = activeRig
        let existingWeather = dashboard.snapshot?.weather
        let existingUpdated = dashboard.lastUpdated
        let existingIsCached = dashboard.snapshot?.isUsingCachedWeather ?? false
        let existingNotice = dashboard.weatherNotice

        locationLoadTask = Task { [weak self] in
            guard let self, !Task.isCancelled, self.locationSelectionGeneration == generation else { return }
            let showcaseTargets: [CelestialTarget]? = TargetCatalogStore.shared.isLoaded
                ? TargetCatalogStore.shared.showcaseTargets
                : nil

            let built = await Self.computeDashboardBundle(
                location: location,
                rig: rig,
                forecast: existingWeather,
                lastUpdated: existingUpdated,
                isCached: existingIsCached,
                weatherNotice: existingNotice,
                isRefreshing: false,
                showcaseTargets: showcaseTargets,
                referenceDate: referenceDate
            )
            guard !Task.isCancelled, self.locationSelectionGeneration == generation, let built else { return }

            self.storeInMemoryCache(state: built.state, location: location, rig: rig)
            self.applyDashboardState(built.state)
            self.persistWidgetSnapshot(built.widgetSnapshot)

            if built.state.snapshot?.isTargetsCatalogReady == false {
                self.scheduleCatalogHydration(for: generation)
            }
        }
    }

    @concurrent
    private nonisolated static func computeTargetReports(
        targets: [CelestialTarget],
        referenceDate: Date,
        location: ObservingLocation,
        twilight: TwilightSchedule,
        moon: MoonInfo,
        rig: RigProfile,
        timeZone: TimeZone? = nil
    ) async -> [TargetNightReport] {
        guard !Task.isCancelled else { return [] }
        return TargetCatalog.buildReports(
            targets: targets,
            referenceDate: referenceDate,
            location: location,
            twilight: twilight,
            moon: moon,
            rig: rig,
            timeZone: timeZone
        )
    }

    /// Computes twilight, moon/moonless hours, Best Window, Hourly/7-Day/14-Day scoring,
    /// target visibility/moon-separation, and meteor shower viewing times strictly off `@MainActor`.
    @concurrent
    private nonisolated static func computeDashboardBundle(
        location: ObservingLocation,
        rig: RigProfile,
        forecast: WeatherForecast?,
        lastUpdated: Date?,
        isCached: Bool,
        weatherNotice: String?,
        isRefreshing: Bool,
        showcaseTargets: [CelestialTarget]?,
        referenceDate: Date = Date()
    ) async -> ComputedDashboardBundle? {
        guard !Task.isCancelled else { return nil }
        return computeDashboardBundleSync(
            location: location,
            rig: rig,
            forecast: forecast,
            lastUpdated: lastUpdated,
            isCached: isCached,
            weatherNotice: weatherNotice,
            isRefreshing: isRefreshing,
            showcaseTargets: showcaseTargets,
            referenceDate: referenceDate
        )
    }

    private nonisolated static func computeDashboardBundleSync(
        location: ObservingLocation,
        rig: RigProfile,
        forecast: WeatherForecast?,
        lastUpdated: Date?,
        isCached: Bool,
        weatherNotice: String?,
        isRefreshing: Bool,
        showcaseTargets: [CelestialTarget]?,
        referenceDate: Date = Date()
    ) -> ComputedDashboardBundle? {
        let now = referenceDate
        if Task.isCancelled { return nil }

        // Resolve observing site's local timezone (explicit IANA on location, or Open-Meteo auto timezone, or fallback).
        var resolvedLocation = location
        if resolvedLocation.timeZoneIdentifier == nil,
           let forecastTZ = forecast?.timeZoneIdentifier,
           TimeZone(identifier: forecastTZ) != nil {
            resolvedLocation.timeZoneIdentifier = forecastTZ
        }
        let locTimeZone = resolvedLocation.localTimeZone
        let locCalendar = resolvedLocation.localCalendar

        // Determine active astro night strictly in the observing location's local timezone.
        let activeNight = AstronomyEngine.activeAstroNight(
            for: now,
            latitudeDegrees: resolvedLocation.latitude,
            longitudeDegrees: resolvedLocation.longitude,
            calendar: locCalendar
        )
        let twilight = activeNight.twilight
        let moon = AstronomyEngine.moonInfo(
            for: now,
            latitudeDegrees: resolvedLocation.latitude,
            longitudeDegrees: resolvedLocation.longitude,
            twilight: twilight,
            calendar: locCalendar
        )
        let moonlessHours = AstronomyEngine.moonlessDarkHours(
            twilight: twilight,
            latitudeDegrees: resolvedLocation.latitude,
            longitudeDegrees: resolvedLocation.longitude
        )
        let sunSamples = AstronomyEngine.sunAltitudeSamples(
            in: twilight.nightWindow,
            latitudeDegrees: resolvedLocation.latitude,
            longitudeDegrees: resolvedLocation.longitude
        )
        let moonSamples = AstronomyEngine.moonAltitudeSamples(
            in: twilight.nightWindow,
            latitudeDegrees: resolvedLocation.latitude,
            longitudeDegrees: resolvedLocation.longitude
        )

        if Task.isCancelled { return nil }

        let targetReports: [TargetNightReport]
        let isCatalogReady: Bool
        if let showcaseTargets {
            targetReports = TargetCatalog.buildReports(
                targets: showcaseTargets,
                referenceDate: now,
                location: resolvedLocation,
                twilight: twilight,
                moon: moon,
                rig: rig,
                timeZone: locTimeZone
            )
            isCatalogReady = true
        } else {
            targetReports = []
            isCatalogReady = false
        }

        if Task.isCancelled { return nil }

        let baseWeather = forecast ?? WeatherForecast(
            fetchedAt: now,
            sourceName: "Offline",
            elevationMeters: resolvedLocation.elevationMeters,
            hourly: [],
            daily: [],
            spaceWeather: nil,
            sevenTimerAvailable: false,
            timeZoneIdentifier: locTimeZone.identifier
        )

        // Re-anchor 7-Day / 14-Day nightly summaries strictly on `activeNight.eveningDay` in `locCalendar`
        // so cached forecasts never keep yesterday as "Tonight" after morning dawn has passed.
        let reanchoredDaily: [DailyNightForecast]
        if !baseWeather.hourly.isEmpty {
            reanchoredDaily = CombinedAstroWeatherService.buildDailyNights(
                from: baseWeather.hourly,
                coordinate: resolvedLocation.coordinate,
                referenceDate: now,
                calendar: locCalendar
            )
        } else {
            reanchoredDaily = baseWeather.daily
        }

        let effectiveWeather = WeatherForecast(
            fetchedAt: baseWeather.fetchedAt,
            sourceName: baseWeather.sourceName,
            elevationMeters: baseWeather.elevationMeters,
            hourly: baseWeather.hourly,
            daily: reanchoredDaily,
            spaceWeather: baseWeather.spaceWeather,
            sevenTimerAvailable: baseWeather.sevenTimerAvailable,
            timeZoneIdentifier: baseWeather.timeZoneIdentifier ?? locTimeZone.identifier
        )

        let summary = NightScorer.evaluate(
            twilight: twilight,
            moon: moon,
            weather: effectiveWeather,
            moonlessDarkHours: moonlessHours,
            latitudeDegrees: resolvedLocation.latitude,
            longitudeDegrees: resolvedLocation.longitude
        )

        // Precompute shared rolling "current local hour → +16h" hourly array (17 inclusive slots)
        // off @MainActor so Clear Sky Strip and Hourly Astro Rating / Bar Graph stay 100% aligned.
        let rollingHourly = Self.rollingHourlyPoints(
            from: effectiveWeather.hourly,
            startingAt: now,
            hoursAhead: 16,
            calendar: locCalendar
        )

        var hourlyColumns: [HourlyTimelineColumn] = []
        hourlyColumns.reserveCapacity(rollingHourly.count)

        let firstDayAnchor = rollingHourly.first?.date ?? now
        var markedColumnDayChange = false

        let scoringMoonIllumination = NightScorer.darkWindowMoonIllumination(
            for: twilight,
            fallback: moon.illumination
        )

        for (idx, pt) in rollingHourly.enumerated() {
            let sunAlt = AstronomyEngine.sunPosition(
                for: pt.date,
                latitudeDegrees: resolvedLocation.latitude,
                longitudeDegrees: resolvedLocation.longitude
            ).altitude
            let solarPhase = SolarDarknessPhase.from(sunAltitudeDegrees: sunAlt)
            let isDark = twilight.isImagingDark(sunAltitudeDegrees: sunAlt)
            let hourScore = NightScorer.scoreHour(
                pt,
                twilight: twilight,
                moonIllumination: scoringMoonIllumination,
                latitudeDegrees: resolvedLocation.latitude,
                longitudeDegrees: resolvedLocation.longitude
            )
            let compactHour = AstroTimeFormat.hour(pt.date, timeZone: locTimeZone)
            let isNextDay = !locCalendar.isDate(pt.date, inSameDayAs: firstDayAnchor)

            let columnDayMarker: String?
            if idx == 0 {
                columnDayMarker = "NOW"
            } else if isNextDay && !markedColumnDayChange {
                markedColumnDayChange = true
                columnDayMarker = AstroTimeFormat.weekday(pt.date, timeZone: locTimeZone).uppercased()
            } else {
                columnDayMarker = nil
            }

            hourlyColumns.append(
                HourlyTimelineColumn(
                    point: pt,
                    hourLabel: compactHour,
                    dayMarker: columnDayMarker,
                    solarPhase: solarPhase,
                    isImagingDark: isDark,
                    hourScore: hourScore
                )
            )
        }

        if Task.isCancelled { return nil }

        // Precompute meteor shower occurrences & per-site peak viewing times off @MainActor
        // using full local `Date` values in the observing location's timezone.
        let upcomingShowers = MeteorShowerCatalog.upcoming(
            from: now,
            latitudeDegrees: resolvedLocation.latitude,
            longitudeDegrees: resolvedLocation.longitude,
            calendar: locCalendar
        )
        let featuredShowers = MeteorShowerCatalog.featuredShowers(
            from: now,
            withinDays: 7,
            latitudeDegrees: resolvedLocation.latitude,
            longitudeDegrees: resolvedLocation.longitude,
            calendar: locCalendar
        )
        var showerOccurrences: [String: MeteorShowerOccurrence] = [:]
        showerOccurrences.reserveCapacity(upcomingShowers.count)
        var showerBestTimes: [String: String] = [:]
        showerBestTimes.reserveCapacity(upcomingShowers.count)
        for shower in upcomingShowers {
            showerOccurrences[shower.id] = shower.relevantOccurrence(
                at: now,
                leadInDays: 7,
                latitudeDegrees: resolvedLocation.latitude,
                longitudeDegrees: resolvedLocation.longitude,
                calendar: locCalendar
            )
            showerBestTimes[shower.id] = shower.bestViewingTimeFormatted(
                after: now,
                latitudeDegrees: resolvedLocation.latitude,
                longitudeDegrees: resolvedLocation.longitude,
                calendar: locCalendar
            )
        }

        let formattedBestWindow = summary.bestWindow.map { AstroTimeFormat.timeRange($0, timeZone: locTimeZone) }
        let formattedPeakTime = summary.peakTime.map { AstroTimeFormat.hour($0, timeZone: locTimeZone) }
        let astroNightLabel = activeNight.statusLabel(timeZone: locTimeZone)

        let localAurora = LocalAuroraVisibility.evaluate(
            spaceWeather: effectiveWeather.spaceWeather,
            location: resolvedLocation,
            hourly: effectiveWeather.hourly,
            moon: moon,
            now: now,
            timeZone: locTimeZone
        )

        let stormBanner = TonightStormBanner.evaluate(
            spaceWeather: effectiveWeather.spaceWeather,
            visibility: localAurora,
            astroNight: activeNight.twilight.activeNightInterval,
            now: now,
            timeZone: locTimeZone
        )

        let snapshot = TonightSnapshot(
            generatedAt: now,
            location: resolvedLocation,
            twilight: twilight,
            moon: moon,
            weather: effectiveWeather,
            summary: summary,
            targetReports: targetReports,
            topVisibleTargets: Array(targetReports.filter(\.isVisibleTonight).prefix(4)),
            isTargetsCatalogReady: isCatalogReady,
            sunSamples: sunSamples,
            moonSamples: moonSamples,
            hourlyColumns: hourlyColumns,
            formattedBestWindow: formattedBestWindow,
            formattedPeakTime: formattedPeakTime,
            isUsingCachedWeather: isCached,
            astroNightStartUTC: activeNight.astroNightStartUTC,
            astroNightEndUTC: activeNight.astroNightEndUTC,
            isAstroNightInProgress: activeNight.isInProgress,
            astroNightLabel: astroNightLabel,
            locationTimeZoneIdentifier: locTimeZone.identifier,
            localAurora: localAurora,
            stormBanner: stormBanner
        )

        let presentation = DashboardPresentationState(
            snapshot: snapshot,
            lastUpdated: lastUpdated,
            formattedLastUpdated: lastUpdated.map { AstroTimeFormat.shortDateTime($0) },
            formattedFullLastUpdated: lastUpdated.map { AstroTimeFormat.fullDateTime($0) },
            weatherNotice: weatherNotice,
            upcomingShowers: upcomingShowers,
            featuredShowers: featuredShowers,
            showerOccurrences: showerOccurrences,
            showerBestViewingTimes: showerBestTimes,
            isRefreshing: isRefreshing
        )

        let widgetSnapshot = makeWidgetSnapshot(from: snapshot)
        return ComputedDashboardBundle(state: presentation, widgetSnapshot: widgetSnapshot)
    }

    private nonisolated static func makeWidgetSnapshot(from snapshot: TonightSnapshot) -> AstroWidgetSnapshot {
        let locTimeZone = snapshot.displayTimeZone
        let darknessWindowText: String
        if let darkWin = snapshot.twilight.effectiveImagingWindow {
            darknessWindowText = "\(AstroTimeFormat.time(darkWin.start, timeZone: locTimeZone)) – \(AstroTimeFormat.time(darkWin.end, timeZone: locTimeZone))"
        } else {
            darknessWindowText = "No Darkness Tonight"
        }
        let bestWindowText: String? = snapshot.summary.bestWindow.map {
            "\(AstroTimeFormat.time($0.start, timeZone: locTimeZone)) – \(AstroTimeFormat.time($0.end, timeZone: locTimeZone))"
        }
        return AstroWidgetSnapshot(
            generatedAt: snapshot.generatedAt,
            locationName: snapshot.location.name,
            score: snapshot.summary.score,
            tierRaw: snapshot.summary.ratingTier.rawValue,
            moonPhaseName: snapshot.moon.phaseName,
            moonIlluminationPercent: snapshot.moon.illuminationPercent,
            darknessWindowLabel: darknessWindowText,
            bestWindowLabel: bestWindowText,
            usesNauticalFallback: snapshot.summary.usesNauticalFallback,
            kpIndex: snapshot.weather.spaceWeather?.kpIndex,
            cloudCoverPercent: snapshot.summary.averageCloudCover.safeRoundedInt(),
            astroNightEndUTC: snapshot.astroNightEndUTC,
            nightLabel: snapshot.astroNightLabel
        )
    }

    /// Slices the shared rolling hourly window starting at the current local hour and
    /// extending `hoursAhead` hours forward (inclusive: 17 slots for `hoursAhead = 16`).
    nonisolated static func rollingHourlyPoints(
        from hourly: [HourlyWeatherPoint],
        startingAt referenceDate: Date,
        hoursAhead: Int = 16,
        calendar: Calendar = .current
    ) -> [HourlyWeatherPoint] {
        guard !hourly.isEmpty else { return [] }
        let comps = calendar.dateComponents([.year, .month, .day, .hour], from: referenceDate)
        let currentHourStart = calendar.date(from: comps) ?? referenceDate
        let upperBound = currentHourStart.addingTimeInterval(TimeInterval((hoursAhead + 1) * 3600))
        let matching = hourly
            .filter { $0.date >= currentHourStart && $0.date < upperBound }
            .sorted { $0.date < $1.date }
        return Array(matching.prefix(hoursAhead + 1))
    }

    // MARK: - Persistence Helpers

    /// Rejects Open-Meteo's generic `"GMT"`/`"UTC"` fallback outside ±15° longitude and prevents
    /// overwriting an already-valid regional IANA zone with one that drifts much further from solar longitude.
    nonisolated static func shouldAdoptForecastTimeZone(
        _ candidateID: String,
        replacing currentID: String?,
        longitude: Double,
        at date: Date = Date()
    ) -> Bool {
        let trimmed = candidateID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed != currentID,
              let candidateTZ = TimeZone(identifier: trimmed) else {
            return false
        }

        let normLon = ObservingLocation.normalizeLongitude(longitude)
        if ObservingLocation.isGenericGMTIdentifier(trimmed), abs(normLon) > 15.0 {
            return false
        }

        if let currentID, let currentTZ = TimeZone(identifier: currentID) {
            let solarHours = normLon / 15.0
            func solarDiscrepancyHours(for tz: TimeZone) -> Double {
                let tzHours = Double(tz.secondsFromGMT(for: date)) / 3600.0
                var diff = (tzHours - solarHours).truncatingRemainder(dividingBy: 24.0)
                if diff > 12.0 { diff -= 24.0 }
                if diff < -12.0 { diff += 24.0 }
                return abs(diff)
            }
            let candidateErr = solarDiscrepancyHours(for: candidateTZ)
            let currentErr = solarDiscrepancyHours(for: currentTZ)
            if candidateErr > 3.0 && candidateErr > currentErr + 2.0 {
                return false
            }
        }
        return true
    }

    /// Enqueues a serialized off-main `UserDefaults` write in strict `@MainActor` call order.
    /// Both the chained task queue and monotonic sequence guard inside `LocationPersistenceActor`
    /// guarantee the latest enqueue always wins.
    @discardableResult
    func enqueueLocationPersistence(
        active: ObservingLocation,
        currentGPS: ObservingLocation?,
        saved: [ObservingLocation]?
    ) -> Task<Void, Never> {
        locationPersistSequence &+= 1
        let sequence = locationPersistSequence
        let suiteName = userDefaultsSuiteName
        let previous = locationPersistTask
        let task = Task.detached(priority: .utility) {
            await previous?.value
            await LocationPersistenceActor.shared.persist(
                sequence: sequence,
                active: active,
                currentGPS: currentGPS,
                saved: saved,
                suiteName: suiteName
            )
        }
        locationPersistTask = task
        return task
    }

    /// Awaits any in-flight serialized location persistence task (useful for deterministic unit tests).
    func waitForLocationPersistence() async {
        if let task = locationPersistTask {
            await task.value
        }
    }

    private static func encode<T: Encodable>(_ value: T, key: String, defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }

    private static func decode<T: Decodable>(_ type: T.Type, key: String, defaults: UserDefaults = .standard) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    // MARK: - Preview Helper

    static func preview(profile: MockWeatherService.Profile = .clearNight) -> DashboardViewModel {
        let vm = DashboardViewModel(weatherService: MockWeatherService(profile: profile))
        let now = Date()
        let base = Calendar.current.date(byAdding: .hour, value: -6, to: now) ?? now
        let hourly = (0..<(14 * 24)).map { offset -> HourlyWeatherPoint in
            let date = base.addingTimeInterval(Double(offset) * 3600)
            let wave = max(2, sin(Double(offset) * 0.18) * 14 + (profile == .clearNight ? 12 : 55))
            return HourlyWeatherPoint(
                date: date,
                cloudCoverTotal: wave,
                cloudCoverLow: wave * 0.25,
                cloudCoverMid: wave * 0.45,
                cloudCoverHigh: wave * 0.75,
                temperatureC: 5.0 - Double(offset % 9) * 0.4,
                relativeHumidity: profile == .clearNight ? 48 : 84,
                dewPointC: offset % 5 == 0 ? 3.5 : -0.5,
                windSpeedKph: profile == .clearNight ? 8 + Double(offset % 4) * 2 : 22,
                windGustsKph: profile == .clearNight ? 14 + Double(offset % 5) * 2 : 34,
                visibilityMeters: profile == .clearNight ? 24000 : 11000,
                precipitationProbability: 0,
                seeingIndex: profile == .clearNight ? (offset % 3 == 0 ? 5 : 4) : 2,
                transparencyIndex: profile == .clearNight ? 5 : 3
            )
        }
        let kpForecast = (0..<16).map { i in
            KpForecastPoint(
                time: now.addingTimeInterval(Double(i) * 3 * 3600),
                kp: profile == .clearNight ? (2.6 + sin(Double(i) * 0.5) * 1.6) : 5.2,
                status: i == 0 ? "observed" : "predicted"
            )
        }
        let daily = CombinedAstroWeatherService.buildDailyNights(
            from: hourly,
            coordinate: vm.activeLocation.coordinate,
            calendar: vm.activeLocation.localCalendar
        )
        let forecast = WeatherForecast(
            fetchedAt: now,
            sourceName: "Open-Meteo · 7Timer!",
            elevationMeters: vm.activeLocation.elevationMeters,
            hourly: hourly,
            daily: daily,
            spaceWeather: SpaceWeatherSnapshot(
                fetchedAt: now,
                kpIndex: profile == .clearNight ? 2.67 : 5.1,
                sourceName: "NOAA SWPC",
                forecast: kpForecast,
                kpObservedAt: now.addingTimeInterval(-3600),
                isObservedKp: true
            ),
            sevenTimerAvailable: true
        )
        if let built = Self.computeDashboardBundleSync(
            location: vm.activeLocation,
            rig: vm.activeRig,
            forecast: forecast,
            lastUpdated: now,
            isCached: false,
            weatherNotice: nil,
            isRefreshing: false,
            showcaseTargets: Array(TargetCatalog.showcaseTargets.prefix(12))
        ) {
            vm.dashboard = built.state
        }
        return vm
    }
}
