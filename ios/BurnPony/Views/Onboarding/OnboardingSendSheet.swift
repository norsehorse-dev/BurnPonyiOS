//
//  OnboardingSendSheet.swift
//  BurnPony
//
//  The live step of the first-run walkthrough. This is a real send: the
//  text is encrypted with the same BurnPonyCrypto path ComposeView uses,
//  uploaded to the same relay, and recorded as a real SentNote so it shows
//  up in the Sent tab with a working burn button.
//
//  The tour deliberately fixes the note options rather than exposing them:
//    • one view          — the burn is immediate and observable
//    • five minutes      — a forgotten tour note cannot linger
//    • no passphrase     — a second factor chosen before the concept has
//                          been explained is a passphrase nobody remembers
//    • no read receipt   — receipts trigger a push permission prompt, and
//                          asking for notification permission inside a
//                          tutorial is exactly the pattern that trains
//                          people to deny it
//
//  Those choices are stated in the sheet, not hidden. Slide 2 already told
//  the user the options exist; this step is about proving the pipeline.
//
//  Note it does NOT write to the defaultViewsAllowed / defaultExpirySeconds
//  / defaultAutoHideSeconds AppStorage keys. The walkthrough must not leave
//  a five-minute expiry as the user's remembered default.
//

import SwiftUI
import SwiftData
import UIKit

struct OnboardingSendSheet: View {
    let onSent: () -> Void
    let onDismiss: () -> Void

    @Environment(\.modelContext) private var modelContext
    @AppStorage("serverBaseURL") private var serverBaseURL = BurnPonyAPI.defaultBaseURL

    @State private var text = ""
    @State private var creating = false
    @State private var created: CreatedNote?
    @State private var errorMessage: String?
    @State private var copied = false

    /// Fixed tour options. See the header note for why these are not pickers.
    private let tourViewsAllowed = 1
    private let tourExpirySeconds = 300
    private let tourAutoHideSeconds = 0

