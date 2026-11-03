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

    @State private var copiedID: UUID?

    private var isSplit: Bool { note.kind == .split }

    var body: some View {
        NavigationStack {
            ZStack {
                BurnPonyTheme.background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 18) {
                        reminder
                        if isSplit {
                            splitHeader
                            ForEach(note.links) { link in
                                linkCard(link, showQR: true)
                            }
                        } else if let link = note.links.first {
                            linkCard(link, showQR: true)
                        }
                        if let availableAt = note.availableAt {
                            Text("Opens \(availableAt.formatted(date: .abbreviated, time: .shortened)). It stays hidden until then.")
                                .font(.caption)
                                .foregroundStyle(BurnPonyTheme.dim)
                                .multilineTextAlignment(.center)
                        }
                        Text("Expires \(note.expiresAt.formatted(date: .abbreviated, time: .shortened)). You can burn it early from Sent Notes.")
                            .font(.caption)
                            .foregroundStyle(BurnPonyTheme.dim)
                            .multilineTextAlignment(.center)
                    }
                    .padding(16)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("resultScreen")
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

    @ViewBuilder
    private var reminder: some View {
        switch note.kind {
        case .decoy:
            noticeCard(icon: "square.stack.3d.up.fill",
                       text: String(localized: "Each compartment has its own passphrase. Give each recipient only the one for their compartment, through a different channel than the link."))
        case .split:
            noticeCard(icon: "person.3.fill",
                       text: String(localized: "Send one key link to each person. The note only opens when enough of them are combined in the viewer. Any per-key passphrases go through a different channel."))
        case .simple:
            if note.links.first?.hasPassword == true {
                noticeCard(icon: "key.fill",
                           text: String(localized: "Send the passphrase separately, through a different channel than this link. Anyone with both can read the note."))
            }
        }
    }

    private func noticeCard(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(BurnPonyTheme.ember)
            Text(text).font(.callout).foregroundStyle(BurnPonyTheme.ink)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BurnPonyTheme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(BurnPonyTheme.ember.opacity(0.5), lineWidth: 1))
    }

    private var splitHeader: some View {
        Text("\(note.links.count) key links")
            .font(.headline)
            .foregroundStyle(BurnPonyTheme.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func linkCard(_ link: CreatedLink, showQR: Bool) -> some View {
        VStack(spacing: 12) {
            if let label = link.label {
                Text(label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BurnPonyTheme.ember)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(link.url)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(BurnPonyTheme.ink)
                .lineLimit(3)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(BurnPonyTheme.fieldBackground)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            HStack(spacing: 10) {
                ShareLink(item: URL(string: link.url) ?? URL(string: BurnPonyAPI.defaultBaseURL)!) {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .fontWeight(.bold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .background(BurnPonyTheme.emberGradient)
                .foregroundStyle(BurnPonyTheme.buttonInk)
                .clipShape(RoundedRectangle(cornerRadius: 10))

                Button {
                    UIPasteboard.general.string = link.url
                    copiedID = link.id
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        if copiedID == link.id { copiedID = nil }
                    }
                } label: {
                    Label(copiedID == link.id ? String(localized: "Copied") : String(localized: "Copy"),
                          systemImage: copiedID == link.id ? "checkmark" : "doc.on.doc")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .foregroundStyle(BurnPonyTheme.dim)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(BurnPonyTheme.line, lineWidth: 1))
            }
            if showQR {
                QRCodeView(content: link.url)
                    .frame(width: 200, height: 200)
                    .padding(.top, 4)
            }
        }
        .padding(14)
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
