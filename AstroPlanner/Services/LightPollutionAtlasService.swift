import CoreGraphics
import CoreLocation
import Foundation
import MapKit
import UIKit

/// Selectable satellite light-pollution overlay source for the Map tab.
nonisolated enum LightPollutionLayerSource: String, CaseIterable, Identifiable, Sendable {
    case blackMarble = "Black Marble"

    var id: String { rawValue }

    /// Default `MKTileOverlayRenderer.alpha` for the light-pollution layer:
    /// - Black Marble (`VIIRS_Black_Marble`): 0.50 (50%)
    var defaultOpacity: Double {
        switch self {
        case .blackMarble: 0.50
        }
    }

    var subtitle: String {
        switch self {
        case .blackMarble:
            "NASA GIBS VIIRS Nighttime Lights"
        }
    }
}

/// Estimated sky-quality telemetry at a map or observing coordinate.
nonisolated struct LightPollutionSample: Equatable, Sendable {
    let latitude: Double
    let longitude: Double
    let sqm: Double
    let bortleClass: Int
    let brightnessRatio: Double
    let description: String
    let milkyWayNote: String
    let sourceLabel: String

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// Computes an offline Bortle/SQM estimate via `BortleEstimator`, safely clamping non-finite inputs.
    static func estimated(latitude: Double, longitude: Double) -> LightPollutionSample {
        let safeLat = latitude.isFinite ? max(-90.0, min(90.0, latitude)) : 0.0
        let safeLon = ObservingLocation.normalizeLongitude(longitude)
        let est = BortleEstimator.estimate(for: CLLocationCoordinate2D(latitude: safeLat, longitude: safeLon))
        let ratio = max(0.0, pow(10.0, (22.0 - est.sqm) / 2.5) - 1.0)
        return LightPollutionSample(
            latitude: safeLat,
            longitude: safeLon,
            sqm: est.sqm,
            bortleClass: est.bortleClass,
            brightnessRatio: ratio,
            description: est.description,
            milkyWayNote: est.milkyWayNote,
            sourceLabel: "Model (est.)"
        )
    }
}

