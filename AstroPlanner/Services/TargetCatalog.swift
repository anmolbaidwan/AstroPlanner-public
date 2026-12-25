import Foundation
import Observation

// MARK: - Compact Little-Endian Binary Cache Codec (Shared by OpenNGC & HYG Catalogs)

nonisolated enum CatalogBinaryCacheSupport {
    struct BundleFingerprint: Equatable, Sendable {
        let fileSize: UInt64
        let modificationSeconds: Int64

        static func forResource(named name: String, extension ext: String, in bundle: Bundle = .main) -> (url: URL, fingerprint: BundleFingerprint)? {
            guard let url = bundle.url(forResource: name, withExtension: ext) else { return nil }
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let size = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
            let modDate = (attrs?[.modificationDate] as? Date) ?? .distantPast
            let modSec = Int64(modDate.timeIntervalSince1970.rounded(.towardZero))
            return (url, BundleFingerprint(fileSize: size, modificationSeconds: modSec))
        }
    }

    static func cacheFileURL(named filename: String) -> URL? {
        guard let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = cachesDir.appendingPathComponent("AstroPlannerCatalogCache", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir.appendingPathComponent(filename)
    }

    struct Writer {
        private(set) var data: Data

        init(capacity: Int = 65_536) {
            self.data = Data()
            self.data.reserveCapacity(capacity)
        }

        mutating func writeUInt8(_ value: UInt8) {
            data.append(value)
        }

        mutating func writeBool(_ value: Bool) {
            data.append(value ? 1 : 0)
        }

        mutating func writeUInt16(_ value: UInt16) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        mutating func writeInt32(_ value: Int32) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        mutating func writeUInt32(_ value: UInt32) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        mutating func writeInt64(_ value: Int64) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        mutating func writeUInt64(_ value: UInt64) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        mutating func writeDouble(_ value: Double) {
            writeUInt64(value.bitPattern)
        }

        mutating func writeOptionalDouble(_ value: Double?) {
            if let value {
                writeUInt8(1)
                writeDouble(value)
            } else {
                writeUInt8(0)
            }
        }

        mutating func writeOptionalInt(_ value: Int?) {
            if let value {
                writeUInt8(1)
                writeInt32(Int32(clamping: value))
            } else {
                writeUInt8(0)
            }
        }

        mutating func writeString(_ value: String) {
            let utf8 = value.utf8
            let count = min(utf8.count, Int(UInt16.max) - 1)
            writeUInt16(UInt16(count))
            if count > 0 {
                if count == utf8.count {
                    data.append(contentsOf: utf8)
                } else {
                    data.append(contentsOf: utf8.prefix(count))
                }
            }
        }

        mutating func writeOptionalString(_ value: String?) {
            guard let value else {
                writeUInt16(UInt16.max)
                return
            }
            writeString(value)
        }
    }

    struct Reader {
        private let bytes: [UInt8]
        private var offset: Int = 0

        init(data: Data) {
            self.bytes = Array(data)
        }

        var hasRemaining: Bool { offset < bytes.count }

        mutating func readUInt8() -> UInt8? {
            guard bytes.count - offset >= 1 else { return nil }
            let val = bytes[offset]
            offset += 1
            return val
        }

        mutating func readBool() -> Bool? {
            guard let b = readUInt8() else { return nil }
            return b != 0
        }

        mutating func readUInt16() -> UInt16? {
            guard bytes.count - offset >= 2 else { return nil }
            let val = UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
            offset += 2
            return val
        }

        mutating func readInt32() -> Int32? {
            guard let u = readUInt32() else { return nil }
            return Int32(bitPattern: u)
        }

        mutating func readUInt32() -> UInt32? {
            guard bytes.count - offset >= 4 else { return nil }
            let val = UInt32(bytes[offset])
                | (UInt32(bytes[offset + 1]) << 8)
                | (UInt32(bytes[offset + 2]) << 16)
                | (UInt32(bytes[offset + 3]) << 24)
            offset += 4
            return val
        }

        mutating func readInt64() -> Int64? {
            guard let u = readUInt64() else { return nil }
            return Int64(bitPattern: u)
        }

        mutating func readUInt64() -> UInt64? {
            guard bytes.count - offset >= 8 else { return nil }
            var val: UInt64 = 0
            for i in 0..<8 {
                val |= UInt64(bytes[offset + i]) << (UInt64(i) * 8)
            }
            offset += 8
            return val
        }

        mutating func readDouble() -> Double? {
            guard let bits = readUInt64() else { return nil }
            return Double(bitPattern: bits)
        }

        mutating func readOptionalDouble() -> Double?? {
            guard let present = readUInt8() else { return nil }
            if present == 0 { return .some(nil) }
            guard let value = readDouble() else { return nil }
            return .some(value)
        }

        mutating func readOptionalInt() -> Int?? {
            guard let present = readUInt8() else { return nil }
            if present == 0 { return .some(nil) }
            guard let value = readInt32() else { return nil }
            return .some(Int(value))
        }

        mutating func readString() -> String? {
            guard let len = readUInt16(), len != UInt16.max else { return nil }
            let count = Int(len)
            guard bytes.count - offset >= count else { return nil }
            let result = String(decoding: bytes[offset..<(offset + count)], as: UTF8.self)
            offset += count
            return result
        }

        mutating func readOptionalString() -> String?? {
            guard let len = readUInt16() else { return nil }
            if len == UInt16.max { return .some(nil) }
            let count = Int(len)
            guard bytes.count - offset >= count else { return nil }
            let result = String(decoding: bytes[offset..<(offset + count)], as: UTF8.self)
            offset += count
            return .some(result)
        }
    }
}

// MARK: - Indexed OpenNGC Payload & Background Loader

nonisolated struct TargetSearchEntry: Sendable {
    let targetIndex: Int
    let catCompact: String
    let altCompact: String
    let altParts: [String]
    let nameLower: String
    let constellationLower: String
    let categoryLower: String
    let typeDescLower: String
}

nonisolated struct TargetCatalogPayload: Sendable {
    let allTargets: [CelestialTarget]
    let showcaseTargets: [CelestialTarget]
    let skyMapDeepSkyTargets: [CelestialTarget]
    let searchIndex: [TargetSearchEntry]
    /// O(1) alias lookup mapping normalized catalog codes (e.g., `"NGC 1976"`, `"C20"`, `"M42"`),
    /// compact lowercased IDs, and lowercased common names to primary canonical IDs (`"M42"`, `"NGC 7000"`).
    let canonicalAliasMap: [String: String]
    /// O(1) lookup from primary canonical target ID to its `CelestialTarget`.
    let targetByCanonicalID: [String: CelestialTarget]
    let loadedFromBinaryCache: Bool

    func canonicalID(forCatalogID catalogID: String?, name: String) -> String {
        TargetCanonicalizer.canonicalID(
            catalogID: catalogID,
            name: name,
            aliasLookup: canonicalAliasMap
        )
    }

    func target(forCanonicalID canonicalID: String) -> CelestialTarget? {
        if let direct = targetByCanonicalID[canonicalID] {
            return direct
        }
        let normalized = TargetCanonicalizer.normalizeCatalogCode(canonicalID)
        if let mapped = canonicalAliasMap[normalized], let target = targetByCanonicalID[mapped] {
            return target
        }
        return nil
    }

    func search(_ query: String, limit: Int = 75) -> [CelestialTarget] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Array(showcaseTargets.prefix(limit)) }

        let lowered = trimmed.lowercased()
        let compact = lowered.replacingOccurrences(of: " ", with: "")

        var exactMatches: [CelestialTarget] = []
        var prefixMatches: [CelestialTarget] = []
        var substringMatches: [CelestialTarget] = []
        exactMatches.reserveCapacity(8)
        prefixMatches.reserveCapacity(min(limit, 32))
        substringMatches.reserveCapacity(min(limit, 32))

        for entry in searchIndex {
            let target = allTargets[entry.targetIndex]
            if entry.catCompact == compact
                || entry.nameLower == lowered
                || entry.altParts.contains(compact) {
                exactMatches.append(target)
            } else if entry.catCompact.hasPrefix(compact)
                || entry.nameLower.hasPrefix(lowered)
                || (!entry.altCompact.isEmpty && entry.altCompact.contains(compact)) {
                prefixMatches.append(target)
            } else if entry.nameLower.contains(lowered)
                || entry.constellationLower.contains(lowered)
                || entry.categoryLower.contains(lowered)
                || entry.typeDescLower.contains(lowered) {
                substringMatches.append(target)
            }

            if exactMatches.count + prefixMatches.count >= limit * 2 && substringMatches.count >= limit {
                break
            }
        }

        let combined = exactMatches + prefixMatches + substringMatches
        return Array(combined.prefix(limit))
    }
}

