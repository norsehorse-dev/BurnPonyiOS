//
//  LegalView.swift
//  BurnPony
//
//  In-app Privacy Policy and Terms of Use (tester feedback round 2, item 4).
//
//  The text is bundled, not fetched. A privacy policy that only exists at
//  the end of a web link is unreadable on a plane, unreadable behind a
//  captive portal, and — for an app whose whole pitch is "we do not need
//  the network to know anything about you" — slightly absurd. The canonical
//  copies still live at burnpony.app/privacy.php and /terms.php, and each
//  document links out to its web version at the bottom.
//
//  The section headings and bodies are plain String, NOT LocalizedStringKey,
//  so Xcode does not extract twenty paragraphs of legal text into
//  Localizable.xcstrings. A machine-translated privacy policy is a liability
//  and a half-translated one is worse. Only the chrome around the document
//  (titles, the "view online" link) localizes. If these documents are ever
//  translated it must be by a human, as a deliberate localized-copy swap.
//
//  Keep this text in sync with the website and with the Android
//  strings_legal.xml. All three are the same document.
//

import SwiftUI

struct LegalSection: Identifiable {
    let id = UUID()
    let heading: String?
    let body: String
}

enum LegalDocument {
    case privacy
    case terms

    var title: LocalizedStringKey {
        switch self {
        case .privacy: return "Privacy Policy"
        case .terms:   return "Terms of Use"
        }
    }

    var lastUpdated: String {
        "Last updated: November 2, 2026"
    }

    var webURL: URL {
        switch self {
        case .privacy: return URL(string: "https://burnpony.app/privacy.php")!
        case .terms:   return URL(string: "https://burnpony.app/terms.php")!
        }
    }

    var sections: [LegalSection] {
        switch self {
        case .privacy: return Self.privacySections
        case .terms:   return Self.termsSections
        }
    }

    // MARK: - Privacy Policy

    private static let privacySections: [LegalSection] = [
        LegalSection(heading: nil, body: "The short version: BurnPony has no accounts, collects nothing about you, runs no analytics, and the relay cannot read your notes. Here is the long version."),

        LegalSection(heading: "Who this covers", body: "This policy covers the BurnPony apps, the note-viewing pages at burnpony.app, and the website — all developed and operated by NorseHorse, an independent developer. Contact: NorseHorse@norsehor.se."),

        LegalSection(heading: "What the app collects", body: "Nothing about you. There is no account, no sign-up, and the app never asks for your name, email address, or contacts. The Sent tab keeps a local record of the notes you have created: the note ID, a management token, your chosen settings, the status the app has fetched back (views used, whether it burned, receipt times) and your optional device-local label. That record exists only on this device."),
        LegalSection(heading: "Saved copies", body: "The note text is not kept unless you turn on Saved copies in Settings, and even then only for notes where you switch on Keep a copy. Each copy is encrypted to a key held in this device's Secure Enclave, which only uses the key after Face ID, Touch ID or your passcode. The key never leaves the device and is never backed up or synced, so a copy cannot be opened anywhere else, or by the app itself without that unlock. Double bottom notes are never saved. You can delete a copy at any time or have copies delete themselves after 7, 30 or 90 days, and removing a note from the Sent tab removes its copy. Saved copies are never sent to the relay."),

        LegalSection(heading: "What the relay stores", body: "Notes are stored on a relay so recipients can fetch them. For each live note the relay holds:\n\n•  The sealed envelope — your note, encrypted on this device with AES-256-GCM. The decryption key travels only in the link's # fragment, which browsers do not send to servers, so the relay cannot read the note. Even the auto-hide setting travels encrypted inside it.\n\n•  Bookkeeping — a random note ID, created and expiry timestamps, the view allowance and count, whether a read receipt was requested, and a hash of the management token used for early burn.\n\n•  Receipt times — if and only if you enabled receipts for that note, the times it was opened.\n\n•  Push registrations — device push tokens (up to five per note) so your phone can receive the generic \"A note was opened.\" notification. They are removed with the note."),

        LegalSection(heading: "Deletion", body: "Ciphertext is deleted in the same database transaction as the last allowed view, at expiry (a sweep runs every five minutes), or when you burn the note early. Burned, expired, and never-existed notes return identical responses."),

        LegalSection(heading: "Rate limiting and network data", body: "To keep the relay healthy, note creation and abuse reports are rate-limited using IP addresses hashed with a server-side secret; those hash records expire after roughly two hours. Like any internet server, the relay sees connecting IP addresses at the network level while handling a request; it does not build profiles from them, and the web server in front of it is configured with access logging disabled."),

        LegalSection(heading: "Abuse reports", body: "The viewer includes a report function. A report stores the note ID, the reason text the reporter enters (up to 500 characters), and the reporting time, for operator review. Reports are purged after 30 days, and submitting one never reveals whether a note exists."),

        LegalSection(heading: "Push notifications", body: "Read receipts use Apple's push service to wake the app. The notification is deliberately generic — \"A note was opened.\" with only the note ID attached — so no note content or settings transit Apple's servers."),

        LegalSection(heading: "Third parties", body: "The only third party in the system is Apple's push infrastructure, which carries content-free wake-up signals. There is no analytics SDK, no advertising SDK, and no crash reporter that transmits your data. Nothing is sold or shared with anyone."),

        LegalSection(heading: "Data retention and deletion", body: "Note ciphertext lives exactly as long as its view allowance and expiry allow, and not a sweep-cycle longer. Receipt records and push registrations are removed with their note. Rate-limit hashes expire in about two hours; abuse reports in 30 days. Deleting the app deletes your local Sent records; because there is no account, there is no server-side profile to delete."),

        LegalSection(heading: "Children", body: "BurnPony is not directed at children under 13 and does not knowingly collect information from anyone, children included."),

        LegalSection(heading: "Changes", body: "If this policy changes, the update appears here and on the website with a new date. There is no dark-pattern re-consent flow because there is no data collection to consent to."),

        LegalSection(heading: "Contact", body: "Questions about privacy: NorseHorse@norsehor.se"),
    ]

