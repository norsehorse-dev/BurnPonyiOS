//
//  SentNote.swift
//  BurnPony
//
//  Device-local record of a created note: the note ID, the management token,
//  and the settings needed to display status. Note text is deliberately
//  never stored; the plaintext exists only in the sender's share action and
//  the recipient's browser. Lose the device, lose management of the note,
//  which expires on its own regardless.
//

import Foundation
import SwiftData

@Model
final class SentNote {
    @Attribute(.unique) var id: String
    var managementToken: String
    var serverBaseURL: String
    var createdAt: Date
    var expiresAt: Date
    var viewsAllowed: Int
    var viewsUsed: Int
    var receiptEnabled: Bool
    var hasPassword: Bool
    var autoHideSeconds: Int
    var burned: Bool
    var goneFromServer: Bool
    var receiptTimes: [Date]
    var pushRegistered: Bool
    var label: String?

    init(id: String, managementToken: String, serverBaseURL: String, createdAt: Date,
         expiresAt: Date, viewsAllowed: Int, receiptEnabled: Bool, hasPassword: Bool,
         autoHideSeconds: Int, label: String? = nil) {
        self.id = id
        self.managementToken = managementToken
        self.serverBaseURL = serverBaseURL
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.viewsAllowed = viewsAllowed
        self.viewsUsed = 0
        self.receiptEnabled = receiptEnabled
        self.hasPassword = hasPassword
        self.autoHideSeconds = autoHideSeconds
        self.burned = false
        self.goneFromServer = false
        self.receiptTimes = []
        self.pushRegistered = false
        self.label = label
    }
}
