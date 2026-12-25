import Foundation

nonisolated enum TargetCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case nebula = "Nebula"
    case galaxy = "Galaxy"
    case cluster = "Cluster"
    case planetaryNebula = "Planetary"
    case milkyWay = "Milky Way"
    case planet = "Planet"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .nebula: "NEB"
        case .galaxy: "GAL"
        case .cluster: "CLU"
        case .planetaryNebula: "PN"
        case .milkyWay: "MW"
        case .planet: "PLN"
        }
    }

    var systemImage: String {
        switch self {
        case .nebula: "smoke"
        case .galaxy: "hurricane"
        case .cluster: "circle.grid.3x3"
        case .planetaryNebula: "circle.circle"
        case .milkyWay: "sparkles"
        case .planet: "globe"
        }
    }

    static func fromOpenNGCType(_ code: String) -> TargetCategory {
        switch code {
        case "G", "GGroup", "GPair", "GTrpl": return .galaxy
        case "PN": return .planetaryNebula
        case "OCl", "GCl", "*Ass", "*Grp", "OCl+N": return .cluster
        case "Pln": return .planet
        case "MW": return .milkyWay
        default: return .nebula
        }
    }
}

nonisolated enum RecommendedFilterType: String, Codable, Sendable {
    case uvIrCut = "UV/IR-Cut"
    case dualBand = "Dual-Band Ha/OIII"
    case broadbandOrDual = "UV/IR-Cut or Dual-Band"
}

/// Live nightly filter auto-recommender combining OpenNGC target emission physics,
/// tonight's Moon illumination & angular separation, and the user's active Rig filter inventory.
nonisolated struct FilterRecommendation: Equatable, Sendable {
    enum Choice: String, Equatable, Sendable {
        case dualBand = "Dual-Band Ha/OIII"
        case uvIrCut = "UV/IR-Cut"
    }

    let choice: Choice
    /// Resolved filter label matching the active rig's installed filter when available (e.g. "L-eXtreme" or "UV/IR-Cut").
    let displayName: String
    let isBuiltInOnRig: Bool
    let reason: String
    let isMoonDriven: Bool

    init(
        choice: Choice,
        displayName: String? = nil,
        isBuiltInOnRig: Bool = false,
        reason: String,
        isMoonDriven: Bool
    ) {
        self.choice = choice
        self.displayName = displayName ?? choice.rawValue
        self.isBuiltInOnRig = isBuiltInOnRig
        self.reason = reason
        self.isMoonDriven = isMoonDriven
    }

    static func recommend(
        for target: CelestialTarget,
        moonIllumination: Double,
        moonSeparationDegrees: Double,
        rig: RigProfile? = nil
    ) -> FilterRecommendation {
        let moonPct = Int((moonIllumination * 100).rounded())
        let sepDeg = Int(moonSeparationDegrees.rounded())
        let brightMoon = moonIllumination >= 0.35
        let closeMoon = moonSeparationDegrees < 60.0

        let hasRigInventory = (rig?.builtInFilters.isEmpty == false)
        let rigNarrowband = rig?.primaryNarrowbandFilter
        let rigBroadband = rig?.primaryBroadbandFilter

        if target.isEmissionNarrowbandTarget {
            // If the active rig defines an explicit filter inventory without any narrowband filter,
            // honor the rig's actual broadband filter instead of recommending hardware the user doesn't have.
            if let rig, hasRigInventory, rigNarrowband == nil {
                let fallbackFilter = rigBroadband ?? rig.builtInFilters.first ?? Choice.uvIrCut.rawValue
                let moonNote = brightMoon ? " · \(moonPct)% Moon" : ""
                return FilterRecommendation(
                    choice: .uvIrCut,
                    displayName: fallbackFilter,
                    isBuiltInOnRig: true,
                    reason: "Emission target · using \(rig.name) filter\(moonNote)",
                    isMoonDriven: brightMoon && closeMoon
                )
            }

            let filterName = rigNarrowband ?? Choice.dualBand.rawValue
            let builtIn = rigNarrowband != nil

            if brightMoon && closeMoon {
                return FilterRecommendation(
                    choice: .dualBand,
                    displayName: filterName,
                    isBuiltInOnRig: builtIn,
                    reason: "Emission target · rejects \(moonPct)% Moon at \(sepDeg)° sep",
                    isMoonDriven: true
                )
            }
            if brightMoon {
                return FilterRecommendation(
                    choice: .dualBand,
                    displayName: filterName,
                    isBuiltInOnRig: builtIn,
                    reason: "Emission target · cuts \(moonPct)% lunar skyglow",
                    isMoonDriven: true
                )
            }
            return FilterRecommendation(
                choice: .dualBand,
                displayName: filterName,
                isBuiltInOnRig: builtIn,
                reason: "Ha/OIII emission target · maximizes nebula contrast",
                isMoonDriven: false
            )
        }

        // Broadband continuum targets (galaxies, star clusters, reflection/dark nebulae, planets)
        let broadbandName = rigBroadband ?? rig?.builtInFilters.first ?? Choice.uvIrCut.rawValue
        let builtInBroadband = rigBroadband != nil || hasRigInventory

        if brightMoon && closeMoon {
            return FilterRecommendation(
                choice: .uvIrCut,
                displayName: broadbandName,
                isBuiltInOnRig: builtInBroadband,
                reason: "Broadband continuum · \(moonPct)% Moon nearby (\(sepDeg)°)",
                isMoonDriven: true
            )
        }
        if brightMoon {
            return FilterRecommendation(
                choice: .uvIrCut,
                displayName: broadbandName,
                isBuiltInOnRig: builtInBroadband,
                reason: "Broadband continuum · preserve star & galaxy color",
                isMoonDriven: false
            )
        }
        return FilterRecommendation(
            choice: .uvIrCut,
            displayName: broadbandName,
            isBuiltInOnRig: builtInBroadband,
            reason: "Broadband target · full natural RGB transmission",
            isMoonDriven: false
        )
    }
}