/// Thread-safe background actor that decodes OpenNGC off `@MainActor`, maintains a compact
/// binary cache in `Caches/AstroPlannerCatalogCache/`, and executes indexed searches off-main.
actor TargetCatalogLoader {
    static let shared = TargetCatalogLoader()

    private var cachedPayload: TargetCatalogPayload?
    private var inFlightTask: Task<TargetCatalogPayload, Never>?

    func loadPayload() async -> TargetCatalogPayload {
        if let cachedPayload {
            return cachedPayload
        }
        if let existing = inFlightTask {
            return await existing.value
        }

        let task = Task.detached(priority: .userInitiated) {
            TargetCatalog.loadPayloadOffMain()
        }
        inFlightTask = task
        let payload = await task.value
        cachedPayload = payload
        inFlightTask = nil
        return payload
    }

    func search(_ query: String, limit: Int = 75) async -> [CelestialTarget] {
        let payload = await loadPayload()
        return payload.search(query, limit: limit)
    }
}

/// Main-actor observable store for SwiftUI views so OpenNGC targets load asynchronously
/// without blocking app launch or tab switches.
@MainActor
@Observable
final class TargetCatalogStore {
    static let shared = TargetCatalogStore()

    private(set) var isLoaded = false
    private(set) var totalCount: Int = 0
    private(set) var allTargets: [CelestialTarget] = []
    private(set) var showcaseTargets: [CelestialTarget] = []
    private(set) var skyMapDeepSkyTargets: [CelestialTarget] = []
    private(set) var canonicalAliasMap: [String: String] = [:]
    private(set) var targetByCanonicalID: [String: CelestialTarget] = [:]

