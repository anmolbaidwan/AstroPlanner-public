import SwiftUI
import WidgetKit

// MARK: - Shared App Group Snapshot Model (matches AstroWidgetSnapshot in main app)

struct WidgetTonightPayload: Codable, Sendable {
    let generatedAt: Date
    let locationName: String
    let score: Int
    let tierRaw: String
    let moonPhaseName: String
    let moonIlluminationPercent: Int
    let darknessWindowLabel: String
    let bestWindowLabel: String?
    let usesNauticalFallback: Bool
    let kpIndex: Double?
    let cloudCoverPercent: Int?
    let astroNightEndUTC: Date?
    let nightLabel: String?

    init(
        generatedAt: Date,
        locationName: String,
        score: Int,
        tierRaw: String,
        moonPhaseName: String,
        moonIlluminationPercent: Int,
        darknessWindowLabel: String,
        bestWindowLabel: String?,
        usesNauticalFallback: Bool,
        kpIndex: Double?,
        cloudCoverPercent: Int?,
        astroNightEndUTC: Date? = nil,
        nightLabel: String? = nil
    ) {
        self.generatedAt = generatedAt
        self.locationName = locationName
        self.score = score
        self.tierRaw = tierRaw
        self.moonPhaseName = moonPhaseName
        self.moonIlluminationPercent = moonIlluminationPercent
        self.darknessWindowLabel = darknessWindowLabel
        self.bestWindowLabel = bestWindowLabel
        self.usesNauticalFallback = usesNauticalFallback
        self.kpIndex = kpIndex
        self.cloudCoverPercent = cloudCoverPercent
        self.astroNightEndUTC = astroNightEndUTC
        self.nightLabel = nightLabel
    }

    enum CodingKeys: String, CodingKey {
        case generatedAt, locationName, score, tierRaw, moonPhaseName,
             moonIlluminationPercent, darknessWindowLabel, bestWindowLabel,
             usesNauticalFallback, kpIndex, cloudCoverPercent,
             astroNightEndUTC, nightLabel
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.generatedAt = try c.decode(Date.self, forKey: .generatedAt)
        self.locationName = try c.decode(String.self, forKey: .locationName)
        self.score = try c.decode(Int.self, forKey: .score)
        self.tierRaw = try c.decode(String.self, forKey: .tierRaw)
        self.moonPhaseName = try c.decode(String.self, forKey: .moonPhaseName)
        self.moonIlluminationPercent = try c.decode(Int.self, forKey: .moonIlluminationPercent)
        self.darknessWindowLabel = try c.decode(String.self, forKey: .darknessWindowLabel)
        self.bestWindowLabel = try c.decodeIfPresent(String.self, forKey: .bestWindowLabel)
        self.usesNauticalFallback = try c.decode(Bool.self, forKey: .usesNauticalFallback)
        self.kpIndex = try c.decodeIfPresent(Double.self, forKey: .kpIndex)
        self.cloudCoverPercent = try c.decodeIfPresent(Int.self, forKey: .cloudCoverPercent)
        self.astroNightEndUTC = try c.decodeIfPresent(Date.self, forKey: .astroNightEndUTC)
        self.nightLabel = try c.decodeIfPresent(String.self, forKey: .nightLabel)
    }

    static var placeholder: WidgetTonightPayload {
        WidgetTonightPayload(
            generatedAt: Date(),
            locationName: "Flagstaff, AZ",
            score: 86,
            tierRaw: "Excellent",
            moonPhaseName: "Waxing Crescent",
            moonIlluminationPercent: 18,
            darknessWindowLabel: "8:45 PM – 5:12 AM",
            bestWindowLabel: "10:00 PM – 2:30 AM",
            usesNauticalFallback: false,
            kpIndex: 3.1,
            cloudCoverPercent: 9,
            astroNightEndUTC: nil,
            nightLabel: nil
        )
    }

    var shortLocation: String {
        if let comma = locationName.firstIndex(of: ",") {
            return String(locationName[..<comma])
        }
        return locationName
    }

    var moonSymbol: String {
        switch moonIlluminationPercent {
        case 0...5: return "moonphase.new.moon"
        case 6...38: return "moonphase.waxing.crescent"
        case 39...62: return "moonphase.first.quarter"
        case 63...94: return "moonphase.waxing.gibbous"
        default: return "moonphase.full.moon"
        }
    }

