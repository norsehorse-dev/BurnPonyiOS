//
//  LanguagePickerRows.swift
//  BurnPony
//
//  The nine-row language list, shared verbatim by onboarding slide 0 and the
//  Settings "Language" section — one view rather than two so the two entry
//  points cannot drift.
//
//  Counterpart to Android's ui/language/LanguagePicker.kt.
//

import SwiftUI

struct LanguagePickerRows: View {
    @ObservedObject private var languages = LanguageManager.shared

    /// Onboarding is vertically tight; Settings can breathe.
    var compact: Bool = false

    private var rowPadding: CGFloat { compact ? 11 : 13 }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(SupportedLanguage.allCases.enumerated()), id: \.element.id) { index, language in
                Button {
                    languages.set(language)
                } label: {
                    HStack(spacing: 8) {
                        Text(verbatim: language.nativeName)
                            .fontWeight(languages.current == language ? .semibold : .regular)
                            .foregroundStyle(BurnPonyTheme.ink)
                        Spacer(minLength: 0)
                        if languages.current == language {
                            Image(systemName: "checkmark")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(BurnPonyTheme.ember)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, rowPadding)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(
                    languages.current == language ? [.isButton, .isSelected] : .isButton
                )

                if index < SupportedLanguage.allCases.count - 1 {
                    Divider()
                        .overlay(BurnPonyTheme.line)
                        .padding(.leading, 16)
                }
            }
        }
        .background(BurnPonyTheme.fieldBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
