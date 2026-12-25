import SwiftUI

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewModel = DashboardViewModel(recordLaunchAttempt: true)
    @State private var selectedTab: AppTab = .tonight
    /// Lazy-load heavy tabs on first visit so MapKit tiles, CoreMotion, Sky catalog,
    /// and Session Logger never initialize during cold launch.
    @State private var visitedTabs: Set<AppTab> = [.tonight]

    private enum AppTab: Hashable {
        case tonight
        case sky
        case map
        case targets
        case rig
    }

    var body: some View {
        let nv = viewModel.nightVisionEnabled

        TabView(selection: $selectedTab) {
            Tab("Tonight", systemImage: "gauge.with.dots.needle.33percent", value: .tonight) {
                TonightDashboardView(
                    viewModel: viewModel,
                    onOpenTargetsTab: {
                        visitedTabs.insert(.targets)
                        selectedTab = .targets
                    }
                )
            }

            Tab("Sky", systemImage: "sparkles", value: .sky) {
                if visitedTabs.contains(.sky) {
                    SkyMapView(viewModel: viewModel, isActiveTab: selectedTab == .sky)
                } else {
                    AstroCanvasBackground(nightVision: nv)
                }
            }

            Tab("Map", systemImage: "map", value: .map) {
                if visitedTabs.contains(.map) {
                    AstroMapView(viewModel: viewModel, isActiveTab: selectedTab == .map)
                } else {
                    AstroCanvasBackground(nightVision: nv)
                }
            }

            Tab("Targets", systemImage: "scope", value: .targets) {
                if visitedTabs.contains(.targets) {
                    TargetsView(viewModel: viewModel)
                } else {
                    AstroCanvasBackground(nightVision: nv)
                }
            }

            Tab("Rig", systemImage: "camera.aperture", value: .rig) {
                if visitedTabs.contains(.rig) {
                    RigAndLogView(viewModel: viewModel)
                } else {
                    AstroCanvasBackground(nightVision: nv)
                }
            }
        }
        .tint(AstroTheme.accent(nightVision: nv))
        .preferredColorScheme(.dark)
        .background(AstroCanvasBackground(nightVision: nv))
        .onChange(of: selectedTab) { _, nextTab in
            visitedTabs.insert(nextTab)
        }
        .onAppear {
            AstroTheme.applySegmentedControlAppearance(nightVision: nv)
        }
        .onChange(of: viewModel.nightVisionEnabled) { _, enabled in
            AstroTheme.applySegmentedControlAppearance(nightVision: enabled)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task {
                    await viewModel.handleForegroundOrDayRolloverIfNeeded()
                }
            }
        }
        .task {
            await viewModel.bootstrapIfNeeded()
        }
        .task {
            for await _ in NotificationCenter.default.notifications(named: .NSCalendarDayChanged) {
                await viewModel.handleForegroundOrDayRolloverIfNeeded()
            }
        }
        .task {
            // Wake cleanly across local hour boundaries so the rolling Now → +16h window
            // and meteor shower status labels stay current while the app stays open.
            while !Task.isCancelled {
                let now = Date()
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = viewModel.snapshot?.displayTimeZone ?? viewModel.activeLocation.localTimeZone
                let nextHour = cal.nextDate(
                    after: now,
                    matching: DateComponents(minute: 0, second: 1),
                    matchingPolicy: .nextTime
                ) ?? now.addingTimeInterval(3600)
                let delay = max(1.0, nextHour.timeIntervalSince(now))
                do {
                    try await Task.sleep(for: .seconds(delay))
                } catch {
                    break
                }
                guard !Task.isCancelled else { break }
                await viewModel.handleForegroundOrDayRolloverIfNeeded()
            }
        }
    }
}

#Preview {
    ContentView()
}