    /// Unified 5-tier SkyConditionTier color scale:
    /// Terrible (#EF4444), Poor (#F97316), Average (#EAB308), Good (#86EFAC), Excellent (#16A34A).
    var tierColor: Color {
        switch score {
        case 80...100: return Color(red: 0.086, green: 0.639, blue: 0.290) // #16A34A Full Green
        case 60...79:  return Color(red: 0.525, green: 0.937, blue: 0.675) // #86EFAC Light Green
        case 40...59:  return Color(red: 0.918, green: 0.702, blue: 0.031) // #EAB308 Yellow
        case 20...39:  return Color(red: 0.976, green: 0.451, blue: 0.086) // #F97316 Orange
        default:       return Color(red: 0.937, green: 0.267, blue: 0.267) // #EF4444 Red
        }
    }

    /// High-contrast pill label foreground for solid tier badges.
    var tierBadgeForeground: Color {
        switch score {
        case 80...100: return .white
        case 60...79:  return Color(red: 0.020, green: 0.145, blue: 0.075)
        case 20...59:  return Color(red: 0.027, green: 0.039, blue: 0.063)
        default:       return .white
        }
    }
}

private enum WidgetStoreReader {
    static let appGroupID = "group.anmol.AstroPlanner"
    static let snapshotKey = "AstroPlanner.widgetSnapshot.v1"

    static func loadPayload() -> WidgetTonightPayload {
        if let shared = UserDefaults(suiteName: appGroupID),
           let data = shared.data(forKey: snapshotKey),
           let decoded = try? JSONDecoder().decode(WidgetTonightPayload.self, from: data) {
            return decoded
        }
        if let data = UserDefaults.standard.data(forKey: snapshotKey),
           let decoded = try? JSONDecoder().decode(WidgetTonightPayload.self, from: data) {
            return decoded
        }
        return .placeholder
    }
}

// MARK: - Timeline Provider

struct AstroWidgetEntry: TimelineEntry {
    let date: Date
    let payload: WidgetTonightPayload
}

struct AstroWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> AstroWidgetEntry {
        AstroWidgetEntry(date: Date(), payload: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (AstroWidgetEntry) -> Void) {
        let payload = context.isPreview ? .placeholder : WidgetStoreReader.loadPayload()
        completion(AstroWidgetEntry(date: Date(), payload: payload))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AstroWidgetEntry>) -> Void) {
        let now = Date()
        let payload = WidgetStoreReader.loadPayload()
        let entry = AstroWidgetEntry(date: now, payload: payload)
        let defaultRefresh = Calendar.current.date(byAdding: .minute, value: 30, to: now)
            ?? now.addingTimeInterval(1800)
        let nextRefresh: Date
        if let nightEnd = payload.astroNightEndUTC, nightEnd > now {
            nextRefresh = min(defaultRefresh, nightEnd.addingTimeInterval(5))
        } else {
            nextRefresh = defaultRefresh
        }
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }
}

// MARK: - Widget Views (Home Screen + Lock Screen)

