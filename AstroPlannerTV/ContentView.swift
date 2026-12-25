import SwiftUI
import UIKit

/// Root 4-tab shell for Apple TV (`Tonight`, `Aurora`, `7-Day`, `Sites`).
/// Drives `UIApplication.shared.isIdleTimerDisabled` on live dashboard tabs
/// (`scenePhase == .active && (selectedTab == .tonight || selectedTab == .aurora)`)
/// and manages the 3-minute foreground refresh loop respecting NOAA cooldowns.
struct ContentView: View {
    let locationStore: TVLocationStore
    let viewModel: MissionControlViewModel

    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: MissionControlTab = .tonight

    private var shouldPreventSleep: Bool {
        scenePhase == .active && (selectedTab == .tonight || selectedTab == .aurora)
    }

    private var refreshLoopKey: String {
        let phaseKey = scenePhase == .active ? "active" : "inactive"
        let locationKey = locationStore.selectedLocation?.id ?? "global"
        return "\(phaseKey):\(locationKey)"
    }

    var body: some View {
        let nv = locationStore.nightVisionEnabled

        TabView(selection: $selectedTab) {
            Tab(
                MissionControlTab.tonight.title,
                systemImage: MissionControlTab.tonight.systemImage,
                value: .tonight
            ) {
                TonightTVView(
                    locationStore: locationStore,
                    viewModel: viewModel,
                    onOpenAuroraTab: { selectedTab = .aurora },
                    onOpenSevenDayTab: { selectedTab = .sevenDay },
                    onOpenSitesTab: { selectedTab = .sites }
                )
            }

            Tab(
                MissionControlTab.aurora.title,
                systemImage: MissionControlTab.aurora.systemImage,
                value: .aurora
            ) {
                AuroraTVView(
                    locationStore: locationStore,
                    viewModel: viewModel,
                    onOpenSitesTab: { selectedTab = .sites }
                )
            }

            Tab(
                MissionControlTab.sevenDay.title,
                systemImage: MissionControlTab.sevenDay.systemImage,
                value: .sevenDay
            ) {
                SevenDayTVView(
                    locationStore: locationStore,
                    viewModel: viewModel,
                    onOpenSitesTab: { selectedTab = .sites }
                )
            }

            Tab(
                MissionControlTab.sites.title,
                systemImage: MissionControlTab.sites.systemImage,
                value: .sites
            ) {
                SitesAndDisplayTVView(
                    locationStore: locationStore,
                    viewModel: viewModel
                )
            }
        }
        .preferredColorScheme(.dark)
        .tint(AstroTheme.accent(nightVision: nv))
        .background(AstroTheme.canvas(nightVision: nv).ignoresSafeArea())
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = shouldPreventSleep
        }
        .onChange(of: shouldPreventSleep) { _, newValue in
            UIApplication.shared.isIdleTimerDisabled = newValue
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .task(id: refreshLoopKey) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                if let currentLocation = locationStore.selectedLocation {
                    await viewModel.refresh(for: currentLocation, force: false)
                } else {
                    await viewModel.refreshGlobalSpaceWeather(force: false)
                }
                do {
                    try await Task.sleep(for: .seconds(180))
                } catch {
                    break
                }
            }
        }
    }
}
