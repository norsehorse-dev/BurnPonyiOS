//
//  SettingsView.swift
//  BurnPony
//

import SwiftUI

struct SettingsView: View {
    @AppStorage("serverBaseURL") private var serverBaseURL = BurnPonyAPI.defaultBaseURL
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
                    ponyAppLink("PGPony", "OpenPGP encryption", "https://apps.apple.com/us/app/pgpony/id6759994432")
                    ponyAppLink("CarrierPony", "Async PGP messenger", "https://apps.apple.com/us/app/carrierpony-pgp-chat-files/id6786930072")
                    ponyAppLink("AgePony", "age encryption", "https://apps.apple.com/us/app/agepony/id6774821172")
                    ponyAppLink("RelayPony", "Encrypted file transfer", "https://apps.apple.com/us/app/relaypony-file-transfer/id6785085525")
                    ponyAppLink("QuorumPony", "Key backup with secret sharing", "https://apps.apple.com/us/app/quorumpony-key-backup/id6783608628")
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

                Section {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                } footer: {
                    Text("BurnPony is part of the pony family of privacy tools: encryption you can inspect instead of taking a developer's word for it.")
                }
            }
            .navigationTitle("Settings")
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
