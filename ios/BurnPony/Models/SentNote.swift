//
//  SentNote.swift
//  BurnPony
//
//  Device-local record of a created note: the note ID, the management token,
//  and the settings needed to display status. Note text is never stored
//  unless the sender turns on saved copies in Settings and keeps a copy of
//  that note; then only the text they typed is kept, encrypted to a
//  device-only Secure Enclave key that needs Face ID, Touch ID or the
//  passcode to open (see SavedCopyCrypto). Links, keys and passphrases are
//  never stored. Lose the device, lose management of the note, which
//  expires on its own regardless.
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
    // v2 note type: nil/"simple" (v1), "decoy", or "split". Optional so
    // existing records migrate to nil without a schema break.
    var noteKind: String?
    // Opt-in saved copy: 0x01 || ECIES output from SavedCopyCrypto, nil when
    // no copy was kept or it has been deleted.
    // Optional so existing records migrate to nil (lightweight migration).
    var savedCopy: Data? = nil

    init(id: String, managementToken: String, serverBaseURL: String, createdAt: Date,
         expiresAt: Date, viewsAllowed: Int, receiptEnabled: Bool, hasPassword: Bool,
         autoHideSeconds: Int, label: String? = nil, noteKind: String? = nil) {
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
        self.noteKind = noteKind
    }
}
