//
//  SentNotesView.swift
//  BurnPony
//

import SwiftUI
import SwiftData

struct SentNotesView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SentNote.createdAt, order: .reverse) private var notes: [SentNote]

    @State private var burnTarget: SentNote?
    @State private var expiryTarget: SentNote?
    @State private var showingClearInactive = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                BurnPonyTheme.background.ignoresSafeArea()
                if notes.isEmpty {
                    ContentUnavailableView(
                        "No sent notes",
                        systemImage: "flame",
                        description: Text("Notes you create appear here with live status. Only the note ID and a management token are stored on this device, never the note text.")
                    )
                } else {
                    List {
                        ForEach(notes) { note in
                            SentNoteRow(note: note)
                                .listRowBackground(BurnPonyTheme.panel)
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
                                }
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .refreshable { await refreshAll() }
                }
            }
            .navigationTitle("Sent Notes")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if !inactiveNotes.isEmpty {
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
                Text("Removes all burned and expired notes from this device. The server copies are already gone.")
            }
            .task { await refreshAll() }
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
        await PushManager.registerPendingNotes(context: modelContext)

        // Skip everything that cannot change: burned and gone notes are
        // final, and a locally expired note is authoritatively gone because
        // the management token exists only on this device, so nothing else
        // can ever extend its expiry. What remains is fetched concurrently,
        // so a full refresh costs one round trip regardless of list size
        // (Diego measured the old serial loop at seconds for 12 notes).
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

    private var inactiveNotes: [SentNote] {
        notes.filter { $0.burned || $0.goneFromServer }
    }

    private func clearInactive() {
        for note in inactiveNotes {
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
