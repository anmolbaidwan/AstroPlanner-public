import Foundation

/// Normalizes astronomical target identifiers across Messier, Caldwell, NGC, IC, Sh2, and custom free-text names
/// so logged imaging sessions link reliably to OpenNGC catalog targets regardless of formatting or aliases.
nonisolated enum TargetCanonicalizer {
    /// Normalizes a catalog code such as `"M 042"`, `"NGC0869"`, `"IC0434"`, `"C 20"` into canonical OpenNGC form:
    /// `"M42"`, `"NGC 869"`, `"IC 434"`, `"C20"`.
    static func normalizeCatalogCode(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let upper = trimmed.uppercased()
        let collapsed = upper.split(whereSeparator: \.isWhitespace).joined(separator: " ")

        // Compact prefixes (no space between prefix and number): M42, C20, B33
        if let match = matchPrefixNumber(in: collapsed, prefixes: ["M", "C", "B"], joiner: "") {
            return match
        }

        // Hyphenated prefixes: SH2-155
        if let match = matchSharpless(in: collapsed) {
            return match
        }

        // Space-separated catalog prefixes: NGC 7000, IC 1805, LDN 1251, LBN 438, MEL 15, CR 399, ARP 273, UGC 10214, PGC 54559, ABELL 39
        if let match = matchPrefixNumber(
            in: collapsed,
            prefixes: ["NGC", "IC", "LDN", "LBN", "MEL", "CR", "ARP", "UGC", "PGC", "ABELL"],
            joiner: " "
        ) {
            return match
        }

        return collapsed
    }

    /// Attempts to extract and normalize a known catalog code from a free-text title like
    /// `"M42 Orion Nebula"`, `"North America (NGC 7000)"`, or `"NGC0869 Double Cluster"`.
    static func extractCatalogCode(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let upper = trimmed.uppercased()
        let patterns: [(pattern: String, normalize: (String) -> String)] = [
            (#"\b(NGC|IC|LDN|LBN|MEL|CR|ARP|UGC|PGC|ABELL)\s*0*([1-9]\d{0,5}[A-Z]?)\b"#, { normalizeCatalogCode($0) }),
            (#"\bSH2[-\s]*0*([1-9]\d{0,3})\b"#, { normalizeCatalogCode($0) }),
            (#"\b([MCB])\s*0*([1-9]\d{0,3})\b"#, { normalizeCatalogCode($0) })
        ]

        let range = NSRange(upper.startIndex..<upper.endIndex, in: upper)
        for (pattern, normalizer) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            if let hit = regex.firstMatch(in: upper, range: range),
               let swiftRange = Range(hit.range, in: upper) {
                let candidate = String(upper[swiftRange])
                let normalized = normalizer(candidate)
                if !normalized.isEmpty {
                    return normalized
                }
            }
        }
        return nil
    }

    /// Produces a deterministic lowercase slug for custom free-text targets (e.g. `"Comet Tsuchinshan"` -> `"comet-tsuchinshan"`).
    static func slug(from raw: String) -> String {
        let lowered = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lowered.isEmpty else { return "custom-target" }

        var output = ""
        output.reserveCapacity(lowered.count)
        var lastWasDash = false

        for scalar in lowered.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                output.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if !lastWasDash && !output.isEmpty {
                output.append("-")
                lastWasDash = true
            }
        }
        while output.last == "-" {
            output.removeLast()
        }
        return output.isEmpty ? "custom-target" : output
    }

    /// Resolves a target's canonical ID using an optional OpenNGC alias lookup dictionary
    /// (mapping normalized catalog codes, alternate IDs, and lowercased common names -> primary canonical ID).
    static func canonicalID(
        catalogID: String?,
        name: String,
        aliasLookup: [String: String]? = nil
    ) -> String {
        let trimmedCat = catalogID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Direct normalized catalogID lookup
        if !trimmedCat.isEmpty {
            let normalizedCat = normalizeCatalogCode(trimmedCat)
            if let mapped = aliasLookup?[normalizedCat] {
                return mapped
            }
            if let compactMapped = aliasLookup?[normalizedCat.lowercased()] {
                return compactMapped
            }
            if aliasLookup == nil {
                return normalizedCat
            }
            // Also check if an embedded catalog code inside catalogID resolves via alias table
            if let extracted = extractCatalogCode(from: trimmedCat),
               let mapped = aliasLookup?[extracted] {
                return mapped
            }
        }

        // 2. Embedded catalog code inside free-text targetName (e.g. "NGC 1976 Orion Nebula" -> "M42")
        if let extracted = extractCatalogCode(from: trimmedName) {
            if let mapped = aliasLookup?[extracted] {
                return mapped
            }
            if trimmedCat.isEmpty {
                return extracted
            }
        }

        // 3. Exact common-name match in catalog alias table (e.g. "Orion Nebula" -> "M42")
        let loweredName = trimmedName.lowercased()
        if !loweredName.isEmpty, let mapped = aliasLookup?[loweredName] {
            return mapped
        }

        // 4. Fallback: normalized catalogID if supplied, else deterministic lowercase slug
        if !trimmedCat.isEmpty {
            return normalizeCatalogCode(trimmedCat)
        }
        return slug(from: trimmedName)
    }

    // MARK: - Private Parsing Helpers

    private static func matchSharpless(in upper: String) -> String? {
        guard upper.hasPrefix("SH2") else { return nil }
        var rest = upper.dropFirst(3)
        while rest.first == " " || rest.first == "-" {
            rest = rest.dropFirst()
        }
        guard !rest.isEmpty, rest.allSatisfy(\.isNumber) else { return nil }
        let stripped = stripLeadingZeros(String(rest))
        return "SH2-\(stripped)"
    }

    private static func matchPrefixNumber(
        in upper: String,
        prefixes: [String],
        joiner: String
    ) -> String? {
        for prefix in prefixes {
            guard upper.hasPrefix(prefix) else { continue }
            var rest = upper.dropFirst(prefix.count)
            // Must be followed by space, hyphen, or digit (so "MARS" doesn't match "M")
            if let first = rest.first, first == " " || first == "-" {
                rest = rest.drop(while: { $0 == " " || $0 == "-" })
            }
            guard let firstDigit = rest.first, firstDigit.isNumber else { continue }

            let digits = rest.prefix(while: \.isNumber)
            let suffix = rest.dropFirst(digits.count)
            // Allow at most a single trailing letter component (e.g. "NGC 6992" or "IC 1805A")
            if suffix.isEmpty || (suffix.count == 1 && suffix.first?.isLetter == true) {
                let strippedDigits = stripLeadingZeros(String(digits))
                return "\(prefix)\(joiner)\(strippedDigits)\(suffix)"
            }
        }
        return nil
    }

    private static func stripLeadingZeros(_ digits: String) -> String {
        let dropped = digits.drop(while: { $0 == "0" })
        return dropped.isEmpty ? "0" : String(dropped)
    }
}

// MARK: - Estimated Recommended Integration Time

nonisolated struct IntegrationRecommendation: Equatable, Sendable {
    /// Recommended integration goal snapped to clean steps (15m ... 1200m).
    let recommendedMinutes: Int
    /// True when the raw estimate reached or exceeded 20 hours (displayed as `20h+`).
    let isTwentyPlus: Bool
    /// Estimated mean surface brightness in mag/arcsec² when angular dimensions are available.
    let estimatedSurfaceBrightness: Double?
    /// True when a gentler Dual-Band Ha/OIII Bortle multiplier was applied.
    let usesDualBandAdjustment: Bool
    /// Compact one-line explanation (e.g., `"Est. for Bortle 5 · f/5.2 · Emission Nebula"`).
    let reasonLine: String

    /// Compact duration readout (e.g. `"3h"`, `"1h 30m"`, `"20h+"`).
    var shortDurationLabel: String {
        if isTwentyPlus {
            return "20h+"
        }
        return IntegrationRecommender.formatDuration(minutes: Double(recommendedMinutes))
    }
}

/// Estimates recommended total integration time for any deep-sky target based on:
/// 1. Target class & surface brightness (`surf_br_B` if available, else `m + 2.5 * log10(2827.4 * major * minor)`).
/// 2. Active observing site's Bortle class (with gentler scaling for Dual-Band Ha/OIII when available on the rig).
/// 3. Active imaging rig's focal ratio AND aperture relative to the 50mm f/5.2 baseline, clamped cleanly.
nonisolated enum IntegrationRecommender {
    /// Baseline focal ratio (Seestar S50 Pro: 260mm / 50mm = f/5.2).
    static let referenceFocalRatio: Double = 5.2
    /// Baseline aperture diameter in millimeters (50mm reference).
    static let referenceApertureMm: Double = 50.0

    /// Clean user-friendly step ladder (15m, 30m, 1h, 1.5h, 2h, 3h, 4h, 6h, 8h, 10h, 12h, 16h, 20h+).
    static let cleanStepMinutes: [Int] = [
        15, 30, 60, 90, 120, 180, 240, 360, 480, 600, 720, 960, 1200
    ]

    /// Broadband skyglow multiplier by Bortle class (index 0 = Bortle 1 ... index 8 = Bortle 9), anchored at Bortle 4 = 1.0×.
    private static let broadbandBortleMultipliers: [Double] = [
        0.55, 0.68, 0.82, 1.00, 1.30, 1.70, 2.25, 2.95, 3.70
    ]

    /// Gentler Dual-Band Ha/OIII multiplier by Bortle class for emission / planetary nebulae.
    private static let dualBandBortleMultipliers: [Double] = [
        0.75, 0.82, 0.90, 1.00, 1.12, 1.28, 1.48, 1.72, 2.00
    ]

    /// Computes estimated mean surface brightness (mag/arcsec²) from explicit `surfaceBrightnessB` if present,
    /// or `m + 2.5 * log10(2827.4 * majorArcmin * minorArcmin)` when angular dimensions exist.
    static func estimateSurfaceBrightness(for target: CelestialTarget) -> Double? {
        if let explicit = target.surfaceBrightnessB, explicit > 5.0 && explicit < 35.0 {
            return explicit
        }
        guard target.category != .planet,
              target.planetKey == nil,
              target.widthArcmin > 0.0,
              target.heightArcmin > 0.0 else {
            return nil
        }
        let major = max(0.05, target.widthArcmin)
        let minor = max(0.05, target.heightArcmin)
        let areaArcsecSquared = 2827.4 * major * minor
        guard areaArcsecSquared > 0 else { return nil }
        return target.magnitude + 2.5 * log10(areaArcsecSquared)
    }

    static func recommend(
        for target: CelestialTarget,
        bortleClass: Int,
        rig: RigProfile,
        filterChoice: FilterRecommendation.Choice? = nil
    ) -> IntegrationRecommendation {
        let clampedBortle = max(1, min(9, bortleClass))
        let effectiveFocalRatio = resolvedFocalRatio(for: rig)
        let isWideMode = rig.supportsDualMode && rig.activeOpticsMode == .wideAngle
        let opticsString = isWideMode
            ? String(format: "Wide f/%.1f", effectiveFocalRatio)
            : String(format: "%.0fmm f/%.1f", rig.apertureMm, effectiveFocalRatio)

        // Planets use short lucky-imaging video stacks rather than multi-hour DSO integration.
        if target.category == .planet || target.planetKey != nil {
            return IntegrationRecommendation(
                recommendedMinutes: 15,
                isTwentyPlus: false,
                estimatedSurfaceBrightness: nil,
                usesDualBandAdjustment: false,
                reasonLine: "Est. for Bortle \(clampedBortle) · \(opticsString) · Planetary Video Stack"
            )
        }

        let sb = estimateSurfaceBrightness(for: target)
        let baseMinutes = baselineMinutesAtBortle4F52(for: target, surfaceBrightness: sb)

        // Gentler Bortle scaling when shooting Dual-Band Ha/OIII on emission/planetary nebulae,
        // honoring the active rig's actual filter inventory when no explicit choice override is passed.
        let usesDualBand: Bool = {
            guard target.isEmissionNarrowbandTarget else { return false }
            if let filterChoice {
                return filterChoice == .dualBand
            }
            if !rig.builtInFilters.isEmpty && !rig.hasNarrowbandFilter {
                return false
            }
            return target.recommendedFilter != .uvIrCut
        }()

        let bortleMultiplier = usesDualBand
            ? dualBandBortleMultipliers[clampedBortle - 1]
            : broadbandBortleMultipliers[clampedBortle - 1]

        // Focal-ratio irradiance scales with (N / 5.2)^2, sensibly clamped to [0.35, 3.0].
        let rawFocalScale = pow(effectiveFocalRatio / referenceFocalRatio, 2.0)
        let focalScale = min(3.0, max(0.35, rawFocalScale))

        // Aperture light-gathering adjustment (anchored at 50mm = 1.0x): larger apertures reach target
        // SNR on fine detail & clusters faster at the same f-ratio; clamped gently to [0.65, 1.35].
        let apertureScale: Double = {
            guard !isWideMode, rig.apertureMm > 0 else { return 1.0 }
            let clampedAp = max(20.0, min(400.0, rig.apertureMm))
            return min(1.35, max(0.65, pow(referenceApertureMm / clampedAp, 0.35)))
        }()

        let rawMinutes = baseMinutes * bortleMultiplier * focalScale * apertureScale
        let (snapped, isTwentyPlus) = snapToCleanStep(rawMinutes: rawMinutes)

        let typeLabel = shortObjectClassLabel(for: target)
        let filterSuffix = usesDualBand ? " (Dual-Band)" : ""
        let reason = "Est. for Bortle \(clampedBortle) · \(opticsString) · \(typeLabel)\(filterSuffix)"

        return IntegrationRecommendation(
            recommendedMinutes: snapped,
            isTwentyPlus: isTwentyPlus,
            estimatedSurfaceBrightness: sb,
            usesDualBandAdjustment: usesDualBand,
            reasonLine: reason
        )
    }

    // MARK: - Formatting Helpers

    /// Formats a minute count cleanly (e.g. `"2h 15m"`, `"4h"`, `"45m"`, `"0m"`).
    static func formatDuration(minutes: Double) -> String {
        let totalMins = max(0, Int(minutes.rounded()))
        let hours = totalMins / 60
        let mins = totalMins % 60
        if hours > 0 && mins > 0 {
            return "\(hours)h \(mins)m"
        } else if hours > 0 {
            return "\(hours)h"
        } else {
            return "\(mins)m"
        }
    }

    /// Formats a minute count for aligned monospaced progress pairs (e.g. `"1h 30m"`, `"4h 00m"`, `"45m"`).
    static func formatProgressDuration(minutes: Double) -> String {
        let totalMins = max(0, Int(minutes.rounded()))
        let hours = totalMins / 60
        let mins = totalMins % 60
        if hours > 0 {
            return String(format: "%dh %02dm", hours, mins)
        }
        return "\(mins)m"
    }

    // MARK: - Private Calibration

    private static func resolvedFocalRatio(for rig: RigProfile) -> Double {
        if rig.supportsDualMode && rig.activeOpticsMode == .wideAngle {
            return 2.8
        }
        let ratio = rig.focalRatio
        if ratio > 0.8 && ratio < 25.0 {
            return ratio
        }
        return referenceFocalRatio
    }

    private static func baselineMinutesAtBortle4F52(
        for target: CelestialTarget,
        surfaceBrightness sb: Double?
    ) -> Double {
        let type = target.openNGCType
        let mag = target.magnitude

        switch type {
        case "OCl", "GCl", "*Ass", "*Grp":
            if mag <= 5.5 { return 30 }
            if mag <= 7.5 { return 45 }
            if mag <= 9.5 { return 60 }
            return 90

        case "PN":
            if let sb {
                if sb <= 19.5 { return 60 }
                if sb <= 21.5 { return 120 }
                if sb <= 23.0 { return 180 }
                return 240
            }
            return mag <= 9.5 ? 90 : 150

        case "HII", "EmN", "SNR", "Neb", "Cl+N", "OCl+N":
            if mag <= 4.5 { return 60 } // e.g. M42 Orion Nebula core
            if let sb {
                if sb <= 20.5 { return 90 }
                if sb <= 21.8 { return 150 }
                if sb <= 23.0 { return 210 }
                if sb <= 24.2 { return 300 }
                return 420
            }
            return 180

        case "RfN", "DrkN":
            if let sb {
                if sb <= 21.2 { return 180 }
                if sb <= 22.8 { return 270 }
                if sb <= 24.0 { return 360 }
                return 480
            }
            return 270

        case "G", "GPair", "GTrpl", "GGroup":
            if mag <= 6.5 { return 120 } // e.g. M31 Andromeda
            if let sb {
                if sb <= 21.5 { return 120 }
                if sb <= 22.6 { return 180 }
                if sb <= 23.6 { return 270 }
                if sb <= 24.5 { return 360 }
                return 480
            }
            return 210

        case "MW":
            return 120

        default:
            switch target.category {
            case .cluster: return 60
            case .planetaryNebula: return 120
            case .nebula: return 180
            case .galaxy: return 210
            case .milkyWay: return 120
            case .planet: return 15
            }
        }
    }

    private static func snapToCleanStep(rawMinutes: Double) -> (minutes: Int, isTwentyPlus: Bool) {
        if rawMinutes >= 1200 {
            return (1200, true)
        }
        if rawMinutes <= Double(cleanStepMinutes[0]) {
            return (cleanStepMinutes[0], false)
        }

        // Geometric midpoint snapping across exponential step intervals.
        for i in 0..<(cleanStepMinutes.count - 1) {
            let low = Double(cleanStepMinutes[i])
            let high = Double(cleanStepMinutes[i + 1])
            if rawMinutes >= low && rawMinutes <= high {
                let midpoint = sqrt(low * high)
                return (rawMinutes < midpoint ? cleanStepMinutes[i] : cleanStepMinutes[i + 1], false)
            }
        }
        return (1200, false)
    }

    private static func shortObjectClassLabel(for target: CelestialTarget) -> String {
        switch target.openNGCType {
        case "G", "GPair", "GTrpl", "GGroup": return "Galaxy"
        case "HII", "EmN", "Neb", "Cl+N", "OCl+N": return "Emission Nebula"
        case "SNR": return "Supernova Remnant"
        case "RfN": return "Reflection Nebula"
        case "DrkN": return "Dark Nebula"
        case "PN": return "Planetary Nebula"
        case "GCl": return "Globular Cluster"
        case "OCl", "*Ass", "*Grp": return "Open Cluster"
        case "MW": return "Milky Way"
        default: return target.category.rawValue
        }
    }
}
