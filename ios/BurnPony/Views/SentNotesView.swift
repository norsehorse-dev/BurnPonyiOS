//
//  SentNotesView.swift
//  BurnPony
//

import SwiftUI
import SwiftData
import LocalAuthentication

/// Decrypted saved copy, held only while its sheet is open.
private struct OpenedCopy: Identifiable {
    let id: String
    let text: String
}

struct SentNotesView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SentNote.createdAt, order: .reverse) private var notes: [SentNote]

    @State private var burnTarget: SentNote?
    @State private var expiryTarget: SentNote?
    @State private var showingClearInactive = false
    @State private var errorMessage: String?
    @State private var openedCopy: OpenedCopy?

    var body: some View {
        NavigationStack {
            ZStack {
                BurnPonyTheme.background.ignoresSafeArea()
                if notes.isEmpty {
                    ContentUnavailableView(
                        "No sent notes",
                        systemImage: "flame",
                        description: Text("Notes you create appear here with live status. Only the note ID and a management token are stored on this device. The note text is kept only if you choose to keep a copy.")
                    )
                } else {
                    List {
                        ForEach(notes) { note in
                            SentNoteRow(note: note)
                                .listRowBackground(BurnPonyTheme.panel)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    // Tapping a row that holds a saved copy opens it.
                                    // The leading swipe stays as a second way in.
                                    if note.savedCopy != nil {
                                        Task { await openSavedCopy(note) }
                                    }
                                }
                                .swipeActions(edge: .trailing) {
                                    if note.burned || note.goneFromServer {
                                        Button(role: .destructive) {
                                            LabelStore.remove(for: note.id)
                                            modelContext.delete(note)
                                        } label: {
                                            Label("Remove", systemImage: "trash")
                                        }
                                    } else {
                                        Button {
                                            burnTarget = note
                                        } label: {
                                            Label("Burn", systemImage: "flame.fill")
                                        }
                                        .tint(BurnPonyTheme.danger)
                                    }
                                }
                                .swipeActions(edge: .leading) {
                                    if !note.burned && !note.goneFromServer {
                                        Button {
                                            expiryTarget = note
                                        } label: {
                                            Label("Change Expiry", systemImage: "clock.arrow.circlepath")
                                        }
                                        .tint(BurnPonyTheme.ember)
                                    }
                                    // Offered on burned and expired notes too:
                                    // rereading after the burn is the point.
                                    if note.savedCopy != nil {
                                        Button {
                                            Task { await openSavedCopy(note) }
                                        } label: {
                                            Label("Show saved copy", systemImage: "doc.text")
                                        }
                                        .tint(BurnPonyTheme.active)
                                    }
                                }
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .refreshable { await refreshAll() }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("sentScreen")
            .navigationTitle("Sent Notes")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if !clearableNotes.isEmpty {
                        Button("Clear Inactive") { showingClearInactive = true }
                            .tint(BurnPonyTheme.dim)
                    }
                }
            }
            .confirmationDialog(
                "Clear inactive notes?",
                isPresented: $showingClearInactive,
                titleVisibility: .visible
            ) {
                Button("Remove", role: .destructive) { clearInactive() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(verbatim: clearInactiveMessage)
            }
            .task { await refreshAll() }
            .onAppear { SavedCopyRetention.purgeExpired(in: modelContext) }
            .sheet(item: $openedCopy) { copy in
                SavedCopySheet(text: copy.text) {
                    if let note = notes.first(where: { $0.id == copy.id }) {
                        note.savedCopy = nil
                        try? modelContext.save()
                    }
                    openedCopy = nil
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .bpNoteOpenedPush)) { _ in
                Task { await refreshAll() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .bpDeviceTokenReceived)) { _ in
                Task { await PushManager.registerPendingNotes(context: modelContext) }
            }
            .confirmationDialog(
                "Burn this note now?",
                isPresented: .init(get: { burnTarget != nil }, set: { if !$0 { burnTarget = nil } }),
                titleVisibility: .visible
            ) {
                Button("Burn Note", role: .destructive) {
                    if let note = burnTarget {
                        Task { await burn(note) }
                    }
                }
                Button("Cancel", role: .cancel) { burnTarget = nil }
            } message: {
                Text("The encrypted note is deleted from the server immediately. Anyone opening the link afterward sees only that the note is unavailable.")
            }
            .confirmationDialog(
                "New expiration",
                isPresented: .init(get: { expiryTarget != nil }, set: { if !$0 { expiryTarget = nil } }),
                titleVisibility: .visible
            ) {
                ForEach(Self.expiryChoices, id: \.1) { choice in
                    Button(LocalizedStringKey(choice.0)) {
                        if let note = expiryTarget {
                            Task { await changeExpiry(note: note, seconds: choice.1) }
                        }
                    }
                }
                Button("Cancel", role: .cancel) { expiryTarget = nil }
            } message: {
                Text("Counted from now.")
            }
            .alert("Problem", isPresented: .init(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func refreshAll() async {
        #if DEBUG
        // Screenshot runs show the seeded rows exactly as seeded: no status
        // polling and no push registration against the server.
        if DemoMode.isActive { return }
        #endif
        await PushManager.registerPendingNotes(context: modelContext)

        // Skip everything that cannot change: burned and gone notes are
        // final, and a locally expired note is authoritatively gone because
        // the management token exists only on this device, so nothing else
        // can ever extend its expiry. What remains is fetched concurrently,
        // so a full refresh costs one round trip regardless of list size
        // (a tester measured the old serial loop at seconds for 12 notes).
        let now = Date()
        var activeNotes: [SentNote] = []
        for note in notes {
            if note.burned || note.goneFromServer { continue }
            if note.expiresAt < now {
                note.goneFromServer = true
                continue
            }
            activeNotes.append(note)
        }
        if activeNotes.isEmpty { return }

        let inputs = activeNotes.map { ($0.id, $0.managementToken, $0.serverBaseURL) }
        let results = await withTaskGroup(
            of: (String, Result<NoteStatusResponse, BurnPonyAPIError>).self
        ) { group in
            for (id, token, base) in inputs {
                group.addTask {
                    do {
                        let status = try await BurnPonyAPI(baseURL: base)
                            .noteStatus(id: id, managementToken: token)
                        return (id, .success(status))
                    } catch let error as BurnPonyAPIError {
                        return (id, .failure(error))
                    } catch {
                        return (id, .failure(.badResponse))
                    }
                }
            }
            var collected: [String: Result<NoteStatusResponse, BurnPonyAPIError>] = [:]
            for await (id, result) in group {
                collected[id] = result
            }
            return collected
        }

        for note in activeNotes {
            switch results[note.id] {
            case .success(let status):
                note.viewsUsed = status.viewsUsed
                note.burned = status.burned
                note.receiptTimes = status.receipts.compactMap { BurnPonyAPI.iso8601($0) }
                if let expires = BurnPonyAPI.iso8601(status.expiresAt) {
                    note.expiresAt = expires
                }
            case .failure(.notFound):
                note.goneFromServer = true
            case .failure, .none:
                // Offline or transient: keep last known status.
                break
            }
        }
    }

    private func burn(_ note: SentNote) async {
        let api = BurnPonyAPI(baseURL: note.serverBaseURL)
        do {
            try await api.burnNote(id: note.id, managementToken: note.managementToken)
            note.burned = true
        } catch BurnPonyAPIError.notFound {
            note.goneFromServer = true
        } catch let error as BurnPonyAPIError {
            errorMessage = error.errorDescription
        } catch {
            errorMessage = String(localized: "Could not burn the note. Try again.")
        }
        burnTarget = nil
    }

    /// The Secure Enclave key use is the lock: decrypting makes the system
    /// ask for Face ID, Touch ID or the passcode, and nothing opens without
    /// it. Runs off the main thread because the decrypt call blocks while
    /// the prompt is up.
    private func openSavedCopy(_ note: SentNote) async {
        guard let sealed = note.savedCopy else { return }
        let noteID = note.id
        var policyError: NSError?
        if !LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &policyError),
           policyError?.code == LAError.Code.passcodeNotSet.rawValue {
            errorMessage = String(localized: "Set a passcode to open saved copies.")
            return
        }
        let reason = String(localized: "Unlock to read the saved copy")
        let result: Result<String, Error> = await Task.detached(priority: .userInitiated) {
            Result { try SavedCopyCrypto.openWithDeviceKey(sealed, noteID: noteID, reason: reason) }
        }.value
        switch result {
        case .success(let text):
            openedCopy = OpenedCopy(id: noteID, text: text)
        case .failure(let error):
            if let copyError = error as? SavedCopyError, copyError == .cancelled { return }
            errorMessage = String(localized: "This copy can't be opened on this device.")
        }
    }

    private var inactiveNotes: [SentNote] {
        notes.filter { $0.burned || $0.goneFromServer }
    }

    /// Clear Inactive skips notes with a saved copy: removing them would
    /// silently destroy the copies the feature exists to keep. Per-row
    /// Remove still deletes a record and its copy.
    private var clearableNotes: [SentNote] {
        inactiveNotes.filter { $0.savedCopy == nil }
    }

    private var clearInactiveMessage: String {
        let base = String(localized: "Removes all burned and expired notes from this device. The server copies are already gone.")
        guard inactiveNotes.contains(where: { $0.savedCopy != nil }) else { return base }
        return base + " " + String(localized: "Notes with a saved copy are kept. Delete a copy from the note itself.")
    }

    private func clearInactive() {
        for note in clearableNotes {
            LabelStore.remove(for: note.id)
            modelContext.delete(note)
        }
    }

    private static let expiryChoices: [(String, Int)] = [
        ("5 minutes", 300), ("15 minutes", 900), ("30 minutes", 1_800),
        ("1 hour", 3_600), ("8 hours", 28_800), ("1 day", 86_400),
        ("3 days", 259_200), ("7 days", 604_800), ("30 days", 2_592_000),
    ]

    private func changeExpiry(note: SentNote, seconds: Int) async {
        let api = BurnPonyAPI(baseURL: note.serverBaseURL)
        do {
            note.expiresAt = try await api.updateExpiry(
                id: note.id,
                managementToken: note.managementToken,
                expiresIn: seconds
            )
        } catch BurnPonyAPIError.notFound {
            note.goneFromServer = true
        } catch let error as BurnPonyAPIError {
            errorMessage = error.errorDescription
        } catch {
            errorMessage = String(localized: "Could not change the expiration. Try again.")
        }
        expiryTarget = nil
    }
}

struct SentNoteRow: View {
    let note: SentNote

    private var stateLabel: (String, Color) {
        if note.goneFromServer { return (String(localized: "Expired or removed"), BurnPonyTheme.dim) }
        if note.burned { return (String(localized: "Burned"), BurnPonyTheme.danger) }
        return (String(localized: "Active"), BurnPonyTheme.active)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    if let label = note.label, !label.isEmpty {
                        Text(label)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BurnPonyTheme.ink)
                        Text(note.createdAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(BurnPonyTheme.dim)
                    } else {
                        Text(note.createdAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.subheadline)
                            .foregroundStyle(BurnPonyTheme.ink)
                    }
                }
                Spacer()
                Text(stateLabel.0)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(stateLabel.1)
            }
            HStack(spacing: 12) {
                Label("\(note.viewsUsed)/\(note.viewsAllowed)", systemImage: "eye")
                if !note.burned && !note.goneFromServer {
                    Label(note.expiresAt.formatted(.relative(presentation: .named)), systemImage: "clock")
                }
                if note.hasPassword { Image(systemName: "key.fill") }
                if note.autoHideSeconds > 0 { Image(systemName: "timer") }
                if note.savedCopy != nil {
                    // Visible text, not just an icon, so the row reads as
                    // something to tap.
                    Label("Saved copy", systemImage: "doc.text")
                        .foregroundStyle(BurnPonyTheme.active)
                }
            }
            .font(.caption)
            .foregroundStyle(BurnPonyTheme.dim)
            if note.receiptEnabled {
                if note.receiptTimes.isEmpty {
                    Label("No opens yet", systemImage: "bell")
                        .font(.caption)
                        .foregroundStyle(BurnPonyTheme.dim)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(note.receiptTimes, id: \.self) { time in
                            Label("Opened \(time.formatted(date: .abbreviated, time: .shortened))", systemImage: "bell.fill")
                                .font(.caption)
                                .foregroundStyle(BurnPonyTheme.ember)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// Shows a decrypted saved copy. The text is dropped from the view whenever
/// the scene is not active, so the app switcher snapshot never holds it.
private struct SavedCopySheet: View {
    let text: String
    let onDelete: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                BurnPonyTheme.background.ignoresSafeArea()
                VStack(spacing: 16) {
                    ScrollView {
                        if scenePhase == .active {
                            Text(text)
                                .textSelection(.enabled)
                                .foregroundStyle(BurnPonyTheme.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                        }
                    }
                    .background(BurnPonyTheme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    Button(role: .destructive) {
                        onDelete()
                    } label: {
                        Text("Delete saved copy")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .tint(BurnPonyTheme.danger)
                    .buttonStyle(.bordered)
                }
                .padding(16)
            }
            .navigationTitle("Saved copy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .tint(BurnPonyTheme.ember)
                }
            }
        }
    }
}
