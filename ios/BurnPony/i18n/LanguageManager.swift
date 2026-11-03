//
//  LanguageManager.swift
//  BurnPony
//
//  In-app language picker (1.1). Counterpart to the Android
//  i18n/LanguageManager.kt — same nine languages, same native-name labels,
//  same snap-to-closest resolution. Only the mechanism differs:
//
//    Android: AppCompatDelegate.setApplicationLocales(...) and the system
//             recreates the Activity.
//    iOS:     no system equivalent that takes effect without a relaunch, so
//             Bundle.main is re-classed at launch and its localized lookups
//             are redirected to the chosen .lproj.
//
//  Why the bundle override rather than just writing AppleLanguages:
//  AppleLanguages alone only takes effect on the NEXT launch, because the
//  main bundle resolves its localization once at startup. A picker that
//  appears to do nothing until you force-quit the app is not a picker. We
//  still write AppleLanguages as well, so anything the system localizes on
//  our behalf (share sheet, system alerts) agrees with the app.
//
//  Why not `.environment(\.locale)` alone: it covers SwiftUI
//  `Text(LocalizedStringKey)` but NOT `String(localized:)`, which this app
//  uses throughout ComposeView, ResultView and every error path. That route
//  produces a half-translated UI, which is worse than an untranslated one.
//
//  This uses object_setClass on Bundle.main. It is a long-standing technique,
//  uses no private API, and is App Store safe — but it IS a re-class, so it
//  happens exactly once, at launch, before any view exists.
//

import Foundation
import Combine
import ObjectiveC

// MARK: - The nine languages

enum SupportedLanguage: String, CaseIterable, Identifiable {
    case en = "en"
    case de = "de"
    case es = "es"
    case fr = "fr"
    case it = "it"
    case ja = "ja"
    case ptBR = "pt-BR"
    case ru = "ru"
    case zhHans = "zh-Hans"

    var id: String { rawValue }

    /// Shown in its OWN language. Someone who has landed in an app they
    /// cannot read has to recognise their language without being able to
    /// read anything around it — which is the whole point of the picker.
    var nativeName: String {
        switch self {
        case .en:     return "English"
        case .de:     return "Deutsch"
        case .es:     return "Español"
        case .fr:     return "Français"
        case .it:     return "Italiano"
        case .ja:     return "日本語"
        case .ptBR:   return "Português (Brasil)"
        case .ru:     return "Русский"
        case .zhHans: return "简体中文"
        }
    }

    /// Snap a BCP-47 tag to the closest shipped language: de-AT to de,
    /// es-419 to es, fr-CA to fr, pt-PT to pt-BR (Brazil is our only
    /// Portuguese), zh-Hant / zh-TW to zh-Hans (Simplified is our only
    /// Chinese — an imperfect but deliberate snap: Traditional readers get
    /// Simplified rather than English). Returns nil on no match.
    static func resolve(_ tag: String?) -> SupportedLanguage? {
        guard let tag, !tag.isEmpty else { return nil }
        let normalized = tag.replacingOccurrences(of: "_", with: "-")
        if let exact = SupportedLanguage(rawValue: normalized) { return exact }
        if let ci = allCases.first(where: { $0.rawValue.caseInsensitiveCompare(normalized) == .orderedSame }) {
            return ci
        }
        switch normalized.split(separator: "-").first.map(String.init)?.lowercased() {
        case "en": return .en
        case "de": return .de
        case "es": return .es
        case "fr": return .fr
        case "it": return .it
        case "ja": return .ja
        case "pt": return .ptBR
        case "ru": return .ru
        case "zh": return .zhHans
        default:   return nil
        }
    }
}

// MARK: - Bundle override

/// Bundle.main is re-classed to this once at launch. Every localized lookup —
/// SwiftUI `Text(LocalizedStringKey)` and `String(localized:)` alike — funnels
/// through `localizedString(forKey:value:table:)`, so redirecting it here is
/// enough to switch the whole app.
// @unchecked Sendable is restated, not redundant: Bundle carries the
// conformance on this SDK and a subclass must restate it or the compiler
// warns. The class holds only an immutable-after-launch static, so the
// unchecked claim is honest.
private final class BurnPonyLocalizedBundle: Bundle, @unchecked Sendable {

    /// The .lproj bundle every lookup is redirected to. A static rather than
    /// an associated object: same semantics, no inout-to-pointer key hazard,
    /// and two fewer objc_* calls.
    nonisolated(unsafe) static var override: Bundle?

