import SwiftUI

/// Unobtrusive Tonight Meteor Showers card displaying ONLY the single current shower
/// (or the next shower within 7 days of its peak once the previous shower has ended).
/// Hidden entirely when no shower is inside that visibility window.
struct MeteorShowerBannerView: View {
    let showers: [MeteorShower]
    let occurrences: [String: MeteorShowerOccurrence]
    let referenceDate: Date
    let timeZone: TimeZone
    let alertsEnabled: Bool
    let nightVision: Bool
    let onToggleAlerts: () -> Void
    let onOpenCalendar: () -> Void

    private var siteCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return cal
    }

    var body: some View {
        if let shower = showers.first {
            showerBannerRow(shower, showAlertToggle: true)
                .instrumentCard(nightVision: nightVision, cornerRadius: 14)
        }
    }

    private func showerBannerRow(_ shower: MeteorShower, showAlertToggle: Bool) -> some View {
        let cal = siteCalendar
        let occurrence = occurrences[shower.id] ?? shower.relevantOccurrence(at: referenceDate, calendar: cal)
        let peakStatus = occurrence.peakStatus(at: referenceDate, calendar: cal)
        let statusLabel = peakStatus.label(timeZone: timeZone)
        let activeRange = occurrence.activeRangeLabel(timeZone: timeZone)
        let isPeakingTonight: Bool = {
            if case .tonight = peakStatus { return true }
            return false
        }()

        let subtitleParts: [String] = {
            var parts = [activeRange]
            if let daysAway = peakStatus.daysAwayIfUpcoming, daysAway > 0 {
                parts.append("In \(daysAway)d")
            }
            parts.append("ZHR ~\(shower.zhr)/hr")
            parts.append(shower.constellation)
            return parts
        }()

        return HStack(spacing: 12) {
            Button(action: onOpenCalendar) {
                HStack(spacing: 10) {
                    Image(systemName: "sparkle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(
                            isPeakingTonight
                                ? AstroTheme.accent(nightVision: nightVision)
                                : AstroTheme.secondaryAccent(nightVision: nightVision)
                        )

                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 6) {
                            Text(shower.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AstroTheme.primaryText(nightVision: nightVision))
                                .lineLimit(1)

                            Text(statusLabel)
                                .font(.system(size: 9.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(
                                    isPeakingTonight
                                        ? AstroTheme.accent(nightVision: nightVision)
                                        : AstroTheme.secondaryText(nightVision: nightVision)
                                )
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(
                                    nightVision ? Color.black : AstroTheme.subtleSurface(nightVision: false),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule()
                                        .stroke(
                                            AstroTheme.hairline(nightVision: nightVision),
                                            lineWidth: 0.5
                                        )
                                )
                        }

                        Text(subtitleParts.joined(separator: " · "))
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(AstroTheme.secondaryText(nightVision: nightVision))
                            .lineLimit(1)
                            .minimumScaleFactor(0.9)
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showAlertToggle {
                Button(action: onToggleAlerts) {
                    Image(systemName: alertsEnabled ? "bell.fill" : "bell")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(
                            alertsEnabled
                                ? AstroTheme.accent(nightVision: nightVision)
                                : AstroTheme.secondaryText(nightVision: nightVision)
                        )
                        .frame(width: 32, height: 32)
                        .background(
                            nightVision ? Color.black : Color.white.opacity(0.05),
                            in: Circle()
                        )
                        .overlay(
                            Circle()
                                .stroke(AstroTheme.hairline(nightVision: nightVision), lineWidth: 0.5)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(alertsEnabled ? "Disable meteor shower alerts" : "Enable meteor shower peak alerts")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

/// Clean sheet presenting all major annual meteor showers and the 24h-prior & day-of alert opt-in.
struct MeteorShowerCalendarSheet: View {
    @Bindable var viewModel: DashboardViewModel
    @Environment(\.dismiss) private var dismiss

    private var timeZone: TimeZone {
        viewModel.snapshot?.displayTimeZone ?? viewModel.activeLocation.localTimeZone
    }

    private var referenceDate: Date {
        viewModel.snapshot?.generatedAt ?? Date()
    }

    private var siteCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return cal
    }

    var body: some View {
        let nv = viewModel.nightVisionEnabled

        NavigationStack {
            ZStack {
                AstroCanvasBackground(nightVision: nv)

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        // Local Notification Opt-In Card
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle(isOn: Binding(
                                get: { viewModel.alertPreferences.meteorShowerAlerts },
                                set: { enabled in
                                    Task {
                                        await viewModel.updateAlertPreference { $0.meteorShowerAlerts = enabled }
                                    }
                                }
                            )) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Peak Night Alerts")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                                    Text("Local reminders 24h prior & peak evening at 6:00 PM")
                                        .font(.caption2)
                                        .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
                                }
                            }
                            .tint(AstroTheme.accent(nightVision: nv))

                            if let notice = viewModel.alertNotice {
                                Text(notice)
                                    .font(.caption2)
                                    .foregroundStyle(AstroTheme.warningColor(nightVision: nv))
                            }
                        }
                        .padding(14)
                        .instrumentCard(nightVision: nv)

                        // Annual Calendar List
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(viewModel.upcomingShowers.enumerated()), id: \.element.id) { idx, shower in
                                showerRow(shower, nightVision: nv)
                                if idx < viewModel.upcomingShowers.count - 1 {
                                    InstrumentDivider(nightVision: nv)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .instrumentCard(nightVision: nv)
                    }
                    .padding(16)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Meteor Showers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
                }
            }
            .toolbarBackground(AstroTheme.canvas(nightVision: nv), for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        }
    }

    private func showerRow(_ shower: MeteorShower, nightVision nv: Bool) -> some View {
        let cal = siteCalendar
        let tz = timeZone
        let ref = referenceDate
        let occ = viewModel.showerOccurrences[shower.id] ?? shower.relevantOccurrence(at: ref, calendar: cal)
        let peakStatus = occ.peakStatus(at: ref, calendar: cal)
        let statusLabel = peakStatus.label(timeZone: tz)
        let isHighlighted = occ.isVisibleInBanner(at: ref)
        let isPeakingTonight: Bool = {
            if case .tonight = peakStatus { return true }
            return false
        }()
        let bestTime = viewModel.showerBestViewingTimes[shower.id] ?? "—"

        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(shower.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))

                Text(statusLabel)
                    .font(.system(size: 9, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(
                        isPeakingTonight
                            ? AstroTheme.accent(nightVision: nv)
                            : (isHighlighted ? AstroTheme.primaryText(nightVision: nv) : AstroTheme.secondaryText(nightVision: nv))
                    )
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(
                        nv ? Color.black : AstroTheme.subtleSurface(nightVision: false),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule()
                            .stroke(AstroTheme.hairline(nightVision: nv), lineWidth: 0.5)
                    )

                Spacer()

                Text("ZHR \(shower.zhr)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(AstroTheme.primaryText(nightVision: nv))
            }

            HStack(spacing: 6) {
                Text(occ.activeRangeLabel(timeZone: tz))
                    .monospacedDigit()
                if let daysAway = peakStatus.daysAwayIfUpcoming, daysAway > 0, isHighlighted {
                    Text("·")
                    Text("In \(daysAway)d")
                        .monospacedDigit()
                }
                Text("·")
                Text("Best \(bestTime)")
                    .monospacedDigit()
                Text("·")
                Text(shower.constellation)
            }
            .font(.caption2)
            .foregroundStyle(AstroTheme.secondaryText(nightVision: nv))
            .lineLimit(1)
            .minimumScaleFactor(0.9)

            Text(shower.notes)
                .font(.caption2)
                .foregroundStyle(AstroTheme.tertiaryText(nightVision: nv))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 11)
    }
}
