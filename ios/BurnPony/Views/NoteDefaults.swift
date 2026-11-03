//
//  NoteDefaults.swift
//  BurnPony
//
//  Stored defaults for new notes, and the option controls shared by the
//  compose options sheet and Settings. Compose copies these into per-note
//  state when a form starts; editing one note never writes back here.
//  Passphrases are deliberately not part of this.
//

import SwiftUI

enum NoteDefaults {
    static let viewsAllowedKey = "defaultViewsAllowed"
    static let expirySecondsKey = "defaultExpirySeconds"
    static let autoHideSecondsKey = "defaultAutoHideSeconds"
    static let noSelectKey = "defaultNoSelect"
    static let receiptEnabledKey = "defaultReceiptEnabled"

    static let viewsAllowed = 1
    static let expirySeconds = 86_400
    static let autoHideSeconds = 0
    static let noSelect = false
    static let receiptEnabled = false

    static let viewsRange = 1...100

    static let expiryChoices: [(String, Int)] = [
        ("5 minutes", 300), ("15 minutes", 900), ("30 minutes", 1_800),
        ("1 hour", 3_600), ("8 hours", 28_800), ("1 day", 86_400),
        ("3 days", 259_200), ("7 days", 604_800), ("30 days", 2_592_000),
    ]
    static let autoHideChoices: [(String, Int)] = [
        ("Off", 0), ("10 seconds", 10), ("30 seconds", 30),
        ("1 minute", 60), ("2 minutes", 120),
    ]

    // Current stored values, read straight from the same UserDefaults that
    // @AppStorage uses, falling back to the defaults above when unset.
    static var storedViewsAllowed: Int {
        UserDefaults.standard.object(forKey: viewsAllowedKey) as? Int ?? viewsAllowed
    }
    static var storedExpirySeconds: Int {
        UserDefaults.standard.object(forKey: expirySecondsKey) as? Int ?? expirySeconds
    }
    static var storedAutoHideSeconds: Int {
        UserDefaults.standard.object(forKey: autoHideSecondsKey) as? Int ?? autoHideSeconds
    }
    static var storedNoSelect: Bool {
        UserDefaults.standard.object(forKey: noSelectKey) as? Bool ?? noSelect
    }
    static var storedReceiptEnabled: Bool {
        UserDefaults.standard.object(forKey: receiptEnabledKey) as? Bool ?? receiptEnabled
    }
}

/// Views allowed, expiry and auto-hide rows. Used by the compose options
/// sheet and the Settings defaults section so both show the same wording
/// and choices.
struct SelfDestructRows: View {
    @Binding var viewsAllowed: Int
    @Binding var expirySeconds: Int
    @Binding var autoHideSeconds: Int

    var body: some View {
        Stepper("Views allowed: \(viewsAllowed)", value: $viewsAllowed, in: NoteDefaults.viewsRange)
        Picker("Expires after", selection: $expirySeconds) {
            ForEach(NoteDefaults.expiryChoices, id: \.1) { choice in
                Text(LocalizedStringKey(choice.0)).tag(choice.1)
            }
        }
        Picker("Auto-hide after reveal", selection: $autoHideSeconds) {
            ForEach(NoteDefaults.autoHideChoices, id: \.1) { choice in
                Text(LocalizedStringKey(choice.0)).tag(choice.1)
            }
        }
    }
}