/// Web Mercator (EPSG:3857) parent-tile overzooming utility.
/// Computes ancestor `(parentX, parentY)` coordinates when `reqZ > maxNativeZ` and extracts the exact
/// sub-rectangle from the parent tile, upscaling cleanly to 256×256 with `CGInterpolationQuality.high`.
nonisolated enum TileOverzoomHelper {
    /// Computes the Web Mercator ancestor tile path at `maxNativeZ` for a tile requested at `(reqZ, reqX, reqY)`.
    static func parentTile(
        reqZ: Int,
        reqX: Int,
        reqY: Int,
        maxNativeZ: Int
    ) -> (z: Int, x: Int, y: Int, dz: Int) {
        let clampedReqZ = max(0, reqZ)
        guard clampedReqZ > maxNativeZ else {
            let maxIdx = (1 << clampedReqZ) - 1
            return (
                z: clampedReqZ,
                x: max(0, min(maxIdx, reqX)),
                y: max(0, min(maxIdx, reqY)),
                dz: 0
            )
        }

        let dz = min(clampedReqZ - maxNativeZ, 24)
        let parentMaxIdx = (1 << maxNativeZ) - 1
        let parentX = max(0, min(parentMaxIdx, reqX >> dz))
        let parentY = max(0, min(parentMaxIdx, reqY >> dz))
        return (z: maxNativeZ, x: parentX, y: parentY, dz: dz)
    }

    /// Crops the exact sub-rectangle corresponding to `(reqX, reqY)` at `dz` zoom levels deeper than
    /// `parentImage` and upscales it to `outputSize × outputSize` PNG data with `.high` interpolation.
    /// Uses a 1px padded integer crop + sub-pixel affine mapping so tile edges remain seamless even at z=18–20.
    static func cropAndUpscale(
        parentImage: CGImage,
        dz: Int,
        reqX: Int,
        reqY: Int,
        outputSize: Int = 256
    ) -> Data? {
        let imgW = parentImage.width
        let imgH = parentImage.height
        guard imgW > 0, imgH > 0, outputSize > 0 else { return nil }

        let safeDZ = max(0, min(dz, 24))
        let scale = Double(1 << safeDZ)
        let parentX = reqX >> safeDZ
        let parentY = reqY >> safeDZ
        let offsetX = reqX - (parentX << safeDZ)
        let offsetY = reqY - (parentY << safeDZ)

        let subW = Double(imgW) / scale
        let subH = Double(imgH) / scale
        let originX = Double(offsetX) * subW
        let originY = Double(offsetY) * subH

        // Include a 1-pixel border around the fractional sub-rect so bilinear/bicubic upscaling
        // interpolates smoothly across neighboring tile boundaries with zero dark edge seams.
        let pad = 1
        let cropMinX = max(0, Int(floor(originX)) - pad)
        let cropMinY = max(0, Int(floor(originY)) - pad)
        let cropMaxX = min(imgW, Int(ceil(originX + subW)) + pad)
        let cropMaxY = min(imgH, Int(ceil(originY + subH)) + pad)
        let cropW = max(1, cropMaxX - cropMinX)
        let cropH = max(1, cropMaxY - cropMinY)

        let cropRect = CGRect(x: cropMinX, y: cropMinY, width: cropW, height: cropH)
        guard let cropped = parentImage.cropping(to: cropRect) else { return nil }

        let targetPx = Double(outputSize)
        let scaleX = targetPx / subW
        let scaleY = targetPx / subH
        let drawRect = CGRect(
            x: (Double(cropMinX) - originX) * scaleX,
            y: (Double(cropMinY) - originY) * scaleY,
            width: Double(cropW) * scaleX,
            height: Double(cropH) * scaleY
        )

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: outputSize, height: outputSize),
            format: format
        )
        return renderer.pngData { ctx in
            ctx.cgContext.interpolationQuality = .high
            UIImage(cgImage: cropped).draw(in: drawRect)
        }
    }
}

/// Bounded background LRU & TTL disk cache evictor for tile directories (`Caches/NASABlackMarble`).
/// Throttles per-directory scans so individual tile writes stay fast while keeping on-disk footprint capped.
nonisolated enum TileDiskCacheEvictor {
    static let defaultMaxBytes: Int64 = 50 * 1024 * 1024 // 50 MB per tile directory
    static let defaultMaxAge: TimeInterval = 30 * 24 * 3600 // 30 days
    private static let throttleIntervalSeconds: TimeInterval = 30
    private static let throttleWriteStride: Int = 24

    private static let stateLock = NSLock()
    private static var lastRunByPath: [String: Date] = [:]
    private static var writesSinceRunByPath: [String: Int] = [:]

    /// Schedules an asynchronous `.utility` eviction pass at most once every 30s or 24 tile writes per directory.
    static func scheduleEvictionIfNeeded(
        at directory: URL,
        maxBytes: Int64 = defaultMaxBytes,
        maxAge: TimeInterval = defaultMaxAge
    ) {
        let key = directory.standardizedFileURL.path
        let now = Date()
        stateLock.lock()
        let writes = (writesSinceRunByPath[key] ?? 0) + 1
        writesSinceRunByPath[key] = writes
        let lastRun = lastRunByPath[key]
        let shouldRun = lastRun == nil
            || now.timeIntervalSince(lastRun ?? .distantPast) >= throttleIntervalSeconds
            || writes >= throttleWriteStride
        if shouldRun {
            lastRunByPath[key] = now
            writesSinceRunByPath[key] = 0
        }
        stateLock.unlock()

        guard shouldRun else { return }
        Task.detached(priority: .utility) {
            _ = evictDiskCache(at: directory, maxBytes: maxBytes, maxAge: maxAge)
        }
    }

    /// Synchronously removes expired files (`> maxAge`) first, then oldest-modified files until total size `<= maxBytes`.
    /// Returns the number of files deleted.
    @discardableResult
    static func evictDiskCache(
        at directory: URL,
        maxBytes: Int64 = defaultMaxBytes,
        maxAge: TimeInterval = defaultMaxAge,
        now: Date = Date()
    ) -> Int {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }

        struct Entry {
            let url: URL
            let size: Int64
            let modifiedAt: Date
        }

        var survivors: [Entry] = []
        survivors.reserveCapacity(urls.count)
        var removedCount = 0
        var totalBytes: Int64 = 0

        for url in urls {
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else {
                continue
            }
            let size = Int64(max(0, values.fileSize ?? 0))
            let modDate = values.contentModificationDate ?? .distantPast
            if maxAge >= 0, now.timeIntervalSince(modDate) > maxAge {
                if (try? fm.removeItem(at: url)) != nil {
                    removedCount += 1
                }
                continue
            }
            survivors.append(Entry(url: url, size: size, modifiedAt: modDate))
            totalBytes += size
        }

        let cappedMax = max(Int64(0), maxBytes)
        if totalBytes > cappedMax {
            // Evict oldest-modified entries first (LRU approximation)
            survivors.sort { lhs, rhs in
                if lhs.modifiedAt != rhs.modifiedAt {
                    return lhs.modifiedAt < rhs.modifiedAt
                }
                return lhs.url.lastPathComponent < rhs.url.lastPathComponent
            }
            for entry in survivors where totalBytes > cappedMax {
                if (try? fm.removeItem(at: entry.url)) != nil {
                    totalBytes -= entry.size
                    removedCount += 1
                }
            }
        }

        return removedCount
    }
}

