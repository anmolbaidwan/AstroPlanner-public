//
//  AstroPlannerApp.swift
//  AstroPlanner
//
//  Created by Anmol Baidwan on 2026-12-21.
//

import SwiftUI
import UserNotifications

/// Ensures local notifications (including Test Notifications and Aurora/Meteor alerts)
/// display banners and play sound even while AstroPlanner is in the foreground.
private final class ForegroundNotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = ForegroundNotificationDelegate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}

@main
struct AstroPlannerApp: App {
    init() {
        UNUserNotificationCenter.current().delegate = ForegroundNotificationDelegate.shared
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
