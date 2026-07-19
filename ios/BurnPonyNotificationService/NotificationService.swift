//
//  NotificationService.swift
//  BurnPonyNotificationService
//
//  Rewrites the generic "A note was opened." receipt push into one carrying
//  the sender's device-local label, matched on the note_id custom key. Reads
//  only the app-group label map; performs no network access. Anything
//  unexpected leaves the notification unchanged.
//

import UserNotifications

final class NotificationService: UNNotificationServiceExtension {
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var bestAttempt: UNMutableNotificationContent?

    override func didReceive(_ request: UNNotificationRequest,
                             withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        self.contentHandler = contentHandler
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
            contentHandler(request.content)
            return
        }
        bestAttempt = content
        if let noteID = request.content.userInfo["note_id"] as? String,
           let map = UserDefaults(suiteName: "group.com.burnpony.app")?
               .dictionary(forKey: "noteLabels") as? [String: String],
           let label = map[noteID], !label.isEmpty {
            content.body = "\u{201C}\(label)\u{201D} was opened."
        }
        contentHandler(content)
    }

    override func serviceExtensionTimeWillExpire() {
        if let contentHandler, let bestAttempt {
            contentHandler(bestAttempt)
        }
    }
}
