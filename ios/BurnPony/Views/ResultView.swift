//
//  ResultView.swift
//  BurnPony
//

import SwiftUI
import UIKit
import CoreImage.CIFilterBuiltins

struct ResultView: View {
    let note: CreatedNote
    let onDone: () -> Void

    @State private var copied = false

    var body: some View {
        NavigationStack {
            ZStack {
                BurnPonyTheme.background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 18) {
                        if note.hasPassword {
                            passwordReminder
                        }
                        linkCard
                        qrCard
                        Text("Expires \(note.expiresAt.formatted(date: .abbreviated, time: .shortened)). You can burn it early from Sent Notes.")
                            .font(.caption)
                            .foregroundStyle(BurnPonyTheme.dim)
                            .multilineTextAlignment(.center)
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Note Created")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { onDone() }
                        .tint(BurnPonyTheme.ember)
                }
            }
        }
        .interactiveDismissDisabled()
    }

    private var passwordReminder: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "key.fill")
                .foregroundStyle(BurnPonyTheme.ember)
            Text("Send the passphrase separately, through a different channel than this link. Anyone with both can read the note.")
                .font(.callout)
                .foregroundStyle(BurnPonyTheme.ink)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BurnPonyTheme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(BurnPonyTheme.ember.opacity(0.5), lineWidth: 1))
    }

    private var linkCard: some View {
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
    }

    private var qrCard: some View {
        VStack(spacing: 10) {
            QRCodeView(content: note.shareLink)
                .frame(width: 220, height: 220)
            Text("In-person handoff: let the recipient scan this. The full link, key included, transfers without any network.")
                .font(.caption)
                .foregroundStyle(BurnPonyTheme.dim)
                .multilineTextAlignment(.center)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(BurnPonyTheme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

struct QRCodeView: View {
    let content: String

    var body: some View {
        if let image = Self.generate(from: content) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .padding(10)
                .background(BurnPonyTheme.ink)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        } else {
            RoundedRectangle(cornerRadius: 12)
                .fill(BurnPonyTheme.fieldBackground)
                .overlay(Text("QR unavailable").foregroundStyle(BurnPonyTheme.dim))
        }
    }

    static func generate(from string: String) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
