//
//  ComposeView.swift
//  BurnPony
//

import SwiftUI
import SwiftData
import UIKit

struct CreatedNote: Identifiable {
    let id: String
    let shareLink: String
    let hasPassword: Bool
    let expiresAt: Date
}

struct ComposeView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("serverBaseURL") private var serverBaseURL = BurnPonyAPI.defaultBaseURL

    // Diego's defaults suggestion, implemented as remember-last-used: these
    // three persist across notes automatically. Passphrase and read receipt
    // deliberately RESET for every note; those must always be a fresh,
    // deliberate choice.
    @AppStorage("defaultViewsAllowed") private var viewsAllowed = 1
    @AppStorage("defaultExpirySeconds") private var expirySeconds = 86_400
    @AppStorage("defaultAutoHideSeconds") private var autoHideSeconds = 0

    @State private var text = ""
    @State private var noteLabel = ""
    @State private var usePassword = false
    @State private var password = ""
    @State private var passwordConfirm = ""
    @State private var receiptEnabled = false
    @State private var showingOptions = false
    @State private var showingClearConfirm = false
    @State private var creating = false
    @State private var errorMessage: String?
    @State private var created: CreatedNote?

    private let expiryChoices: [(String, Int)] = [
        ("5 minutes", 300), ("15 minutes", 900), ("30 minutes", 1_800),
        ("1 hour", 3_600), ("8 hours", 28_800), ("1 day", 86_400),
        ("3 days", 259_200), ("7 days", 604_800), ("30 days", 2_592_000),
    ]
    private let autoHideChoices: [(String, Int)] = [
        ("Off", 0), ("10 seconds", 10), ("30 seconds", 30),
        ("1 minute", 60), ("2 minutes", 120),
    ]

    private var overLimit: Bool { text.count > BurnPonyLimits.maxNoteCharacters }

    private var passwordProblem: String? {
        guard usePassword else { return nil }
        let canonical = BurnPonyCrypto.canonicalPassword(password)
        if canonical.isEmpty { return String(localized: "Passphrase is empty.") }
        if canonical != BurnPonyCrypto.canonicalPassword(passwordConfirm) {
            return String(localized: "Passphrases do not match.")
        }
        return nil
    }

    private var canCreate: Bool {
        !text.isEmpty && !overLimit && passwordProblem == nil && !creating
    }

    var body: some View {
        NavigationStack {
            ZStack {
                BurnPonyTheme.background.ignoresSafeArea()
                VStack(spacing: 14) {
                    editor
                    optionChips
                    createButton
                }
                .padding(16)
            }
            .navigationTitle("New Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        if text.count > 200 {
                            showingClearConfirm = true
                        } else {
                            text = ""
                        }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .tint(BurnPonyTheme.ember)
                    .disabled(text.isEmpty)
                    .accessibilityLabel(Text("Clear"))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Options") { showingOptions = true }
                        .tint(BurnPonyTheme.ember)
                }
            }
            .confirmationDialog(
                "Clear this note?",
                isPresented: $showingClearConfirm,
                titleVisibility: .visible
            ) {
                Button("Clear", role: .destructive) { text = "" }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The text cannot be recovered.")
            }
            .sheet(isPresented: $showingOptions) { optionsSheet }
            .sheet(item: $created) { note in
                ResultView(note: note) {
                    resetForm()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .bpDeviceTokenReceived)) { _ in
                Task { await PushManager.registerPendingNotes(context: modelContext) }
            }
            .alert("Could not create note", isPresented: .init(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 6) {
            BurnPonyTextView(text: $text)
                .padding(6)
                .background(BurnPonyTheme.fieldBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(BurnPonyTheme.line, lineWidth: 1)
                )
            Text("\(text.count) / \(BurnPonyLimits.maxNoteCharacters)")
                .font(.caption)
                .foregroundStyle(overLimit ? BurnPonyTheme.danger : BurnPonyTheme.dim)
        }
    }

    // Diego's discoverability suggestion: views and expiry as prominent
    // tappable chips directly under the text box, with badges for the
    // enabled extras. Every element opens the options sheet.
    private var optionChips: some View {
        HStack(spacing: 10) {
            chip(icon: "eye", label: Text("Views: \(viewsAllowed)"))
            chip(icon: "clock", label: Text(LocalizedStringKey(
                expiryChoices.first { $0.1 == expirySeconds }?.0 ?? "Custom")))
            if autoHideSeconds > 0 { badge("timer") }
            if usePassword { badge("key.fill") }
            if receiptEnabled { badge("bell.fill") }
            Spacer(minLength: 0)
        }
    }

    private func chip(icon: String, label: Text) -> some View {
        Button { showingOptions = true } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .foregroundStyle(BurnPonyTheme.ember)
                label
                    .foregroundStyle(BurnPonyTheme.ink)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Capsule().fill(BurnPonyTheme.panel))
            .overlay(Capsule().stroke(BurnPonyTheme.ember.opacity(0.55), lineWidth: 1))
        }
    }

    private func badge(_ icon: String) -> some View {
        Button { showingOptions = true } label: {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(BurnPonyTheme.ember)
                .padding(9)
                .background(Circle().fill(BurnPonyTheme.panel))
                .overlay(Circle().stroke(BurnPonyTheme.line, lineWidth: 1))
        }
    }

    private var createButton: some View {
        Button {
            Task { await create() }
        } label: {
            HStack {
                if creating { ProgressView().tint(BurnPonyTheme.buttonInk) }
                Text(creating ? String(localized: "Encrypting\u{2026}") : String(localized: "Encrypt & Create Link"))
                    .fontWeight(.bold)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        }
        .background(BurnPonyTheme.emberGradient)
        .foregroundStyle(BurnPonyTheme.buttonInk)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .disabled(!canCreate)
        .opacity(canCreate ? 1 : 0.45)
    }

    private var optionsSheet: some View {
        NavigationStack {
            Form {
                Section("Self-destruction") {
                    Stepper("Views allowed: \(viewsAllowed)", value: $viewsAllowed, in: 1...100)
                    Picker("Expires after", selection: $expirySeconds) {
                        ForEach(expiryChoices, id: \.1) { choice in
                            Text(LocalizedStringKey(choice.0)).tag(choice.1)
                        }
                    }
                    Picker("Auto-hide after reveal", selection: $autoHideSeconds) {
                        ForEach(autoHideChoices, id: \.1) { choice in
                            Text(LocalizedStringKey(choice.0)).tag(choice.1)
                        }
                    }
                }
                Section {
                    Toggle("Require a passphrase", isOn: $usePassword)
                    if usePassword {
                        SecureField("Passphrase", text: $password)
                        SecureField("Confirm passphrase", text: $passwordConfirm)
                        if let problem = passwordProblem {
                            Text(problem)
                                .font(.caption)
                                .foregroundStyle(BurnPonyTheme.danger)
                        }
                    }
                } header: {
                    Text("Second factor")
                } footer: {
                    Text("Share the passphrase through a different channel than the link. It never leaves this device except inside the encryption.")
                }
                Section {
                    Toggle("Read receipt", isOn: $receiptEnabled)
                } footer: {
                    Text("You get a notification-style record when the note is opened. The recipient is told this before they reveal the note. BurnPony does not do silent read tracking.")
                }
                Section {
                    TextField("Label (optional)", text: $noteLabel)
                } header: {
                    Text("Label")
                } footer: {
                    Text("The label stays on this device and appears in Sent Notes and notifications. It is never sent to the server.")
                }
            }
            .navigationTitle("Note Options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showingOptions = false }
                        .tint(BurnPonyTheme.ember)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func create() async {
        creating = true
        defer { creating = false }
        do {
            let effectivePassword = usePassword ? BurnPonyCrypto.canonicalPassword(password) : nil
            let result = try BurnPonyCrypto.encryptNote(
                text: text,
                autoHideSeconds: autoHideSeconds,
                password: effectivePassword
            )
            let api = BurnPonyAPI(baseURL: serverBaseURL)
            let response = try await api.createNote(
                envelope: result.envelope,
                viewsAllowed: viewsAllowed,
                expiresIn: expirySeconds,
                receiptEnabled: receiptEnabled
            )
            let expiresAt = BurnPonyAPI.iso8601(response.expiresAt) ?? Date().addingTimeInterval(Double(expirySeconds))
            let trimmedLabel = noteLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            let record = SentNote(
                id: response.id,
                managementToken: response.managementToken,
                serverBaseURL: serverBaseURL,
                createdAt: Date(),
                expiresAt: expiresAt,
                viewsAllowed: viewsAllowed,
                receiptEnabled: receiptEnabled,
                hasPassword: usePassword,
                autoHideSeconds: autoHideSeconds,
                label: trimmedLabel.isEmpty ? nil : trimmedLabel
            )
            modelContext.insert(record)
            if !trimmedLabel.isEmpty {
                LabelStore.set(label: trimmedLabel, for: response.id)
            }
            let link = BurnPonyCrypto.shareLink(
                baseURL: serverBaseURL,
                noteID: response.id,
                fragmentKey: result.fragmentKey,
                hasPassword: usePassword,
                hasReceipt: receiptEnabled
            )
            await MainActor.run {
                UIApplication.shared.sendAction(
                    #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil
                )
            }
            created = CreatedNote(id: response.id, shareLink: link, hasPassword: usePassword, expiresAt: expiresAt)
            if receiptEnabled {
                PushManager.requestAuthorizationAndRegister()
                await PushManager.registerPendingNotes(context: modelContext)
            }
        } catch let error as BurnPonyAPIError {
            errorMessage = error.errorDescription
        } catch is BurnPonyCryptoError {
            errorMessage = String(localized: "Encryption failed. Check the note length and try again.")
        } catch {
            errorMessage = String(localized: "Something went wrong. Try again.")
        }
    }

    private func resetForm() {
        text = ""
        noteLabel = ""
        password = ""
        passwordConfirm = ""
        usePassword = false
        receiptEnabled = false
        created = nil
    }
}