/// Reusable `MKTileOverlay` base class supporting seamless parent-tile overzooming up to `maximumZ = 20`.
/// Native tiles (`z <= maxNativeZ`) are fetched/cached in memory and on disk; requests deeper than `maxNativeZ`
/// crop the exact sub-rectangle from the cached ancestor tile at `maxNativeZ` and upscale cleanly to 256×256.
/// All disk I/O and CoreGraphics cropping execute off the main thread on a bounded `OperationQueue`
/// with memory-capped `NSCache`s and stale-request cancellation during fast pans/overlay switches.
class OverzoomingTileOverlay: MKTileOverlay {
    /// Shared URLSession reused across all tile overlay instances (never invalidated on overlay swap).
    static let sharedTileSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.httpMaximumConnectionsPerHost = 4
        cfg.urlCache = nil // Disk caching is managed explicitly with bounded LRU eviction
        return URLSession(configuration: cfg)
    }()

    /// Notification used to flush in-memory tile `NSCache`s across active overlays under memory pressure.
    static let evictAllCachesNotification = Notification.Name("AstroPlanner.OverzoomingTileOverlay.evictAllCaches")

    static func evictAllMemoryCaches() {
        NotificationCenter.default.post(name: evictAllCachesNotification, object: nil)
    }

    let maxNativeZ: Int

    private let nativeDataCache = NSCache<NSString, NSData>()
    private let nativeImageCache = NSCache<NSString, UIImage>()
    private let overzoomCache = NSCache<NSString, NSData>()
    private let diskDirectory: URL
    private let session: URLSession
    private let renderQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "AstroPlanner.TileOverzoomRender"
        q.qualityOfService = .userInitiated
        q.maxConcurrentOperationCount = 4
        return q
    }()
    private let inflightLock = NSLock()
    private var inflightCompletions: [String: [(Data?, Error?) -> Void]] = [:]
    private var inflightTasks: [String: URLSessionDataTask] = [:]
    private var requestGeneration: UInt64 = 0
    private var memoryWarningObserver: NSObjectProtocol?
    private var customEvictObserver: NSObjectProtocol?

    init(
        urlTemplate: String,
        maxNativeZ: Int,
        diskDirectory: URL,
        nativeCacheLimit: Int = 96,
        overzoomCacheLimit: Int = 220,
        session: URLSession = OverzoomingTileOverlay.sharedTileSession
    ) {
        self.maxNativeZ = maxNativeZ
        self.diskDirectory = diskDirectory
        self.session = session
        super.init(urlTemplate: urlTemplate)
        self.tileSize = CGSize(width: 256, height: 256)
        self.minimumZ = 0
        self.maximumZ = 20
        self.canReplaceMapContent = false
        // Combined tile NSCache cap kept at 22 MB across all three tiers (6 + 8 + 8 MB).
        self.nativeDataCache.countLimit = nativeCacheLimit
        self.nativeDataCache.totalCostLimit = 6 * 1024 * 1024 // 6 MB
        self.nativeImageCache.countLimit = max(32, nativeCacheLimit / 2)
        self.nativeImageCache.totalCostLimit = 8 * 1024 * 1024 // 8 MB
        self.overzoomCache.countLimit = overzoomCacheLimit
        self.overzoomCache.totalCostLimit = 8 * 1024 * 1024 // 8 MB

        self.memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.evictMemoryCaches()
        }
        self.customEvictObserver = NotificationCenter.default.addObserver(
            forName: Self.evictAllCachesNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.evictMemoryCaches()
        }

        TileDiskCacheEvictor.scheduleEvictionIfNeeded(at: diskDirectory)
    }

    deinit {
        if let obs = memoryWarningObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = customEvictObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    /// Flushes all in-memory tile data, decoded images, and overzoomed crops.
    func evictMemoryCaches() {
        nativeDataCache.removeAllObjects()
        nativeImageCache.removeAllObjects()
        overzoomCache.removeAllObjects()
    }

    /// Cancels queued crop/upscale operations and marks older in-flight requests stale
    /// (called on rapid pan/zoom bursts or when switching/removing overlays).
    func cancelPendingRequests() {
        inflightLock.lock()
        requestGeneration &+= 1
        let tasks = Array(inflightTasks.values)
        inflightTasks.removeAll()
        let pending = inflightCompletions
        inflightCompletions.removeAll()
        inflightLock.unlock()

        renderQueue.cancelAllOperations()
        for task in tasks {
            task.cancel()
        }
        let cancelErr = URLError(.cancelled)
        for callbacks in pending.values {
            for cb in callbacks {
                cb(nil, cancelErr)
            }
        }
    }

    private func currentGeneration() -> UInt64 {
        inflightLock.lock()
        let gen = requestGeneration
        inflightLock.unlock()
        return gen
    }

    private func isCurrentGeneration(_ gen: UInt64) -> Bool {
        inflightLock.lock()
        let ok = (requestGeneration == gen)
        inflightLock.unlock()
        return ok
    }

    /// Disk & cache filename for a native tile at `(z, x, y)` where `z <= maxNativeZ`.
    func nativeCacheKey(z: Int, x: Int, y: Int) -> String {
        "tile_\(z)_\(x)_\(y).png"
    }

    /// Remote URL for a native tile at `(z, x, y)` where `z <= maxNativeZ`.
    func nativeRemoteURL(z: Int, x: Int, y: Int) -> URL? {
        nil
    }

    override func url(forTilePath path: MKTileOverlayPath) -> URL {
        let parent = TileOverzoomHelper.parentTile(
            reqZ: path.z,
            reqX: path.x,
            reqY: path.y,
            maxNativeZ: maxNativeZ
        )
        if let custom = nativeRemoteURL(z: parent.z, x: parent.x, y: parent.y) {
            return custom
        }
        return super.url(forTilePath: path)
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let reqZ = max(0, min(maximumZ, path.z))
        let maxIdx = (1 << min(reqZ, 24)) - 1
        let reqX = max(0, min(maxIdx, path.x))
        let reqY = max(0, min(maxIdx, path.y))
        let gen = currentGeneration()

        // Native zoom level: serve directly from memory cache or bounded background queue
        if reqZ <= maxNativeZ {
            loadNativeTile(z: reqZ, x: reqX, y: reqY, generation: gen, result: result)
            return
        }

        // Overzoomed tile (reqZ > maxNativeZ): check rendered child cache first (lock-free fast path)
        let childKey = "oz_\(reqZ)_\(reqX)_\(reqY)" as NSString
        if let cachedChild = overzoomCache.object(forKey: childKey) {
            result(cachedChild as Data, nil)
            return
        }

        let parent = TileOverzoomHelper.parentTile(
            reqZ: reqZ,
            reqX: reqX,
            reqY: reqY,
            maxNativeZ: maxNativeZ
        )
        let parentKey = nativeCacheKey(z: parent.z, x: parent.x, y: parent.y) as NSString

        // Fast path: decoded parent UIImage already in memory
        if let cachedParentImage = nativeImageCache.object(forKey: parentKey),
           let cgImage = cachedParentImage.cgImage {
            let op = BlockOperation()
            op.addExecutionBlock { [weak self, weak op] in
                guard let self, let op, !op.isCancelled, self.isCurrentGeneration(gen) else {
                    result(nil, URLError(.cancelled))
                    return
                }
                if let cropped = TileOverzoomHelper.cropAndUpscale(
                    parentImage: cgImage,
                    dz: parent.dz,
                    reqX: reqX,
                    reqY: reqY,
                    outputSize: 256
                ) {
                    self.overzoomCache.setObject(cropped as NSData, forKey: childKey, cost: cropped.count)
                    result(cropped, nil)
                } else {
                    result(nil, URLError(.cannotDecodeContentData))
                }
            }
            renderQueue.addOperation(op)
            return
        }

        // Fetch native parent tile (coalescing concurrent requests for the same ancestor), then crop & upscale off-main
        loadNativeTile(z: parent.z, x: parent.x, y: parent.y, generation: gen) { [weak self] parentData, error in
            guard let self, self.isCurrentGeneration(gen) else {
                result(nil, error ?? URLError(.cancelled))
                return
            }

            let op = BlockOperation()
            op.addExecutionBlock { [weak self, weak op] in
                guard let self, let op, !op.isCancelled, self.isCurrentGeneration(gen) else {
                    result(nil, URLError(.cancelled))
                    return
                }
                guard let parentData else {
                    result(nil, error ?? URLError(.cannotLoadFromNetwork))
                    return
                }

                let parentImage: UIImage?
                if let cached = self.nativeImageCache.object(forKey: parentKey) {
                    parentImage = cached
                } else if let decoded = UIImage(data: parentData) {
                    let pixelCost = Int(decoded.size.width * decoded.size.height * decoded.scale * decoded.scale * 4)
                    self.nativeImageCache.setObject(decoded, forKey: parentKey, cost: max(1, pixelCost))
                    parentImage = decoded
                } else {
                    parentImage = nil
                }

                guard let cgImage = parentImage?.cgImage,
                      let cropped = TileOverzoomHelper.cropAndUpscale(
                        parentImage: cgImage,
                        dz: parent.dz,
                        reqX: reqX,
                        reqY: reqY,
                        outputSize: 256
                      ) else {
                    result(nil, URLError(.cannotDecodeContentData))
                    return
                }

                self.overzoomCache.setObject(cropped as NSData, forKey: childKey, cost: cropped.count)
                result(cropped, nil)
            }
            self.renderQueue.addOperation(op)
        }
    }

    private func loadNativeTile(
        z: Int,
        x: Int,
        y: Int,
        generation gen: UInt64,
        result: @escaping (Data?, Error?) -> Void
    ) {
        let key = nativeCacheKey(z: z, x: x, y: y)
        let nsKey = key as NSString

        // Instant in-memory cache hit (zero I/O)
        if let mem = nativeDataCache.object(forKey: nsKey) {
            result(mem as Data, nil)
            return
        }

        // Move all disk checks off the calling thread
        let diskURL = diskDirectory.appendingPathComponent(key)
        let op = BlockOperation()
        op.addExecutionBlock { [weak self, weak op] in
            guard let self, let op, !op.isCancelled, self.isCurrentGeneration(gen) else {
                result(nil, URLError(.cancelled))
                return
            }

            if let diskData = try? Data(contentsOf: diskURL), !diskData.isEmpty {
                self.nativeDataCache.setObject(diskData as NSData, forKey: nsKey, cost: diskData.count)
                result(diskData, nil)
                return
            }

            // Coalesce concurrent network fetches for the same native tile key
            self.inflightLock.lock()
            guard self.requestGeneration == gen else {
                self.inflightLock.unlock()
                result(nil, URLError(.cancelled))
                return
            }
            if self.inflightCompletions[key] != nil {
                self.inflightCompletions[key]?.append(result)
                self.inflightLock.unlock()
                return
            }
            self.inflightCompletions[key] = [result]
            self.inflightLock.unlock()

            guard let remoteURL = self.nativeRemoteURL(z: z, x: x, y: y) else {
                self.finishInflight(key: key, data: nil, error: URLError(.badURL))
                return
            }

            var request = URLRequest(url: remoteURL)
            request.timeoutInterval = 12

            let task = self.session.dataTask(with: request) { [weak self] data, response, error in
                guard let self else { return }
                if let data,
                   let http = response as? HTTPURLResponse,
                   (200...299).contains(http.statusCode),
                   !data.isEmpty {
                    self.nativeDataCache.setObject(data as NSData, forKey: nsKey, cost: data.count)
                    try? data.write(to: diskURL, options: .atomic)
                    TileDiskCacheEvictor.scheduleEvictionIfNeeded(at: self.diskDirectory)
                    self.finishInflight(key: key, data: data, error: nil)
                    return
                }

                if let urlErr = error as? URLError, urlErr.code == .cancelled {
                    self.finishInflight(key: key, data: nil, error: urlErr)
                    return
                }

                self.finishInflight(key: key, data: nil, error: error ?? URLError(.cannotLoadFromNetwork))
            }

            self.inflightLock.lock()
            self.inflightTasks[key] = task
            self.inflightLock.unlock()
            task.resume()
        }
        renderQueue.addOperation(op)
    }

    private func finishInflight(key: String, data: Data?, error: Error?) {
        inflightLock.lock()
        let callbacks = inflightCompletions.removeValue(forKey: key) ?? []
        inflightTasks.removeValue(forKey: key)
        inflightLock.unlock()

        for callback in callbacks {
            callback(data, error)
        }
    }
}