    private var loadTask: Task<Void, Never>?

    private init() {}

    func ensureLoaded() {
        guard !isLoaded, loadTask == nil else { return }
        loadTask = Task { [weak self] in
            let payload = await TargetCatalogLoader.shared.loadPayload()
            guard let self else { return }
            self.allTargets = payload.allTargets
            self.showcaseTargets = payload.showcaseTargets
            self.skyMapDeepSkyTargets = payload.skyMapDeepSkyTargets
            self.canonicalAliasMap = payload.canonicalAliasMap
            self.targetByCanonicalID = payload.targetByCanonicalID
            self.totalCount = payload.allTargets.count
            self.isLoaded = true
            self.loadTask = nil
        }
    }

    func canonicalID(forCatalogID catalogID: String?, name: String) -> String {
        TargetCanonicalizer.canonicalID(
            catalogID: catalogID,
            name: name,
            aliasLookup: canonicalAliasMap.isEmpty ? nil : canonicalAliasMap
        )
    }

    func target(forCanonicalID canonicalID: String) -> CelestialTarget? {
        if let direct = targetByCanonicalID[canonicalID] {
            return direct
        }
        let normalized = TargetCanonicalizer.normalizeCatalogCode(canonicalID)
        if let mapped = canonicalAliasMap[normalized], let target = targetByCanonicalID[mapped] {
            return target
        }
        return nil
    }
}

// MARK: - TargetCatalog (Synchronous API Preserved for Tests + Binary Cache Codec)