struct AstroPlannerWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: AstroWidgetEntry

    var body: some View {
        switch family {
        case .systemSmall:
            smallHomeView
        case .systemMedium:
            mediumHomeView
        case .accessoryCircular:
            circularLockView
        case .accessoryRectangular:
            rectangularLockView
        case .accessoryInline:
            inlineLockView
        default:
            smallHomeView
        }
    }

    private var obsidianBackground: some View {
        LinearGradient(
            colors: [
                Color(red: 0.027, green: 0.039, blue: 0.063), // #070A10 Obsidian Base
                Color(red: 0.055, green: 0.075, blue: 0.114)  // #0E131D Graphite Glass
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var smallHomeView: some View {
        let p = entry.payload
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "sparkles")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(p.tierColor)
                Text(p.shortLocation.uppercased())
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(Color(red: 0.580, green: 0.639, blue: 0.722))
                    .lineLimit(1)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(p.score)")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color(red: 0.961, green: 0.969, blue: 0.980))
                Text(p.tierRaw)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(p.tierColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            Spacer(minLength: 2)

            HStack(spacing: 5) {
                Image(systemName: p.moonSymbol)
                    .font(.caption2)
                    .foregroundStyle(Color(red: 0.961, green: 0.969, blue: 0.980).opacity(0.85))
                Text("\(p.moonIlluminationPercent)% Moon")
                    .font(.caption2.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(Color(red: 0.580, green: 0.639, blue: 0.722))
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(p.usesNauticalFallback ? "NAUTICAL DARK" : "ASTRO DARK")
                    .font(.system(size: 8, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(Color(red: 0.392, green: 0.455, blue: 0.545))
                Text(p.darknessWindowLabel)
                    .font(.system(size: 10.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color(red: 0.961, green: 0.969, blue: 0.980))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(for: .widget) {
            obsidianBackground
        }
    }

    private var mediumHomeView: some View {
        let p = entry.payload
        return HStack(spacing: 14) {
            // Left: Score & Rating Tier
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(p.tierColor)
                    Text(p.shortLocation.uppercased())
                        .font(.system(size: 9.5, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(Color(red: 0.580, green: 0.639, blue: 0.722))
                        .lineLimit(1)
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(p.score)")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color(red: 0.961, green: 0.969, blue: 0.980))
                    Text("/ 100")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color(red: 0.392, green: 0.455, blue: 0.545))
                }

                Text(p.tierRaw.uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.7)
                    .foregroundStyle(p.tierBadgeForeground)
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 3)
                    .background(p.tierColor, in: Capsule())

                Spacer(minLength: 0)

                HStack(spacing: 8) {
                    if let clouds = p.cloudCoverPercent {
                        Label("\(clouds)%", systemImage: "cloud")
                    }
                    if let kp = p.kpIndex {
                        Text(String(format: "Kp %.1f", kp))
                    }
                }
                .font(.caption2.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(Color(red: 0.580, green: 0.639, blue: 0.722))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Rectangle()
                .fill(.white.opacity(0.10))
                .frame(width: 0.5)
                .padding(.vertical, 4)

            // Right: Darkness Window, Best Window & Moon
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.usesNauticalFallback ? "NAUTICAL DARK (−12°)" : "ASTRONOMICAL DARK")
                        .font(.system(size: 8.5, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(Color(red: 0.392, green: 0.455, blue: 0.545))
                    Text(p.darknessWindowLabel)
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(Color(red: 0.961, green: 0.969, blue: 0.980))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                if let best = p.bestWindowLabel {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("BEST WINDOW")
                            .font(.system(size: 8.5, weight: .bold))
                            .tracking(0.6)
                            .foregroundStyle(Color(red: 0.420, green: 0.722, blue: 0.824))
                        Text(best)
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(Color(red: 0.961, green: 0.969, blue: 0.980))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }

                Spacer(minLength: 0)

                HStack(spacing: 6) {
                    Image(systemName: p.moonSymbol)
                        .font(.caption)
                        .foregroundStyle(Color(red: 0.961, green: 0.969, blue: 0.980).opacity(0.9))
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(p.moonIlluminationPercent)% Moon")
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(Color(red: 0.961, green: 0.969, blue: 0.980))
                        Text(p.moonPhaseName)
                            .font(.system(size: 9.5))
                            .foregroundStyle(Color(red: 0.580, green: 0.639, blue: 0.722))
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .containerBackground(for: .widget) {
            obsidianBackground
        }
    }

    private var circularLockView: some View {
        let p = entry.payload
        return Gauge(value: Double(max(0, min(100, p.score))), in: 0...100) {
            Image(systemName: "sparkles")
        } currentValueLabel: {
            Text("\(p.score)")
                .font(.system(.headline, design: .rounded).weight(.bold))
                .monospacedDigit()
        }
        .gaugeStyle(.accessoryCircular)
        .containerBackground(.clear, for: .widget)
    }

    private var rectangularLockView: some View {
        let p = entry.payload
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "sparkles")
                    .font(.caption2.weight(.bold))
                Text("\(p.tierRaw) · \(p.score)")
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
            }
            Text("Dark \(p.darknessWindowLabel)")
                .font(.caption2.weight(.medium))
                .monospacedDigit()
                .lineLimit(1)
            HStack(spacing: 4) {
                Image(systemName: p.moonSymbol)
                    .font(.caption2)
                Text("\(p.moonIlluminationPercent)% \(p.moonPhaseName)")
                    .font(.caption2)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(.clear, for: .widget)
    }

    private var inlineLockView: some View {
        let p = entry.payload
        return Text("★ \(p.tierRaw) \(p.score) · \(p.moonIlluminationPercent)% Moon · \(p.darknessWindowLabel)")
    }
}

// MARK: - Widget Configuration

struct AstroPlannerWidget: Widget {
    let kind: String = "AstroPlannerWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AstroWidgetProvider()) { entry in
            AstroPlannerWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Tonight's Sky")
        .description("Astrophotography rating, Moon phase, and 12-hour darkness window at a glance.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline
        ])
    }
}

#Preview(as: .systemSmall) {
    AstroPlannerWidget()
} timeline: {
    AstroWidgetEntry(date: .now, payload: .placeholder)
}

#Preview(as: .systemMedium) {
    AstroPlannerWidget()
} timeline: {
    AstroWidgetEntry(date: .now, payload: .placeholder)
}
