//
//  ComposeView.swift
//  BurnPony
//

import SwiftUI
import SwiftData
import UIKit

enum NoteKind: String {
    case simple, decoy, split
}

struct CreatedLink: Identifiable {
    let id = UUID()
    let label: String?
    let url: String
    let hasPassword: Bool
}

struct CreatedNote: Identifiable {
    let id: String
    let kind: NoteKind
    let links: [CreatedLink]
    let expiresAt: Date
    let availableAt: Date?

    /// Convenience for single-link callers (simple and decoy notes).
    var shareLink: String { links.first?.url ?? "" }
}

private struct Compartment: Identifiable {
    let id = UUID()
    var text = ""
    var password = ""
}

struct ComposeView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage("serverBaseURL") private var serverBaseURL = BurnPonyAPI.defaultBaseURL

    // Stored defaults for new notes (edited in Settings). Compose only reads
    // them: they seed the per-note values below when a form starts, and a
    // change made in Settings carries into the open form.
    @AppStorage(NoteDefaults.viewsAllowedKey) private var defaultViewsAllowed = NoteDefaults.viewsAllowed
    @AppStorage(NoteDefaults.expirySecondsKey) private var defaultExpirySeconds = NoteDefaults.expirySeconds
    @AppStorage(NoteDefaults.autoHideSecondsKey) private var defaultAutoHideSeconds = NoteDefaults.autoHideSeconds
    @AppStorage(NoteDefaults.noSelectKey) private var defaultNoSelect = NoteDefaults.noSelect
    @AppStorage(NoteDefaults.receiptEnabledKey) private var defaultReceiptEnabled = NoteDefaults.receiptEnabled
    @AppStorage(SavedCopyRetention.enabledKey) private var savedCopiesEnabled = SavedCopyRetention.enabledDefault

    // Per-note options. Editing these never writes back to the defaults.
    @State private var viewsAllowed = NoteDefaults.storedViewsAllowed
    @State private var expirySeconds = NoteDefaults.storedExpirySeconds
    @State private var autoHideSeconds = NoteDefaults.storedAutoHideSeconds
    @State private var noSelect = NoteDefaults.storedNoSelect

    private let maxKeys = 8

    @State private var mode: NoteKind = .simple

    // Simple
    @State private var text = ""
    @State private var usePassword = false
    @State private var password = ""
    @State private var passwordConfirm = ""

    // Double bottom
    @State private var compartments: [Compartment] = [Compartment(), Compartment()]

    // Split key
    @State private var splitText = ""
    @State private var splitN = 3
    @State private var splitT = 2
    @State private var splitPerKeyPassphrase = false
    @State private var splitKeyPasswords: [String] = Array(repeating: "", count: 8)

    // Shared options
    @State private var noteLabel = ""
    @State private var receiptEnabled = NoteDefaults.storedReceiptEnabled
    // Per note only, never stored as a default.
    @State private var instantOpen = false
    // Only offered while saved copies are on in Settings. Starts off for
    // every fresh form, because senders often paste passwords: keeping a
    // copy is a choice made per note. Double bottom notes are never saved.
    @State private var saveCopy = false
    @State private var scheduleEnabled = false
    @State private var scheduleDate = Date().addingTimeInterval(3_600)
    @State private var showingOptions = false
    @State private var showingClearConfirm = false
    @State private var creating = false
    @State private var errorMessage: String?
    @State private var created: CreatedNote?
    #if DEBUG
    @State private var demoApplied = false
    #endif

    private let maxChars = BurnPonyLimits.maxNoteCharacters

    // MARK: - Validation

    private var overLimit: Bool {
        switch mode {
        case .simple: return text.count > maxChars
        case .split: return splitText.count > maxChars
        case .decoy: return compartments.contains { $0.text.count > maxChars }
        }
    }

    private var passwordProblem: String? {
        guard usePassword else { return nil }
        let canonical = BurnPonyCrypto.canonicalPassword(password)
        if canonical.isEmpty { return String(localized: "Passphrase is empty.") }
        if canonical != BurnPonyCrypto.canonicalPassword(passwordConfirm) {
            return String(localized: "Passphrases do not match.")
        }
        return nil
    }

    private var decoyProblem: String? {
        let filled = compartments.filter { !$0.text.isEmpty }
        if filled.count < 2 { return String(localized: "Add at least two compartments with text.") }
        if filled.contains(where: { BurnPonyCrypto.canonicalPassword($0.password).isEmpty }) {
            return String(localized: "Every compartment needs its own passphrase.")
        }
        let pws = filled.map { BurnPonyCrypto.canonicalPassword($0.password) }
        if Set(pws).count != pws.count { return String(localized: "Each compartment needs a different passphrase.") }
        return nil
    }

    private var splitProblem: String? {
        if !(splitT >= 2 && splitT <= splitN) {
            return String(localized: "Required keys must be between 2 and the total.")
        }
        return nil
    }

    private var canCreate: Bool {
        if creating || overLimit { return false }
        switch mode {
        case .simple: return !text.isEmpty && passwordProblem == nil
        case .decoy: return decoyProblem == nil
        case .split: return !splitText.isEmpty && splitProblem == nil
        }
    }

    private var currentEmpty: Bool {
        switch mode {
        case .simple: return text.isEmpty
        case .split: return splitText.isEmpty
        case .decoy: return compartments.allSatisfy { $0.text.isEmpty }
        }
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ZStack {
                BurnPonyTheme.background.ignoresSafeArea()
                VStack(spacing: 14) {
                    Picker("Note type", selection: $mode) {
                        Text("Simple").tag(NoteKind.simple)
                        Text("Double bottom").tag(NoteKind.decoy)
                        Text("Split key").tag(NoteKind.split)
                    }
                    .pickerStyle(.segmented)

                    switch mode {
                    case .simple:
                        VStack(spacing: 14) { simpleEditor; optionChips }
                    case .decoy:
                        ScrollView { VStack(spacing: 12) { decoyEditor; optionChips } }
                    case .split:
                        ScrollView { VStack(spacing: 12) { splitEditor; optionChips } }
                    }

                    createButton
                }
                .padding(16)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("composeScreen")
            .navigationTitle("New Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        if !currentEmpty {
                            showingClearConfirm = true
                        }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .tint(BurnPonyTheme.ember)
                    .disabled(currentEmpty)
                    .accessibilityLabel(Text("Clear"))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Options") { showingOptions = true }
                        .tint(BurnPonyTheme.ember)
                }
            }
            .confirmationDialog("Clear this note?", isPresented: $showingClearConfirm, titleVisibility: .visible) {
                Button("Clear", role: .destructive) { clearCurrent() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The text cannot be recovered.")
            }
            .sheet(isPresented: $showingOptions) { optionsSheet }
            .sheet(item: $created) { note in
                ResultView(note: note) { resetForm() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .bpDeviceTokenReceived)) { _ in
                Task { await PushManager.registerPendingNotes(context: modelContext) }
            }
            .onChange(of: splitN) { _, newN in
                if splitT > newN { splitT = newN }
            }
            .onChange(of: receiptEnabled) { _, on in
                // A receipt has to be disclosed before the note opens.
                if on { instantOpen = false }
            }
            .onChange(of: defaultViewsAllowed) { _, value in viewsAllowed = value }
            .onChange(of: defaultExpirySeconds) { _, value in expirySeconds = value }
            .onChange(of: defaultAutoHideSeconds) { _, value in autoHideSeconds = value }
            .onChange(of: defaultNoSelect) { _, value in noSelect = value }
            .onChange(of: defaultReceiptEnabled) { _, value in receiptEnabled = value }
            #if DEBUG
            .task { await applyDemoState() }
            #endif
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

    // MARK: - Editors

    private var simpleEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            BurnPonyTextView(text: $text)
                .padding(6)
                .background(BurnPonyTheme.fieldBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(BurnPonyTheme.line, lineWidth: 1))
            Text("\(text.count) / \(maxChars)")
                .font(.caption)
                .foregroundStyle(overLimit ? BurnPonyTheme.danger : BurnPonyTheme.dim)
        }
    }

    private var decoyEditor: some View {
        VStack(spacing: 12) {
            Text("Each compartment has its own passphrase. Handing over one passphrase reveals only that compartment; no one can prove the others exist.")
                .font(.caption)
                .foregroundStyle(BurnPonyTheme.dim)
                .frame(maxWidth: .infinity, alignment: .leading)

            ForEach(Array(compartments.enumerated()), id: \.element.id) { item in
                VStack(alignment: .leading, spacing: 8) {
                    Text(compartmentTag(item.offset))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BurnPonyTheme.ember)
                    TextField("Message", text: $compartments[item.offset].text, axis: .vertical)
                        .lineLimit(2...6)
                        .padding(10)
                        .background(BurnPonyTheme.fieldBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    SecureField("Passphrase for this compartment", text: $compartments[item.offset].password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(10)
                        .background(BurnPonyTheme.fieldBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .padding(12)
                .background(BurnPonyTheme.panel)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            if compartments.count < BurnPonyCryptoV2.decoySlots {
                Button {
                    compartments.append(Compartment())
                } label: {
                    Label("Add a compartment", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BurnPonyTheme.ember)
                }
            }

            if let problem = decoyProblem, !currentEmpty {
                Text(problem).font(.caption).foregroundStyle(BurnPonyTheme.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var splitEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Note", text: $splitText, axis: .vertical)
                .lineLimit(4...12)
                .padding(10)
                .background(BurnPonyTheme.fieldBackground)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Text("\(splitText.count) / \(maxChars)")
                .font(.caption)
                .foregroundStyle(overLimit ? BurnPonyTheme.danger : BurnPonyTheme.dim)

            VStack(spacing: 10) {
                Stepper("Total keys: \(splitN)", value: $splitN, in: 2...maxKeys)
                Stepper("Keys required: \(splitT)", value: $splitT, in: 2...max(2, splitN))
                Toggle("Protect each key with a passphrase", isOn: $splitPerKeyPassphrase)
            }
            .padding(12)
            .background(BurnPonyTheme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            if splitPerKeyPassphrase {
                VStack(spacing: 8) {
                    ForEach(Array(0..<splitN), id: \.self) { i in
                        SecureField("Passphrase for key \(i + 1) (optional)", text: $splitKeyPasswords[i])
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(10)
                            .background(BurnPonyTheme.fieldBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
            }

            Text("Any \(splitT) of \(splitN) keys, combined in the viewer, open the note.")
                .font(.caption)
                .foregroundStyle(BurnPonyTheme.dim)
        }
    }

    private func compartmentTag(_ i: Int) -> String {
        switch i {
        case 0: return String(localized: "Decoy (what you would hand over)")
        case 1: return String(localized: "Real message")
        default: return String(localized: "Deeper message")
        }
    }

    // MARK: - Chips and options

    private var optionChips: some View {
        HStack(spacing: 10) {
            chip(icon: "eye", label: Text("Views: \(effectiveViews)"))
            chip(icon: "clock", label: Text(LocalizedStringKey(
                NoteDefaults.expiryChoices.first { $0.1 == expirySeconds }?.0 ?? "Custom")))
            if autoHideSeconds > 0 { badge("timer") }
            if scheduleEnabled { badge("calendar.badge.clock") }
            if mode == .simple && usePassword { badge("key.fill") }
            if receiptEnabled { badge("bell.fill") }
            if instantOpen && !receiptEnabled && mode != .split { badge("bolt.fill") }
            if mode == .simple && noSelect { badge("hand.raised.slash.fill") }
            if willSaveCopy { badge("doc.text") }
            Spacer(minLength: 0)
        }
    }

    /// Whether a successful create will keep an encrypted copy of the text.
    private var willSaveCopy: Bool {
        savedCopiesEnabled && saveCopy && mode != .decoy
    }

    private var effectiveViews: Int {
        mode == .decoy ? max(viewsAllowed, 2) : viewsAllowed
    }

    private func chip(icon: String, label: Text) -> some View {
        Button { showingOptions = true } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(BurnPonyTheme.ember)
                label.foregroundStyle(BurnPonyTheme.ink)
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
                    SelfDestructRows(viewsAllowed: $viewsAllowed,
                                     expirySeconds: $expirySeconds,
                                     autoHideSeconds: $autoHideSeconds)
                    if mode == .decoy {
                        Text("Double-bottom notes use at least two views, so a compartment can be opened under pressure and another retrieved later.")
                            .font(.caption)
                            .foregroundStyle(BurnPonyTheme.dim)
                    }
                }
                if mode == .simple {
                    Section {
                        Toggle("Require a passphrase", isOn: $usePassword)
                        if usePassword {
                            SecureField("Passphrase", text: $password)
                            SecureField("Confirm passphrase", text: $passwordConfirm)
                            if let problem = passwordProblem {
                                Text(problem).font(.caption).foregroundStyle(BurnPonyTheme.danger)
                            }
                        }
                    } header: {
                        Text("Second factor")
                    } footer: {
                        Text("Share the passphrase through a different channel than the link. It never leaves this device except inside the encryption.")
                    }
                }
                Section {
                    Toggle("Read receipt", isOn: $receiptEnabled)
                } footer: {
                    Text("You get a notification-style record when the note is opened. The recipient is told this before they reveal the note. BurnPony does not do silent read tracking.")
                }
                if mode != .split {
                    Section {
                        Toggle("Open immediately", isOn: $instantOpen)
                            .disabled(receiptEnabled)
                    } footer: {
                        VStack(alignment: .leading, spacing: 6) {
                            if receiptEnabled {
                                Text("Not available with a read receipt. The recipient has to be told about the receipt before the note opens.")
                            } else {
                                Text("The note opens as soon as the link is visited, with no confirmation screen. Some email scanners and link previews visit links automatically and can burn the note before the recipient sees it.")
                                if (mode == .simple && usePassword) || mode == .decoy {
                                    Text("The view is used as soon as the link opens, before the passphrase is entered.")
                                }
                            }
                        }
                    }
                }
                Section {
                    Toggle("Schedule when it opens", isOn: $scheduleEnabled)
                    if scheduleEnabled {
                        DatePicker("Available after", selection: $scheduleDate,
                                   in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    }
                } header: {
                    Text("Availability")
                } footer: {
                    Text("The note stays hidden, looking like it does not exist, until this time. It must be before the note expires.")
                }
                if mode == .simple {
                    Section {
                        Toggle("Discourage copying", isOn: $noSelect)
                    } header: {
                        Text("Copying")
                    } footer: {
                        Text("Turns off text selection in the viewer and hides its copy button, and tells the recipient the sender asked for it. It is a speed bump, not protection: a screenshot or a photo of the screen still works.")
                    }
                }
                if savedCopiesEnabled {
                    Section {
                        Toggle("Keep a copy on this device",
                               isOn: mode == .decoy ? Binding<Bool>.constant(false) : $saveCopy)
                            .disabled(mode == .decoy)
                    } footer: {
                        if mode == .decoy {
                            Text("Double bottom notes are never saved. A copy on your phone would prove the hidden compartment exists.")
                        }
                    }
                }
                Section {
                    TextField("Label (optional)", text: $noteLabel)
                } header: {
                    Text("Label")
                } footer: {
                    Text("The label stays on this device and appears in Sent Notes and notifications. It is never sent to the server.")
                }
            }
            .accessibilityIdentifier("optionsSheet")
            .navigationTitle("Note Options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showingOptions = false }
                        .tint(BurnPonyTheme.ember)
                }
            }
        }
        // The options screenshot opens full height so the read receipt row is
        // in frame. DemoMode.screen is always nil in Release.
        .presentationDetents(DemoMode.screen == .options ? [.large] : [.medium, .large])
    }

    // MARK: - Create

    /// Seconds until the scheduled open time, or nil when unscheduled or the
    /// time has already passed. Mirrors the server's optional `available_in`.
    private var scheduledAvailableIn: Int? {
        guard scheduleEnabled else { return nil }
        let seconds = Int(scheduleDate.timeIntervalSinceNow)
        return seconds >= 1 ? seconds : nil
    }

    private func create() async {
        creating = true
        defer { creating = false }
        let availableIn = scheduledAvailableIn
        if let availableIn, availableIn >= expirySeconds {
            errorMessage = String(localized: "The open time must be before the note expires.")
            return
        }
        let api = BurnPonyAPI(baseURL: serverBaseURL)
        do {
            switch mode {
            case .simple: try await createSimple(api, availableIn: availableIn)
            case .decoy: try await createDecoy(api, availableIn: availableIn)
            case .split: try await createSplit(api, availableIn: availableIn)
            }
        } catch let error as BurnPonyAPIError {
            errorMessage = error.errorDescription
        } catch is BurnPonyCryptoError {
            errorMessage = String(localized: "Encryption failed. Check the note and try again.")
        } catch {
            errorMessage = String(localized: "Something went wrong. Try again.")
        }
    }

    private func createSimple(_ api: BurnPonyAPI, availableIn: Int?) async throws {
        let effectivePassword = usePassword ? BurnPonyCrypto.canonicalPassword(password) : nil
        let noteText = text
        let result = try BurnPonyCrypto.encryptNote(
            text: noteText, autoHideSeconds: autoHideSeconds, password: effectivePassword, noSelect: noSelect)
        let response = try await api.createNote(
            envelope: result.envelope, viewsAllowed: viewsAllowed, expiresIn: expirySeconds, receiptEnabled: receiptEnabled, availableIn: availableIn)
        let link = BurnPonyCrypto.shareLink(
            baseURL: serverBaseURL, noteID: response.id, fragmentKey: result.fragmentKey,
            hasPassword: usePassword, hasReceipt: receiptEnabled, instantOpen: instantOpen)
        await finishCreation(response: response, viewsUsed: viewsAllowed, hasPassword: usePassword,
                             noteKind: "simple", kind: .simple,
                             links: [CreatedLink(label: nil, url: link, hasPassword: usePassword)],
                             copyText: noteText)
    }

    private func createDecoy(_ api: BurnPonyAPI, availableIn: Int?) async throws {
        let comps = compartments
            .map { (text: $0.text, password: $0.password) }
            .filter { !$0.text.isEmpty }
        let (envelope, fragmentKey) = try BurnPonyComposeV2.decoy(compartments: comps, autoHideSeconds: autoHideSeconds)
        let views = effectiveViews
        let response = try await api.createNote(
            slottedEnvelope: envelope, viewsAllowed: views, expiresIn: expirySeconds, receiptEnabled: receiptEnabled, availableIn: availableIn)
        let link = BurnPonyCrypto.shareLink(
            baseURL: serverBaseURL, noteID: response.id, fragmentKey: fragmentKey,
            hasPassword: true, hasReceipt: receiptEnabled, instantOpen: instantOpen)
        await finishCreation(response: response, viewsUsed: views, hasPassword: true,
                             noteKind: "decoy", kind: .decoy,
                             links: [CreatedLink(label: nil, url: link, hasPassword: true)],
                             copyText: nil)
    }

    private func createSplit(_ api: BurnPonyAPI, availableIn: Int?) async throws {
        let n = splitN
        let t = splitT
        let noteText = splitText
        let passwords: [String?] = splitPerKeyPassphrase
            ? (0..<n).map { splitKeyPasswords[$0].isEmpty ? nil : splitKeyPasswords[$0] }
            : Array(repeating: nil, count: n)
        let (envelope, fragments) = try BurnPonyComposeV2.threshold(
            text: noteText, autoHideSeconds: autoHideSeconds, t: t, n: n, passwords: passwords)
        let response = try await api.createNote(
            envelope: envelope, viewsAllowed: viewsAllowed, expiresIn: expirySeconds, receiptEnabled: receiptEnabled, availableIn: availableIn)
        let links = fragments.enumerated().map { index, fragment in
            CreatedLink(
                label: String(localized: "Key \(index + 1)"),
                url: BurnPonyComposeV2.shareLink(baseURL: serverBaseURL, noteID: response.id, fragment: fragment),
                hasPassword: passwords[index] != nil)
        }
        let anyKeyPassword = passwords.contains { $0 != nil }
        await finishCreation(response: response, viewsUsed: viewsAllowed, hasPassword: anyKeyPassword,
                             noteKind: "split", kind: .split, links: links,
                             copyText: noteText)
    }

    private func finishCreation(response: CreateNoteResponse, viewsUsed: Int, hasPassword: Bool,
                                noteKind: String, kind: NoteKind, links: [CreatedLink],
                                copyText: String?) async {
        let expiresAt = BurnPonyAPI.iso8601(response.expiresAt) ?? Date().addingTimeInterval(Double(expirySeconds))
        let availableAt = BurnPonyAPI.iso8601(response.availableAt)
        let trimmedLabel = noteLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = SentNote(
            id: response.id, managementToken: response.managementToken, serverBaseURL: serverBaseURL,
            createdAt: Date(), expiresAt: expiresAt, viewsAllowed: viewsUsed, receiptEnabled: receiptEnabled,
            hasPassword: hasPassword, autoHideSeconds: autoHideSeconds,
            label: trimmedLabel.isEmpty ? nil : trimmedLabel, noteKind: noteKind)
        // Saved copy: only the typed text, never links, keys, shares or
        // passphrases, and never for double bottom notes, where a stored
        // copy would prove the hidden compartment exists. Sealing uses only
        // the public key, so it never prompts; a Keychain failure leaves the
        // note created without a copy.
        if let copyText, kind != .decoy, savedCopiesEnabled, saveCopy {
            record.savedCopy = try? SavedCopyCrypto.sealWithDeviceKey(copyText, noteID: response.id)
        }
        modelContext.insert(record)
        if !trimmedLabel.isEmpty { LabelStore.set(label: trimmedLabel, for: response.id) }
        await MainActor.run {
            _ = UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        created = CreatedNote(id: response.id, kind: kind, links: links, expiresAt: expiresAt, availableAt: availableAt)
        if receiptEnabled {
            PushManager.requestAuthorizationAndRegister()
            await PushManager.registerPendingNotes(context: modelContext)
        }
    }

    // MARK: - Reset

    private func clearCurrent() {
        switch mode {
        case .simple: text = ""
        case .split: splitText = ""
        case .decoy: compartments = [Compartment(), Compartment()]
        }
    }

    private func resetForm() {
        text = ""
        splitText = ""
        compartments = [Compartment(), Compartment()]
        splitKeyPasswords = Array(repeating: "", count: maxKeys)
        splitPerKeyPassphrase = false
        noteLabel = ""
        password = ""
        passwordConfirm = ""
        usePassword = false
        instantOpen = false
        scheduleEnabled = false
        saveCopy = false
        loadDefaults()
        created = nil
    }

    /// Per-note options start from the stored defaults. Passphrases are
    /// never part of the defaults.
    private func loadDefaults() {
        viewsAllowed = defaultViewsAllowed
        expirySeconds = defaultExpirySeconds
        autoHideSeconds = defaultAutoHideSeconds
        noSelect = defaultNoSelect
        receiptEnabled = defaultReceiptEnabled
    }

    #if DEBUG
    // MARK: - Screenshot demo (DEBUG only)

    /// Fills the form for an App Store screenshot run (-demoScreen, see
    /// Demo/DemoMode.swift). Per-note options are set here instead of read
    /// from the stored defaults, so every simulator and every language shows
    /// the same chips. Nothing is sent: the share screen gets a locally built
    /// note.
    private func applyDemoState() async {
        guard !demoApplied, let screen = DemoMode.screen else { return }
        demoApplied = true
        let content = DemoMode.content
        viewsAllowed = 1
        expirySeconds = 86_400
        autoHideSeconds = 0
        noSelect = false
        receiptEnabled = true
        instantOpen = false
        usePassword = false
        scheduleEnabled = false
        saveCopy = false
        switch screen {
        case .compose:
            mode = .simple
            text = content.secret
        case .doubleBottom:
            mode = .decoy
            compartments = [
                Compartment(text: content.decoy, password: DemoMode.decoyPassphrase),
                Compartment(text: content.real, password: DemoMode.realPassphrase),
            ]
        case .options:
            mode = .simple
            text = content.secret
            noteLabel = content.labels[0]
            // Present once the tab is on screen; a sheet requested in the
            // same pass as the first frame can be dropped.
            try? await Task.sleep(for: .milliseconds(600))
            showingOptions = true
        case .share:
            mode = .simple
            text = content.secret
            try? await Task.sleep(for: .milliseconds(600))
            created = DemoMode.createdNote()
        case .sent:
            break
        }
    }
    #endif
}