    // MARK: - Terms of Use

    private static let termsSections: [LegalSection] = [
        LegalSection(heading: "The agreement", body: "By using the BurnPony app, relay, or website you accept these terms. BurnPony is operated by NorseHorse, an independent developer."),

        LegalSection(heading: "The service", body: "BurnPony provides self-destructing notes: text encrypted on your device, stored temporarily as ciphertext on a relay, and delivered through a shareable link. Notes are removed once their view allowance or expiry is reached. The service is currently provided free of charge."),

        LegalSection(heading: "Acceptable use", body: "Use BurnPony in accordance with the laws that apply to you. Do not use it for harassment, threats, fraud, or to distribute illegal content, and do not attempt to disrupt or overload the relay. The viewer includes an abuse reporting mechanism; reported notes may be removed, and note creation is rate-limited."),

        LegalSection(heading: "Your link, your responsibility", body: "A note link — plus its passphrase, if you set one — is the sole means of reading a note. Anyone who receives the link can read the note until it burns or expires. Lost links cannot be restored, regenerated, or recovered by anyone, including the developer."),

        LegalSection(heading: "Ephemerality is the product", body: "Notes are designed to be irrecoverable once they burn or expire. Do not use BurnPony as storage for anything you need to keep. Deleted ciphertext cannot be restored by anyone."),

        LegalSection(heading: "No warranty", body: "BurnPony is provided \"as is\", without warranty of any kind, express or implied. To the maximum extent permitted by law, the developer is not liable for service interruptions, lost notes, or any damages arising from use of the service."),

        LegalSection(heading: "The relay", body: "The relay holds encrypted notes temporarily and may be changed, moved, or taken offline to maintain the service. If you point the app at your own self-hosted relay in Settings, that relay is yours to operate and these terms do not govern it."),

        LegalSection(heading: "Changes", body: "Updates to these terms appear here and on the website with a revised date. Continued use after a change means you accept it."),

        LegalSection(heading: "Contact", body: "NorseHorse@norsehor.se"),
    ]
}

struct LegalView: View {
    let document: LegalDocument

    var body: some View {
        ZStack {
            BurnPonyTheme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(document.lastUpdated)
                        .font(.caption)
                        .foregroundStyle(BurnPonyTheme.dim)

                    ForEach(document.sections) { section in
                        VStack(alignment: .leading, spacing: 7) {
                            if let heading = section.heading {
                                Text(heading)
                                    .font(.headline)
                                    .foregroundStyle(BurnPonyTheme.ink)
                            }
                            Text(section.body)
                                .font(.callout)
                                .foregroundStyle(
                                    section.heading == nil
                                        ? BurnPonyTheme.ink
                                        : BurnPonyTheme.dim
                                )
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    Link(destination: document.webURL) {
                        HStack(spacing: 8) {
                            Text("View this document on burnpony.app")
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold))
                        }
                        .font(.callout)
                        .foregroundStyle(BurnPonyTheme.ember)
                    }
                    .padding(.top, 4)
                }
                .padding(18)
            }
        }
        .navigationTitle(document.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
