//
//  SettingsView.swift
//  BurnPony
//

import SwiftUI
import SwiftData

struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("serverBaseURL") private var serverBaseURL = BurnPonyAPI.defaultBaseURL
    @AppStorage("onboardingCompleted") private var onboardingCompleted = false
    @AppStorage(NoteDefaults.viewsAllowedKey) private var defaultViewsAllowed = NoteDefaults.viewsAllowed
    @AppStorage(NoteDefaults.expirySecondsKey) private var defaultExpirySeconds = NoteDefaults.expirySeconds
    @AppStorage(NoteDefaults.autoHideSecondsKey) private var defaultAutoHideSeconds = NoteDefaults.autoHideSeconds
    @AppStorage(NoteDefaults.noSelectKey) private var defaultNoSelect = NoteDefaults.noSelect
    @AppStorage(NoteDefaults.receiptEnabledKey) private var defaultReceiptEnabled = NoteDefaults.receiptEnabled
    @AppStorage(SavedCopyRetention.enabledKey) private var savedCopiesEnabled = SavedCopyRetention.enabledDefault
    @AppStorage(SavedCopyRetention.maxAgeDaysKey) private var savedCopiesMaxAgeDays = SavedCopyRetention.maxAgeDaysDefault
    @State private var showingDeleteCopiesPrompt = false
    @State private var savedCopiesProblem: String?
    @State private var serverField = ""
    @State private var serverProblem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Notes are encrypted on this device with AES-256-GCM before anything is uploaded. The decryption key travels only in the part of the link after the #, which browsers never send to any server. An optional passphrase is stretched with PBKDF2 and mixed into the key. The server stores ciphertext it cannot read, plus a note ID, view count, and expiry. No accounts, no names, no analytics.")
                        .font(.callout)
                    Text("Honest limits: whoever has the full link (and passphrase, if set) can read the note. A recipient can always copy or photograph a note while it is visible. Self-destruction limits future access; it does not control the moment of reading.")
                        .font(.callout)
                        .foregroundStyle(BurnPonyTheme.dim)
                } header: {
                    Text("How BurnPony works")
                }

                // Same rows as onboarding slide 0; selecting one rebuilds the
                // view tree, so Settings redraws translated under the user.
                Section {
                    LanguagePickerRows()
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        .listRowBackground(Color.clear)
                } header: {
                    Text("Language")
                }

                Section {
                    Button {
                        onboardingCompleted = false
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Replay the walkthrough")
                                .foregroundStyle(BurnPonyTheme.ember)
                            Text("Six slides, including sending a note.")
                                .font(.caption)
                                .foregroundStyle(BurnPonyTheme.dim)
                        }
                    }
                } header: {
                    Text("Getting started")
                }

                // Same controls and wording as the compose options sheet.
                // Compose copies these into each new note; per-note edits
                // never write back here.
                Section {
                    SelfDestructRows(viewsAllowed: $defaultViewsAllowed,
                                     expirySeconds: $defaultExpirySeconds,
                                     autoHideSeconds: $defaultAutoHideSeconds)
                    Toggle("Discourage copying", isOn: $defaultNoSelect)
                    Toggle("Read receipt", isOn: $defaultReceiptEnabled)
                        .onChange(of: defaultReceiptEnabled) { _, on in
                            // Same permission request the compose receipt path
                            // makes. Denial is fine.
                            if on { PushManager.requestAuthorizationAndRegister() }
                        }
                } header: {
                    Text("Defaults for new notes")
                } footer: {
                    Text("New notes start with these options. Changing an option on one note does not change these defaults. Passphrases are never saved.")
                }

                Section {
                    Toggle("Keep a copy of notes I send", isOn: $savedCopiesEnabled)
                        .onChange(of: savedCopiesEnabled) { _, on in
                            if on {
                                enableSavedCopies()
                            } else if savedCopiesProblem == nil && SavedCopyRetention.hasAny(in: modelContext) {
                                // The setting is already off at this point;
                                // the prompt only decides what happens to
                                // copies already on the device. Skipped when
                                // the toggle was flipped back by a failed
                                // enable.
                                showingDeleteCopiesPrompt = true
                            }
                        }
                    if let problem = savedCopiesProblem {
                        Text(problem)
                            .font(.caption)
                            .foregroundStyle(BurnPonyTheme.danger)
                    }
                    if savedCopiesEnabled {
                        Picker("Delete saved copies after", selection: $savedCopiesMaxAgeDays) {
                            ForEach(SavedCopyRetention.maxAgeChoices, id: \.1) { choice in
                                Text(LocalizedStringKey(choice.0)).tag(choice.1)
                            }
                        }
                        .onChange(of: savedCopiesMaxAgeDays) { _, _ in
                            SavedCopyRetention.purgeExpired(in: modelContext)
                        }
                    }
                } header: {
                    Text("Saved copies")
                } footer: {
                    Text("Each copy is encrypted to a key held in this iPhone's Secure Enclave. The Secure Enclave only uses it after Face ID, Touch ID or your passcode, so a copy cannot be opened without unlocking, even by the app. The key never leaves the device and is never backed up. Double bottom notes are never saved.")
                }

                Section {
                    TextField(BurnPonyAPI.defaultBaseURL, text: $serverField)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { applyServer() }
                    if let problem = serverProblem {
                        Text(problem)
                            .font(.caption)
                            .foregroundStyle(BurnPonyTheme.danger)
                    }
                    if serverBaseURL != BurnPonyAPI.defaultBaseURL {
                        LabeledContent("Active server", value: serverBaseURL)
                            .font(.caption)
                        Button("Reset to burnpony.app") {
                            serverBaseURL = BurnPonyAPI.defaultBaseURL
                            serverField = ""
                            serverProblem = nil
                        }
                        .tint(BurnPonyTheme.ember)
                    }
                } header: {
                    Text("Self-hosting (advanced)")
                } footer: {
                    Text("The whole server is open source and runs on any shared PHP host. Point this at your own instance and BurnPony never talks to ours. Notes remember which server they were created on.")
                }

                Section("More pony apps") {
                    ponyAppLink("PGPony", "OpenPGP encryption", "https://pgpony.app")
                    ponyAppLink("CarrierPony", "Async PGP messenger", "https://carrierpony.com")
                    ponyAppLink("AgePony", "age encryption", "https://agepony.com")
                    ponyAppLink("RelayPony", "Encrypted file transfer", "https://relaypony.app")
                    ponyAppLink("QuorumPony", "Key backup with secret sharing", "https://quorumpony.com")
                    ponyAppLink("ScrubPony", "Photo metadata scrubber", "https://scrubpony.app")
                    ponyAppLink("VaultPony", "VeraCrypt-compatible vaults", "https://vaultpony.app")
                    ponyAppLink("PassPony", "Password manager for pass and age", "https://passpony.app")
                    ponyAppLink("TapPony", "NFC tags to webhooks", "https://tappony.app")
                    ponyAppLink("HashPony", "File hashing and verification", "https://hashpony.app")
                    ponyAppLink("StegPony", "Hidden messages in photos and text", "https://stegpony.app")
                    Link("All pony apps", destination: URL(string: "https://pony.norsehor.se")!)
                        .foregroundStyle(BurnPonyTheme.ember)
                }

                Section("Links") {
                    Link("Website & how-it-works", destination: URL(string: "https://burnpony.app")!)
                    Link("Contact", destination: URL(string: "mailto:NorseHorse@norsehor.se")!)
                    Link(destination: URL(string: "https://github.com/norsehorse-dev/BurnPonyiOS")!) {
                        HStack(spacing: 10) {
                            Image(systemName: "chevron.left.forwardslash.chevron.right")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(BurnPonyTheme.ember)
                            Text("Source code")
                                .fontWeight(.semibold)
                                .foregroundStyle(BurnPonyTheme.ink)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(BurnPonyTheme.ember)
                        }
                    }
                        .font(.callout)
                }

                // Bundled rather than linked out: a privacy policy that only
                // exists behind a web link is unreadable on a plane, and
                // faintly absurd for an app whose pitch is that it does not
                // need the network to know anything about you.
                Section("Legal") {
                    NavigationLink {
                        LegalView(document: .privacy)
                    } label: {
                        Text("Privacy Policy")
                            .foregroundStyle(BurnPonyTheme.ink)
                    }
                    NavigationLink {
                        LegalView(document: .terms)
                    } label: {
                        Text("Terms of Use")
                            .foregroundStyle(BurnPonyTheme.ink)
                    }
                }

                Section {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                } footer: {
                    Text("BurnPony is part of the pony family of privacy tools: encryption you can inspect instead of taking a developer's word for it.")
                }
            }
            .navigationTitle("Settings")
            .alert("Delete saved copies?", isPresented: $showingDeleteCopiesPrompt) {
                Button("Delete copies", role: .destructive) {
                    SavedCopyRetention.deleteAll(in: modelContext)
                }
                Button("Keep copies", role: .cancel) {}
            } message: {
                Text("New notes will no longer be saved. You can also delete the copies already on this device.")
            }
            .onAppear {
                if serverBaseURL != BurnPonyAPI.defaultBaseURL {
                    serverField = serverBaseURL
                }
            }
        }
    }

    private func ponyAppLink(_ name: String, _ subtitle: LocalizedStringKey, _ url: String) -> some View {
        Link(destination: URL(string: url)!) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .foregroundStyle(BurnPonyTheme.ink)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(BurnPonyTheme.dim)
            }
        }
    }

    /// Creates the Secure Enclave key when saved copies are turned on, so a
    /// missing passcode is caught here rather than when a note is sent.
    /// Creating the key never prompts.
    private func enableSavedCopies() {
        do {
            try SavedCopyKeyStore.ensureKey()
            savedCopiesProblem = nil
        } catch SavedCopyError.passcodeNotSet {
            savedCopiesProblem = String(localized: "Set a passcode to keep saved copies.")
            savedCopiesEnabled = false
        } catch {
            savedCopiesProblem = String(localized: "Saved copies are not available on this device.")
            savedCopiesEnabled = false
        }
    }

    private func applyServer() {
        let trimmed = serverField.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            serverBaseURL = BurnPonyAPI.defaultBaseURL
            serverProblem = nil
            return
        }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme, scheme == "https" || scheme == "http",
              url.host() != nil else {
            serverProblem = String(localized: "Enter a full URL like https://notes.example.com")
            return
        }
        serverProblem = nil
        serverBaseURL = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
    }
}