    private var canCreate: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && text.count <= BurnPonyLimits.maxNoteCharacters
            && !creating
    }

    var body: some View {
        NavigationStack {
            ZStack {
                BurnPonyTheme.background.ignoresSafeArea()
                if let note = created {
                    ScrollView { resultCard(note) }
                } else {
                    composeCard
                }
            }
            .navigationTitle(created == nil ? "Your first note" : "It is live")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if created == nil {
                        Button("Cancel") { onDismiss() }
                            .tint(BurnPonyTheme.dim)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if created != nil {
                        Button("Done") { onSent() }
                            .tint(BurnPonyTheme.ember)
                            .fontWeight(.semibold)
                    }
                }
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
        .preferredColorScheme(.dark)
        // Once the note exists, Done is the only way out - same rule as
        // ResultView. A swipe-dismiss here would leave the pager thinking
        // nothing had been sent and invite a second real note.
        .interactiveDismissDisabled(creating || created != nil)
    }

    // MARK: - Compose state

    private var composeCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Write something you would not want sitting in a chat history. It gets encrypted on this device before anything is uploaded.")
                .font(.callout)
                .foregroundStyle(BurnPonyTheme.dim)

            VStack(alignment: .leading, spacing: 6) {
                BurnPonyTextView(text: $text)
                    // Flexes rather than floors: a fixed minimum height here
                    // pushes the create button under the keyboard on a 4.7"
                    // screen, and there is no ScrollView to escape with.
                    .frame(maxHeight: .infinity)
                    .padding(6)
                    .background(BurnPonyTheme.fieldBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(BurnPonyTheme.line, lineWidth: 1)
                    )
                Text("\(text.count) / \(BurnPonyLimits.maxNoteCharacters)")
                    .font(.caption)
                    .foregroundStyle(BurnPonyTheme.dim)
            }

            HStack(spacing: 10) {
                tourChip(icon: "eye", text: "1 view")
                tourChip(icon: "clock", text: "5 minutes")
                Spacer(minLength: 0)
            }

            Text("Fixed for this first note so you can watch it burn. Every note you send after this one is yours to configure.")
                .font(.caption)
                .foregroundStyle(BurnPonyTheme.dim)

            Button {
                Task { await create() }
            } label: {
                HStack {
                    if creating { ProgressView().tint(BurnPonyTheme.buttonInk) }
                    Text(creating ? String(localized: "Encrypting…") : String(localized: "Encrypt & Create Link"))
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
        .padding(16)
    }

    private func tourChip(icon: String, text: LocalizedStringKey) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .foregroundStyle(BurnPonyTheme.ember)
            Text(text)
                .foregroundStyle(BurnPonyTheme.ink)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Capsule().fill(BurnPonyTheme.panel))
        .overlay(Capsule().stroke(BurnPonyTheme.ember.opacity(0.55), lineWidth: 1))
    }

    // MARK: - Result state

    private func resultCard(_ note: CreatedNote) -> some View {
        VStack(spacing: 18) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(BurnPonyTheme.active)
                Text("Encrypted and uploaded. The relay is holding ciphertext it cannot read — the key below the # never left this phone.")
                    .font(.callout)
                    .foregroundStyle(BurnPonyTheme.ink)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BurnPonyTheme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(BurnPonyTheme.active.opacity(0.5), lineWidth: 1))

            VStack(spacing: 12) {
                Text(note.shareLink)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(BurnPonyTheme.ink)
                    .lineLimit(3)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(BurnPonyTheme.fieldBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                HStack(spacing: 10) {
                    ShareLink(item: URL(string: note.shareLink) ?? URL(string: BurnPonyAPI.defaultBaseURL)!) {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .fontWeight(.bold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .background(BurnPonyTheme.emberGradient)
                    .foregroundStyle(BurnPonyTheme.buttonInk)
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                    Button {
                        UIPasteboard.general.string = note.shareLink
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            copied = false
                        }
                    } label: {
                        Label(copied ? String(localized: "Copied") : String(localized: "Copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .foregroundStyle(BurnPonyTheme.dim)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(BurnPonyTheme.line, lineWidth: 1))
                }
            }
            .padding(14)
            .background(BurnPonyTheme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            VStack(spacing: 10) {
                QRCodeView(content: note.shareLink)
                    .frame(width: 190, height: 190)
                Text("Open it in a browser to burn it, or leave it and let the five minutes run out. Either way it is gone.")
                    .font(.caption)
                    .foregroundStyle(BurnPonyTheme.dim)
                    .multilineTextAlignment(.center)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(BurnPonyTheme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .padding(16)
    }

    // MARK: - The send itself

    private func create() async {
        creating = true
        defer { creating = false }
        do {
            let result = try BurnPonyCrypto.encryptNote(
                text: text,
                autoHideSeconds: tourAutoHideSeconds,
                password: nil,
                noSelect: false
            )
            let api = BurnPonyAPI(baseURL: serverBaseURL)
            let response = try await api.createNote(
                envelope: result.envelope,
                viewsAllowed: tourViewsAllowed,
                expiresIn: tourExpirySeconds,
                receiptEnabled: false
            )
            let expiresAt = BurnPonyAPI.iso8601(response.expiresAt)
                ?? Date().addingTimeInterval(Double(tourExpirySeconds))
            let label = String(localized: "First note")
            let record = SentNote(
                id: response.id,
                managementToken: response.managementToken,
                serverBaseURL: serverBaseURL,
                createdAt: Date(),
                expiresAt: expiresAt,
                viewsAllowed: tourViewsAllowed,
                receiptEnabled: false,
                hasPassword: false,
                autoHideSeconds: tourAutoHideSeconds,
                label: label
            )
            modelContext.insert(record)
            LabelStore.set(label: label, for: response.id)

            let link = BurnPonyCrypto.shareLink(
                baseURL: serverBaseURL,
                noteID: response.id,
                fragmentKey: result.fragmentKey,
                hasPassword: false,
                hasReceipt: false
            )
            await MainActor.run {
                _ = UIApplication.shared.sendAction(
                    #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil
                )
            }
            created = CreatedNote(
                id: response.id,
                kind: .simple,
                links: [CreatedLink(label: nil, url: link, hasPassword: false)],
                expiresAt: expiresAt,
                availableAt: nil
            )
        } catch let error as BurnPonyAPIError {
            errorMessage = error.errorDescription
                ?? String(localized: "Something went wrong. Try again.")
        } catch is BurnPonyCryptoError {
            errorMessage = String(localized: "Encryption failed. Check the note length and try again.")
        } catch {
            errorMessage = String(localized: "Something went wrong. Try again.")
        }
    }
}