nonisolated struct CelestialTarget: Identifiable, Equatable, Hashable, Codable, Sendable {
    let id: String
    let catalogID: String
    /// Alternate catalog cross-references (e.g., "NGC 224", "C20", "IC 1805").
    let alternateIDs: String?
    let name: String
    let constellation: String
    let category: TargetCategory
    /// Raw OpenNGC classification code (e.g., "G", "HII", "PN", "SNR", "OCl", "GCl", "RfN", "Neb").
    let openNGCType: String
    let rightAscensionHours: Double
    let declinationDegrees: Double
    let magnitude: Double
    /// Optional OpenNGC B-band surface brightness (mag/arcsec²), when available in catalog data.
    let surfaceBrightnessB: Double?
    /// Major axis angular size in arcminutes (for planets, dynamically computed when available).
    let widthArcmin: Double
    /// Minor axis angular size in arcminutes.
    let heightArcmin: Double
    /// OpenNGC position angle in degrees East of North (nil if circular/unspecified).
    let positionAngleDeg: Double?
    let recommendedFilter: RecommendedFilterType
    let isWideFieldCandidate: Bool
    /// Optional solar system body identifier ("mercury", "venus", "mars", "jupiter", "saturn").
    let planetKey: String?
    let notes: String
    /// Precomputed J2000 equatorial unit vector for 60fps SkyMap rendering.
    let equatorialVector: SkyVector3

    private enum CompactKeys: String, CodingKey {
        case id, cat, alt, name, con, t, ra, dec, mag, sb, surfBrB = "surf_br_B", maj, min, pa, pk, notes
    }

    private enum LegacyKeys: String, CodingKey {
        case id, catalogID, name, constellation, category, rightAscensionHours, declinationDegrees,
             magnitude, surfaceBrightnessB, widthArcmin, heightArcmin, recommendedFilter, isWideFieldCandidate, planetKey, notes
    }

    init(
        id: String,
        catalogID: String,
        alternateIDs: String? = nil,
        name: String,
        constellation: String,
        category: TargetCategory,
        openNGCType: String? = nil,
        rightAscensionHours: Double,
        declinationDegrees: Double,
        magnitude: Double,
        surfaceBrightnessB: Double? = nil,
        widthArcmin: Double,
        heightArcmin: Double,
        positionAngleDeg: Double? = nil,
        recommendedFilter: RecommendedFilterType? = nil,
        isWideFieldCandidate: Bool? = nil,
        planetKey: String? = nil,
        notes: String = "",
        precomputedEquatorialVector: SkyVector3? = nil
    ) {
        self.id = id
        self.catalogID = catalogID
        self.alternateIDs = alternateIDs
        self.name = name
        self.constellation = constellation
        self.category = category
        let resolvedType = openNGCType ?? Self.defaultOpenNGCType(for: category)
        self.openNGCType = resolvedType
        self.rightAscensionHours = rightAscensionHours
        self.declinationDegrees = declinationDegrees
        self.magnitude = magnitude
        self.surfaceBrightnessB = surfaceBrightnessB
        self.widthArcmin = widthArcmin
        self.heightArcmin = heightArcmin
        self.positionAngleDeg = positionAngleDeg
        self.planetKey = planetKey
        self.isWideFieldCandidate = isWideFieldCandidate ?? (widthArcmin >= 45.0)
        self.recommendedFilter = recommendedFilter ?? Self.defaultFilter(forOpenNGCType: resolvedType, category: category)
        self.notes = notes.isEmpty ? Self.defaultNotes(catalogID: catalogID, openNGCType: resolvedType, constellation: constellation) : notes
        self.equatorialVector = precomputedEquatorialVector
            ?? SkyProjection.equatorialUnitVector(raHours: rightAscensionHours, decDeg: declinationDegrees)
    }

    init(from decoder: Decoder) throws {
        if let compact = try? decoder.container(keyedBy: CompactKeys.self),
           compact.contains(.cat),
           compact.contains(.ra) {
            let id = try compact.decode(String.self, forKey: .id)
            let cat = try compact.decode(String.self, forKey: .cat)
            let alt = try compact.decodeIfPresent(String.self, forKey: .alt)
            let name = try compact.decode(String.self, forKey: .name)
            let con = try compact.decodeIfPresent(String.self, forKey: .con) ?? ""
            let typeCode = try compact.decodeIfPresent(String.self, forKey: .t) ?? "Neb"
            let ra = try compact.decode(Double.self, forKey: .ra)
            let dec = try compact.decode(Double.self, forKey: .dec)
            let mag = try compact.decodeIfPresent(Double.self, forKey: .mag) ?? 12.0
            let sb = try compact.decodeIfPresent(Double.self, forKey: .sb)
                ?? compact.decodeIfPresent(Double.self, forKey: .surfBrB)
            let maj = try compact.decodeIfPresent(Double.self, forKey: .maj) ?? 4.0
            let minAx = try compact.decodeIfPresent(Double.self, forKey: .min) ?? maj
            let pa = try compact.decodeIfPresent(Double.self, forKey: .pa)
            let pk = try compact.decodeIfPresent(String.self, forKey: .pk)
            let notes = try compact.decodeIfPresent(String.self, forKey: .notes) ?? ""

            self.init(
                id: id,
                catalogID: cat,
                alternateIDs: alt,
                name: name,
                constellation: con,
                category: TargetCategory.fromOpenNGCType(typeCode),
                openNGCType: typeCode,
                rightAscensionHours: ra,
                declinationDegrees: dec,
                magnitude: mag,
                surfaceBrightnessB: sb,
                widthArcmin: maj,
                heightArcmin: minAx,
                positionAngleDeg: pa,
                planetKey: pk,
                notes: notes
            )
            return
        }

        let c = try decoder.container(keyedBy: LegacyKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        let catalogID = try c.decode(String.self, forKey: .catalogID)
        let name = try c.decode(String.self, forKey: .name)
        let constellation = try c.decode(String.self, forKey: .constellation)
        let category = try c.decode(TargetCategory.self, forKey: .category)
        let ra = try c.decode(Double.self, forKey: .rightAscensionHours)
        let dec = try c.decode(Double.self, forKey: .declinationDegrees)
        let mag = try c.decode(Double.self, forKey: .magnitude)
        let sb = try c.decodeIfPresent(Double.self, forKey: .surfaceBrightnessB)
        let width = try c.decode(Double.self, forKey: .widthArcmin)
        let height = try c.decode(Double.self, forKey: .heightArcmin)
        let filter = try c.decode(RecommendedFilterType.self, forKey: .recommendedFilter)
        let wide = try c.decode(Bool.self, forKey: .isWideFieldCandidate)
        let pk = try c.decodeIfPresent(String.self, forKey: .planetKey)
        let notes = try c.decode(String.self, forKey: .notes)

        self.init(
            id: id,
            catalogID: catalogID,
            name: name,
            constellation: constellation,
            category: category,
            rightAscensionHours: ra,
            declinationDegrees: dec,
            magnitude: mag,
            surfaceBrightnessB: sb,
            widthArcmin: width,
            heightArcmin: height,
            recommendedFilter: filter,
            isWideFieldCandidate: wide,
            planetKey: pk,
            notes: notes
        )
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CompactKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(catalogID, forKey: .cat)
        try c.encodeIfPresent(alternateIDs, forKey: .alt)
        try c.encode(name, forKey: .name)
        try c.encode(constellation, forKey: .con)
        try c.encode(openNGCType, forKey: .t)
        try c.encode(rightAscensionHours, forKey: .ra)
        try c.encode(declinationDegrees, forKey: .dec)
        try c.encode(magnitude, forKey: .mag)
        try c.encodeIfPresent(surfaceBrightnessB, forKey: .sb)
        try c.encode(widthArcmin, forKey: .maj)
        try c.encode(heightArcmin, forKey: .min)
        try c.encodeIfPresent(positionAngleDeg, forKey: .pa)
        try c.encodeIfPresent(planetKey, forKey: .pk)
        if !notes.isEmpty { try c.encode(notes, forKey: .notes) }
    }

    /// Canonical normalized OpenNGC identifier used to link targets with Session Log entries and Goals
    /// (e.g., `"M42"`, `"NGC 7000"`, `"IC 1805"`).
    var canonicalTargetID: String {
        TargetCanonicalizer.normalizeCatalogCode(catalogID)
    }

    /// True for emission, HII, planetary nebulae, supernova remnants, and cluster+emission complexes
    /// that respond strongly to Dual-Band Ha/OIII narrowband filtration.
    var isEmissionNarrowbandTarget: Bool {
        switch openNGCType {
        case "HII", "EmN", "PN", "SNR", "Neb", "Cl+N", "OCl+N":
            return true
        case "RfN", "DrkN":
            return false
        default:
            return category == .planetaryNebula
        }
    }

    var isMessier: Bool {
        catalogID.hasPrefix("M") && catalogID.dropFirst().allSatisfy(\.isNumber)
    }

    var isCaldwell: Bool {
        if catalogID.hasPrefix("C") && catalogID.dropFirst().allSatisfy(\.isNumber) { return true }
        guard let alt = alternateIDs else { return false }
        return alt.split(separator: ",").contains { part in
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            return trimmed.hasPrefix("C") && trimmed.dropFirst().allSatisfy(\.isNumber)
        }
    }

    var isShowcaseTarget: Bool {
        planetKey != nil || isMessier || isCaldwell || magnitude <= 9.6 || widthArcmin >= 20.0
    }

    var openNGCTypeDescription: String {
        switch openNGCType {
        case "G": "Galaxy"
        case "GPair": "Galaxy Pair"
        case "GTrpl": "Galaxy Triplet"
        case "GGroup": "Galaxy Group"
        case "HII": "H-II Emission Nebula"
        case "EmN": "Emission Nebula"
        case "RfN": "Reflection Nebula"
        case "DrkN": "Dark Nebula"
        case "PN": "Planetary Nebula"
        case "SNR": "Supernova Remnant"
        case "OCl": "Open Cluster"
        case "GCl": "Globular Cluster"
        case "Cl+N", "OCl+N": "Cluster + Nebula"
        case "*Ass", "*Grp": "Star Association"
        case "Pln": "Solar System Planet"
        case "MW": "Milky Way Region"
        default: category.rawValue
        }
    }

    var coordinate: EquatorialCoordinate {
        EquatorialCoordinate(
            rightAscensionHours: rightAscensionHours,
            declinationDegrees: declinationDegrees
        )
    }

    private static func defaultOpenNGCType(for category: TargetCategory) -> String {
        switch category {
        case .galaxy: "G"
        case .nebula: "HII"
        case .planetaryNebula: "PN"
        case .cluster: "OCl"
        case .milkyWay: "MW"
        case .planet: "Pln"
        }
    }

    private static func defaultFilter(forOpenNGCType type: String, category: TargetCategory) -> RecommendedFilterType {
        switch type {
        case "HII", "EmN", "PN", "SNR", "Cl+N", "OCl+N": return .dualBand
        case "Neb": return .broadbandOrDual
        default:
            return category == .planetaryNebula ? .dualBand : .uvIrCut
        }
    }

    private static func defaultNotes(catalogID: String, openNGCType: String, constellation: String) -> String {
        let conText = constellation.isEmpty ? "" : " in \(constellation)"
        switch openNGCType {
        case "G", "GPair", "GTrpl", "GGroup":
            return "\(catalogID) broadband galaxy target\(conText). Shoot UV/IR-Cut under moonless astronomical darkness."
        case "HII", "EmN", "SNR", "Neb", "Cl+N":
            return "\(catalogID) emission nebula\(conText). Dual-Band Ha/OIII filter boosts H-alpha & O-III contrast."
        case "PN":
            return "\(catalogID) planetary nebula\(conText). High surface brightness core responds strongly to Dual-Band Ha/OIII."
        case "RfN", "DrkN":
            return "\(catalogID) dust/reflection nebula\(conText). Capture broadband UV/IR-Cut under dark, transparent skies."
        case "OCl", "GCl":
            return "\(catalogID) star cluster\(conText). Short broadband UV/IR-Cut subs preserve crisp star colors."
        default:
            return "\(catalogID) deep-sky catalog object\(conText) (OpenNGC)."
        }
    }

    static func == (lhs: CelestialTarget, rhs: CelestialTarget) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

nonisolated struct TargetNightReport: Identifiable, Equatable, Sendable {
    var id: String { target.id }
    let target: CelestialTarget
    /// Resolved coordinate for `referenceDate` (matters for planets).
    let resolvedCoordinate: EquatorialCoordinate
    let resolvedWidthArcmin: Double
    let resolvedHeightArcmin: Double
    let currentPosition: HorizontalCoordinate
    let peakAltitude: Double
    let transitTime: Date?
    /// Pre-formatted 12-hour AM/PM transit time string to avoid DateFormatter calls inside scrolling row bodies.
    let formattedTransitTime: String?
    let hoursAbove30Degrees: Double
    let moonSeparationDegrees: Double
    let score: Int
    let framingFit: FramingFit
    /// Ratio of target major axis to the active rig's horizontal/longest FOV dimension.
    let framingCoverageRatio: Double
    let altitudeSamples: [AltitudeSample]
    /// Auto-recommended filter factoring in OpenNGC type + tonight's Moon illumination & separation.
    let filterRecommendation: FilterRecommendation

    var isVisibleTonight: Bool {
        peakAltitude >= 15
    }

    var isMoonSafe: Bool {
        moonSeparationDegrees >= 45
    }

    var formattedSize: String {
        if resolvedWidthArcmin < 1.5 {
            return String(format: "%.0f″", resolvedWidthArcmin * 60.0)
        }
        if abs(resolvedWidthArcmin - resolvedHeightArcmin) < 0.5 {
            return String(format: "%.0f′", resolvedWidthArcmin)
        }
        return String(format: "%.0f′ × %.0f′", resolvedWidthArcmin, resolvedHeightArcmin)
    }
}