    override func localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        guard let override = Self.override else {
            // Deliberately NOT super. Once set() has written AppleLanguages,
            // Bundle.main resolves the PREVIOUSLY chosen language at process
            // start, so super would return German to a user who just switched
            // back to English. Every key in this catalog IS its English source
            // string, so returning the key is the correct English fallback.
            if let value, !value.isEmpty { return value }
            return key
        }
        return override.localizedString(forKey: key, value: value, table: tableName)
    }
}

private enum BundleOverride {

    static var activeBundle: Bundle { BurnPonyLocalizedBundle.override ?? .main }

    /// Point Bundle.main at `language`'s .lproj.
    ///
    /// Under String Catalogs the SOURCE language is compiled too, so en.lproj
    /// ships alongside the rest and there is no special case for English. A
    /// missing .lproj means the locale is absent from the project's
    /// knownRegions - the assert below turns that into a loud debug failure
    /// instead of a picker that silently does nothing.
    static func apply(_ language: SupportedLanguage) {
        if object_getClass(Bundle.main) != BurnPonyLocalizedBundle.self {
            object_setClass(Bundle.main, BurnPonyLocalizedBundle.self)
        }
        // Try the exact tag, then its primary subtag: Xcode emits pt-BR.lproj
        // and zh-Hans.lproj, but a future rename to pt.lproj should not break
        // the picker silently.
        let primary = String(language.rawValue.split(separator: "-").first ?? "")
        let path = Bundle.main.path(forResource: language.rawValue, ofType: "lproj")
            ?? Bundle.main.path(forResource: primary, ofType: "lproj")
        let bundle = path.flatMap { Bundle(path: $0) }
        assert(
            bundle != nil,
            "Missing \(language.rawValue).lproj - add the locale to the project's knownRegions"
        )
        BurnPonyLocalizedBundle.override = bundle
    }
}

// MARK: - Manager

@MainActor
final class LanguageManager: ObservableObject {

    static let shared = LanguageManager()

    private static let storageKey = "selectedLanguage"

    /// The applied language. Views observe this; BurnPonyApp also uses it as
    /// the root `.id()` so a change rebuilds the tree and every string
    /// re-resolves immediately.
    @Published private(set) var current: SupportedLanguage = .en

    private init() {}

    /// Called once from BurnPonyApp.init, before any view exists.
    func bootstrap() {
        #if DEBUG
        // Screenshot runs take their language from the -AppleLanguages launch
        // argument snapshot passes. A choice made in the in-app picker earlier
        // on the same simulator would otherwise win, so clear it (and the
        // AppleLanguages it wrote) before resolving.
        if DemoMode.isActive {
            UserDefaults.standard.removeObject(forKey: Self.storageKey)
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        }
        #endif
        let stored = UserDefaults.standard.string(forKey: Self.storageKey)
        let language = SupportedLanguage.resolve(stored) ?? Self.detectInitialLanguage()
        BundleOverride.apply(language)
        current = language
        #if DEBUG
        // Catch a knownRegions or build regression on the first launch rather
        // than when a user happens to pick the one language that went missing.
        for candidate in SupportedLanguage.allCases {
            assert(
                Bundle.main.path(forResource: candidate.rawValue, ofType: "lproj") != nil,
                "Missing \(candidate.rawValue).lproj - check the project's knownRegions"
            )
        }
        #endif
    }

    /// Closest shipped language to the device's preferred languages.
    static func detectInitialLanguage() -> SupportedLanguage {
        for tag in Locale.preferredLanguages {
            if let match = SupportedLanguage.resolve(tag) { return match }
        }
        return .en
    }

    /// The bundle localized lookups currently resolve against. Pass this
    /// explicitly - `String(localized: "x", bundle: LanguageManager.shared
    /// .activeBundle)` - anywhere the Bundle.main interception turns out not
    /// to cover, which on iOS 16+ can include LocalizedStringResource paths.
    var activeBundle: Bundle { BundleOverride.activeBundle }

    func set(_ language: SupportedLanguage) {
        guard language != current else { return }
        UserDefaults.standard.set(language.rawValue, forKey: Self.storageKey)
        // Also write AppleLanguages so anything the SYSTEM localizes for us —
        // the share sheet, system alerts, the app's name in Settings — agrees
        // with the app from the next launch onward.
        UserDefaults.standard.set([language.rawValue], forKey: "AppleLanguages")
        BundleOverride.apply(language)
        current = language
    }
}
