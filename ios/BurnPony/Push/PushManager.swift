//
//  PushManager.swift
//  BurnPony
//
//  Receipt push handling. Notification permission is requested at the first
//  meaningful moment (creating a receipt note), never at launch. The APNs
//  device token registers against each receipt note's management token, so
//  the server links a push destination to a note, never to a person.
//

import Foundation
import UIKit
import UserNotifications
import SwiftData
import os

let bpPushLog = Logger(subsystem: "com.burnpony.app", category: "push")

extension Notification.Name {
    static let bpDeviceTokenReceived = Notification.Name("bpDeviceTokenReceived")
    static let bpNoteOpenedPush = Notification.Name("bpNoteOpenedPush")
}

enum PushManager {

    static var isSandbox: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    static var storedDeviceToken: String? {
        UserDefaults.standard.string(forKey: "apnsDeviceToken")
    }

    static func requestAuthorizationAndRegister() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            if let error {
                bpPushLog.error("authorization error: \(error.localizedDescription, privacy: .public)")
            }
            bpPushLog.info("notification authorization granted: \(granted, privacy: .public)")
            guard granted else { return }
            Task { @MainActor in
                bpPushLog.info("calling registerForRemoteNotifications")
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
    }

    static func store(deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(hex, forKey: "apnsDeviceToken")
        bpPushLog.info("APNs device token received: \(hex.prefix(8), privacy: .public)... sandbox: \(isSandbox, privacy: .public)")
        NotificationCenter.default.post(name: .bpDeviceTokenReceived, object: nil)
    }

    @MainActor
    static func registerPendingNotes(context: ModelContext) async {
        guard let deviceToken = storedDeviceToken else {
            bpPushLog.info("registerPendingNotes: no device token yet, skipping")
            return
        }
        let descriptor = FetchDescriptor<SentNote>(
            predicate: #Predicate { $0.receiptEnabled && !$0.pushRegistered && !$0.goneFromServer }
        )
        guard let pending = try? context.fetch(descriptor) else { return }
        if pending.isEmpty {
            return
        }
        bpPushLog.info("registerPendingNotes: \(pending.count, privacy: .public) note(s) to register")
        for note in pending {
            let api = BurnPonyAPI(baseURL: note.serverBaseURL)
            do {
                try await api.registerPush(
                    id: note.id,
                    managementToken: note.managementToken,
                    apnsToken: deviceToken,
                    sandbox: isSandbox
                )
                note.pushRegistered = true
                bpPushLog.info("registered push for note \(note.id, privacy: .public)")
            } catch BurnPonyAPIError.notFound {
                note.goneFromServer = true
                bpPushLog.info("note \(note.id, privacy: .public) gone from server")
            } catch {
                bpPushLog.error("push registration failed for \(note.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushManager.store(deviceToken: deviceToken)
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Receipts fall back to status polling; nothing to surface to the
        // user, but the console must say why.
        bpPushLog.error("registerForRemoteNotifications FAILED: \(error.localizedDescription, privacy: .public)")
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        NotificationCenter.default.post(name: .bpNoteOpenedPush, object: nil)
        return [.banner, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        NotificationCenter.default.post(name: .bpNoteOpenedPush, object: nil)
    }
}