/// MapKit tile overlay serving NASA GIBS VIIRS Black Marble nighttime lights (`GoogleMapsCompatible_Level8`)
/// with native zoom `0...8` and seamless parent-tile overzooming up to `z = 20`.
final class NASAWorldviewBlackMarbleOverlay: OverzoomingTileOverlay {
    static let nativeMaxZoom = 8

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let diskDir = caches.appendingPathComponent("NASABlackMarble", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)

        super.init(
            urlTemplate: "https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/VIIRS_Black_Marble/default/default/GoogleMapsCompatible_Level8/{z}/{y}/{x}.png",
            maxNativeZ: Self.nativeMaxZoom,
            diskDirectory: diskDir,
            nativeCacheLimit: 120,
            overzoomCacheLimit: 240
        )
    }

    override func nativeCacheKey(z: Int, x: Int, y: Int) -> String {
        "bm_\(z)_\(y)_\(x).png"
    }

    override func nativeRemoteURL(z: Int, x: Int, y: Int) -> URL? {
        URL(
            string: "https://gibs.earthdata.nasa.gov/wmts/epsg3857/best/VIIRS_Black_Marble/default/default/GoogleMapsCompatible_Level8/\(z)/\(y)/\(x).png"
        )
    }
}

/// Custom tile renderer that composites NASA Black Marble using `.screen` blending so dark
/// regions remain transparent while city lights glow cleanly over Satellite imagery.
final class BlackMarbleTileRenderer: MKTileOverlayRenderer {
    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        context.saveGState()
        context.setBlendMode(.screen)
        super.draw(mapRect, zoomScale: zoomScale, in: context)
        context.restoreGState()
    }
}