nonisolated enum TargetCatalog {
    private static let binaryMagic: UInt32 = 0x4150_5443 // "APTC"
    private static let binaryVersion: UInt32 = 2
    private static let cacheFileName = "TargetsCatalog.v2.bin"

    /// Synchronous payload backing legacy/unit-test static properties.
    /// App UI uses `TargetCatalogStore.shared` / `TargetCatalogLoader.shared` so `@MainActor` never blocks.
    private static let syncPayload: TargetCatalogPayload = loadPayloadOffMain()

    /// Full offline OpenNGC + Messier + Caldwell + Solar System catalog (~12,588+ objects).
    static var allTargets: [CelestialTarget] { syncPayload.allTargets }

    /// Fast curated showcase subset (~460 objects: all 110 Messier, all 109 Caldwell, planets,
    /// and bright/large NGC/IC objects) precomputed on snapshot refresh for instant browsing.
    static var showcaseTargets: [CelestialTarget] { syncPayload.showcaseTargets }

    static func loadPayloadOffMain() -> TargetCatalogPayload {
        var targets: [CelestialTarget]?
        var fromBinaryCache = false

        let bundleInfo = CatalogBinaryCacheSupport.BundleFingerprint.forResource(
            named: "TargetsCatalog",
            extension: "json"
        )

        if let info = bundleInfo,
           let cacheURL = CatalogBinaryCacheSupport.cacheFileURL(named: cacheFileName),
           let cachedData = try? Data(contentsOf: cacheURL),
           let decoded = decodeBinary(cachedData, expectedFingerprint: info.fingerprint),
           !decoded.isEmpty {
            targets = decoded
            fromBinaryCache = true
        }

        if targets == nil {
            if let info = bundleInfo,
               let jsonData = try? Data(contentsOf: info.url),
               let decoded = try? JSONDecoder().decode([CelestialTarget].self, from: jsonData),
               !decoded.isEmpty {
                targets = decoded
                if let cacheURL = CatalogBinaryCacheSupport.cacheFileURL(named: cacheFileName) {
                    let binary = encodeBinary(decoded, fingerprint: info.fingerprint)
                    try? binary.write(to: cacheURL, options: .atomic)
                }
            } else {
                targets = fallbackTargets
            }
        }

        let resolvedTargets = targets ?? fallbackTargets
        let payload = buildPayload(from: resolvedTargets, loadedFromBinaryCache: fromBinaryCache)

        return payload
    }

    static func buildPayload(from targets: [CelestialTarget], loadedFromBinaryCache: Bool) -> TargetCatalogPayload {
        let showcase = Array(targets.filter(\.isShowcaseTarget).prefix(460))
        let skyMapDSOs = targets
            .filter { $0.planetKey == nil }
            .sorted { a, b in
                let aRank = (a.isMessier ? 0 : (a.isCaldwell ? 1 : 2))
                let bRank = (b.isMessier ? 0 : (b.isCaldwell ? 1 : 2))
                if aRank != bRank { return aRank < bRank }
                if abs(a.magnitude - b.magnitude) > 0.05 { return a.magnitude < b.magnitude }
                return a.widthArcmin > b.widthArcmin
            }

        var searchIndex: [TargetSearchEntry] = []
        searchIndex.reserveCapacity(targets.count)
        var canonicalAliasMap: [String: String] = [:]
        canonicalAliasMap.reserveCapacity(targets.count * 3)
        var targetByCanonicalID: [String: CelestialTarget] = [:]
        targetByCanonicalID.reserveCapacity(targets.count)

        for (idx, target) in targets.enumerated() {
            let catCompact = target.catalogID.lowercased().replacingOccurrences(of: " ", with: "")
            let altCompact = (target.alternateIDs ?? "").lowercased().replacingOccurrences(of: " ", with: "")
            let altParts = altCompact.isEmpty ? [] : altCompact.split(separator: ",").map(String.init)
            searchIndex.append(
                TargetSearchEntry(
                    targetIndex: idx,
                    catCompact: catCompact,
                    altCompact: altCompact,
                    altParts: altParts,
                    nameLower: target.name.lowercased(),
                    constellationLower: target.constellation.lowercased(),
                    categoryLower: target.category.rawValue.lowercased(),
                    typeDescLower: target.openNGCTypeDescription.lowercased()
                )
            )

            let primaryCanonical = target.canonicalTargetID
            if targetByCanonicalID[primaryCanonical] == nil {
                targetByCanonicalID[primaryCanonical] = target
            }
            canonicalAliasMap[primaryCanonical] = primaryCanonical
            canonicalAliasMap[target.id.lowercased()] = primaryCanonical
            canonicalAliasMap[catCompact] = primaryCanonical

            if let alt = target.alternateIDs, !alt.isEmpty {
                for rawPart in alt.split(separator: ",") {
                    let normalizedAlt = TargetCanonicalizer.normalizeCatalogCode(String(rawPart))
                    if !normalizedAlt.isEmpty, canonicalAliasMap[normalizedAlt] == nil {
                        canonicalAliasMap[normalizedAlt] = primaryCanonical
                    }
                    let compactAlt = normalizedAlt.lowercased().replacingOccurrences(of: " ", with: "")
                    if !compactAlt.isEmpty, canonicalAliasMap[compactAlt] == nil {
                        canonicalAliasMap[compactAlt] = primaryCanonical
                    }
                }
            }

            let trimmedNameLower = target.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !trimmedNameLower.isEmpty,
               trimmedNameLower != primaryCanonical.lowercased() {
                if canonicalAliasMap[trimmedNameLower] == nil {
                    canonicalAliasMap[trimmedNameLower] = primaryCanonical
                }
                for leadingPrefix in ["great ", "the "] where trimmedNameLower.hasPrefix(leadingPrefix) {
                    let stripped = String(trimmedNameLower.dropFirst(leadingPrefix.count))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if stripped.count >= 6, canonicalAliasMap[stripped] == nil {
                        canonicalAliasMap[stripped] = primaryCanonical
                    }
                }
            }
        }

        return TargetCatalogPayload(
            allTargets: targets,
            showcaseTargets: showcase,
            skyMapDeepSkyTargets: skyMapDSOs,
            searchIndex: searchIndex,
            canonicalAliasMap: canonicalAliasMap,
            targetByCanonicalID: targetByCanonicalID,
            loadedFromBinaryCache: loadedFromBinaryCache
        )
    }

    // MARK: - Binary Cache Serialization

    static func encodeBinary(
        _ targets: [CelestialTarget],
        fingerprint: CatalogBinaryCacheSupport.BundleFingerprint
    ) -> Data {
        var writer = CatalogBinaryCacheSupport.Writer(capacity: targets.count * 168)
        writer.writeUInt32(binaryMagic)
        writer.writeUInt32(binaryVersion)
        writer.writeUInt64(fingerprint.fileSize)
        writer.writeInt64(fingerprint.modificationSeconds)
        writer.writeUInt32(UInt32(targets.count))

        for t in targets {
            writer.writeString(t.id)
            writer.writeString(t.catalogID)
            writer.writeOptionalString(t.alternateIDs)
            writer.writeString(t.name)
            writer.writeString(t.constellation)
            writer.writeUInt8(categoryByte(t.category))
            writer.writeString(t.openNGCType)
            writer.writeDouble(t.rightAscensionHours)
            writer.writeDouble(t.declinationDegrees)
            writer.writeDouble(t.magnitude)
            writer.writeOptionalDouble(t.surfaceBrightnessB)
            writer.writeDouble(t.widthArcmin)
            writer.writeDouble(t.heightArcmin)
            writer.writeOptionalDouble(t.positionAngleDeg)
            writer.writeUInt8(filterByte(t.recommendedFilter))
            writer.writeBool(t.isWideFieldCandidate)
            writer.writeOptionalString(t.planetKey)
            writer.writeString(t.notes)
            writer.writeDouble(t.equatorialVector.x)
            writer.writeDouble(t.equatorialVector.y)
            writer.writeDouble(t.equatorialVector.z)
        }
        return writer.data
    }

    static func decodeBinary(
        _ data: Data,
        expectedFingerprint: CatalogBinaryCacheSupport.BundleFingerprint
    ) -> [CelestialTarget]? {
        var reader = CatalogBinaryCacheSupport.Reader(data: data)
        guard reader.readUInt32() == binaryMagic,
              reader.readUInt32() == binaryVersion,
              reader.readUInt64() == expectedFingerprint.fileSize,
              reader.readInt64() == expectedFingerprint.modificationSeconds,
              let countU32 = reader.readUInt32() else {
            return nil
        }

        let count = Int(countU32)
        guard count > 0, count <= 100_000 else { return nil }

        var targets: [CelestialTarget] = []
        targets.reserveCapacity(count)

        for _ in 0..<count {
            guard let id = reader.readString(),
                  let catalogID = reader.readString(),
                  let altIDs = reader.readOptionalString(),
                  let name = reader.readString(),
                  let constellation = reader.readString(),
                  let catByte = reader.readUInt8(),
                  let category = categoryFromByte(catByte),
                  let openNGCType = reader.readString(),
                  let ra = reader.readDouble(),
                  let dec = reader.readDouble(),
                  let mag = reader.readDouble(),
                  let sb = reader.readOptionalDouble(),
                  let width = reader.readDouble(),
                  let height = reader.readDouble(),
                  let pa = reader.readOptionalDouble(),
                  let fltByte = reader.readUInt8(),
                  let filter = filterFromByte(fltByte),
                  let isWide = reader.readBool(),
                  let planetKey = reader.readOptionalString(),
                  let notes = reader.readString(),
                  let vx = reader.readDouble(),
                  let vy = reader.readDouble(),
                  let vz = reader.readDouble(),
                  ra.isFinite, dec.isFinite, mag.isFinite, width.isFinite, height.isFinite,
                  vx.isFinite, vy.isFinite, vz.isFinite else {
                return nil
            }

            targets.append(
                CelestialTarget(
                    id: id,
                    catalogID: catalogID,
                    alternateIDs: altIDs,
                    name: name,
                    constellation: constellation,
                    category: category,
                    openNGCType: openNGCType,
                    rightAscensionHours: ra,
                    declinationDegrees: dec,
                    magnitude: mag,
                    surfaceBrightnessB: sb,
                    widthArcmin: width,
                    heightArcmin: height,
                    positionAngleDeg: pa,
                    recommendedFilter: filter,
                    isWideFieldCandidate: isWide,
                    planetKey: planetKey,
                    notes: notes,
                    precomputedEquatorialVector: SkyVector3(x: vx, y: vy, z: vz)
                )
            )
        }
        return targets
    }

    private static func categoryByte(_ c: TargetCategory) -> UInt8 {
        switch c {
        case .nebula: 0
        case .galaxy: 1
        case .cluster: 2
        case .planetaryNebula: 3
        case .milkyWay: 4
        case .planet: 5
        }
    }

    private static func categoryFromByte(_ b: UInt8) -> TargetCategory? {
        switch b {
        case 0: .nebula
        case 1: .galaxy
        case 2: .cluster
        case 3: .planetaryNebula
        case 4: .milkyWay
        case 5: .planet
        default: nil
        }
    }

    private static func filterByte(_ f: RecommendedFilterType) -> UInt8 {
        switch f {
        case .uvIrCut: 0
        case .dualBand: 1
        case .broadbandOrDual: 2
        }
    }

    private static func filterFromByte(_ b: UInt8) -> RecommendedFilterType? {
        switch b {
        case 0: .uvIrCut
        case 1: .dualBand
        case 2: .broadbandOrDual
        default: nil
        }
    }

    private static let fallbackTargets: [CelestialTarget] = [
        CelestialTarget(
            id: "m42", catalogID: "M42", alternateIDs: "NGC 1976", name: "Orion Nebula", constellation: "Orion",
            category: .nebula, openNGCType: "HII", rightAscensionHours: 5.588, declinationDegrees: -5.391,
            magnitude: 4.0, widthArcmin: 85, heightArcmin: 60, positionAngleDeg: 135,
            recommendedFilter: .dualBand, isWideFieldCandidate: true,
            planetKey: nil, notes: "Blend short 10s subs for Trapezium core with longer stacks."
        ),
        CelestialTarget(
            id: "m31", catalogID: "M31", alternateIDs: "NGC 224", name: "Andromeda Galaxy", constellation: "Andromeda",
            category: .galaxy, openNGCType: "G", rightAscensionHours: 0.712, declinationDegrees: 41.269,
            magnitude: 3.4, widthArcmin: 178, heightArcmin: 63, positionAngleDeg: 35,
            recommendedFilter: .uvIrCut, isWideFieldCandidate: true,
            planetKey: nil, notes: "2-panel mosaic preserves outer spiral arms at ~2.8° FOV."
        )
    ]

    /// Fast local search across all 12,500+ Messier, Caldwell, NGC, IC objects, and planets.
    /// Normalizes whitespace so both "NGC7000" and "NGC 7000" or "M 31" and "M31" match instantaneously.
    static func search(_ query: String, limit: Int = 75) -> [CelestialTarget] {
        syncPayload.search(query, limit: limit)
    }

    /// Evaluates a single target on demand against observer location, twilight, moon, and active rig.
    static func buildReport(
        for target: CelestialTarget,
        referenceDate: Date,
        location: ObservingLocation,
        twilight: TwilightSchedule,
        moon: MoonInfo,
        rig: RigProfile,
        timeZone: TimeZone? = nil
    ) -> TargetNightReport {
        let resolvedTimeZone = timeZone ?? location.localTimeZone
        let scoringWindow = twilight.effectiveImagingWindow ?? twilight.nightWindow
        let stepMinutes = 15

        var eq = target.coordinate
        var widthArcmin = target.widthArcmin
        var heightArcmin = target.heightArcmin

        if let planetKey = target.planetKey,
           let ephem = AstronomyEngine.planetEphemeris(planetKey: planetKey, for: referenceDate) {
            eq = ephem.coordinate
            widthArcmin = max(0.1, ephem.diameterArcmin)
            heightArcmin = max(0.1, ephem.diameterArcmin)
        }

        let currentPos = AstronomyEngine.horizontalCoordinate(
            for: eq,
            at: referenceDate,
            latitudeDegrees: location.latitude,
            longitudeDegrees: location.longitude
        )
        let samples = AstronomyEngine.altitudeSamples(
            for: eq,
            in: twilight.nightWindow,
            latitudeDegrees: location.latitude,
            longitudeDegrees: location.longitude,
            stepMinutes: stepMinutes
        )

        let darkSamples = samples.filter { $0.date >= scoringWindow.start && $0.date <= scoringWindow.end }
        let effectiveSamples = darkSamples.isEmpty ? samples : darkSamples

        let peakSample = effectiveSamples.max { $0.altitude < $1.altitude }
        let peakAlt = peakSample?.altitude ?? currentPos.altitude
        let transitTime = peakAlt > 0 ? peakSample?.date : nil

        let above30Count = effectiveSamples.filter { $0.altitude >= 30.0 }.count
        let hoursAbove30 = Double(above30Count) * Double(stepMinutes) / 60.0

        let moonSep = AstronomyEngine.angularSeparationDegrees(between: eq, and: moon.coordinate)
        let framing = rig.evaluateFraming(targetWidthArcmin: widthArcmin, targetHeightArcmin: heightArcmin)
        let filterRec = FilterRecommendation.recommend(
            for: target,
            moonIllumination: moon.illumination,
            moonSeparationDegrees: moonSep,
            rig: rig
        )

        // Composite target suitability score (0...100)
        let altScore = min(1.0, max(0.0, (peakAlt - 10.0) / 55.0)) * 40.0
        let windowScore = min(1.0, hoursAbove30 / 5.0) * 30.0
        let moonPenalty = (filterRec.choice == .dualBand) ? moon.illumination * 0.35 : moon.illumination
        let sepRatio = min(1.0, max(0.0, moonSep / 90.0))
        let moonScore = (1.0 - (1.0 - sepRatio) * moonPenalty) * 20.0
        let framingBonus: Double
        switch framing.fit {
        case .fitsFrame: framingBonus = 10.0
        case .wideField: framingBonus = 8.0
        case .mosaic: framingBonus = 5.0
        case .tooSmall: framingBonus = 1.0
        }
        let totalScore = Int((altScore + windowScore + moonScore + framingBonus).rounded())

        return TargetNightReport(
            target: target,
            resolvedCoordinate: eq,
            resolvedWidthArcmin: widthArcmin,
            resolvedHeightArcmin: heightArcmin,
            currentPosition: currentPos,
            peakAltitude: peakAlt,
            transitTime: transitTime,
            formattedTransitTime: transitTime.map { AstroTimeFormat.time($0, timeZone: resolvedTimeZone) },
            hoursAbove30Degrees: hoursAbove30,
            moonSeparationDegrees: moonSep,
            score: min(100, max(0, totalScore)),
            framingFit: framing.fit,
            framingCoverageRatio: framing.coverageRatio,
            altitudeSamples: samples,
            filterRecommendation: filterRec
        )
    }

    /// Evaluates showcase targets (or an explicit target list) against observer location, twilight, moon, and rig FOV.
    static func buildReports(
        targets: [CelestialTarget] = showcaseTargets,
        referenceDate: Date,
        location: ObservingLocation,
        twilight: TwilightSchedule,
        moon: MoonInfo,
        rig: RigProfile,
        timeZone: TimeZone? = nil
    ) -> [TargetNightReport] {
        targets
            .map {
                buildReport(
                    for: $0,
                    referenceDate: referenceDate,
                    location: location,
                    twilight: twilight,
                    moon: moon,
                    rig: rig,
                    timeZone: timeZone
                )
            }
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.peakAltitude > rhs.peakAltitude
            }
    }
}
