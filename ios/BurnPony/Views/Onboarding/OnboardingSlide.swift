//
//  OnboardingSlide.swift
//  BurnPony
//
//  Content model for the first-run walkthrough (tester feedback round 2,
//  item 1: "User Onboarding and Dynamic Walkthrough").
//
//  Six slides: language, welcome, how the encryption works, the rules you
//  set, a LIVE send step, and what happens after. Slide 4 is the point of the
//  whole thing — the tour does not describe sending a note, it sends one.
//  A user who finishes onboarding has a real link in their clipboard and
//  a real record in Sent Notes.
//
//  Shape mirrors PGPony's OnboardingSlide.kt so the two apps stay
//  recognisably siblings; the copy and the inline action differ because
//  BurnPony's first meaningful action is "send", not "generate a key".
//

import SwiftUI

struct OnboardingSlide: Identifiable {
    let id: Int
    /// SF Symbol shown in the tinted circle at the top of the slide.
    let symbol: String
    let tint: Color
    let title: LocalizedStringKey
    let body: LocalizedStringKey
    /// Slide 4 only: renders the "Send a note now" call to action, which
    /// opens OnboardingSendSheet and creates a genuine note on the relay.
    var showsSendCTA: Bool = false
    /// Slide 5 only: the honest-limits footnote, held in the same voice as
    /// the Settings copy rather than softened for onboarding.
    var footnote: LocalizedStringKey? = nil
    /// Slide 0 only: the inline language picker.
    var showsLanguagePicker: Bool = false
}

enum OnboardingSlides {

    static let all: [OnboardingSlide] = [

        // ── Slide 0 — Language ───────────────────────────────────────────
        //
        // Language comes first, before any other onboarding copy. The device
        // language is already applied by the time this renders (bootstrap
        // runs in BurnPonyApp.init), so a German speaker sees German copy on
        // the first frame and simply taps Next. The picker is for what iOS
        // cannot guess: a phone set to a language BurnPony does not ship, or
        // someone who wants this app in a different language from the rest of
        // the device. Title and body stay short — the nine rows need the room.
        OnboardingSlide(
            id: 0,
            symbol: "globe",
            tint: BurnPonyTheme.ember,
            title: "Language",
            body: "Choose the language BurnPony speaks. You can change this later in Settings.",
            showsLanguagePicker: true
        ),

        // ── Slide 1 — Welcome ────────────────────────────────────────────
        OnboardingSlide(
            id: 1,
            symbol: "flame.fill",
            tint: BurnPonyTheme.ember,
            title: "Notes that burn after reading",
            body: "BurnPony turns a private message into a one-time link. When the views run out or the clock runs down, the note is deleted from the relay and nobody can bring it back."
        ),

        // ── Slide 2 — How it works ───────────────────────────────────────
        OnboardingSlide(
            id: 2,
            symbol: "lock.fill",
            tint: BurnPonyTheme.ember,
            title: "Encrypted before it leaves",
            body: "Your note is encrypted on this device with AES-256-GCM. The key travels only in the part of the link after the #, which browsers never send to any server. The relay stores ciphertext it cannot read."
        ),

        // ── Slide 3 — The rules you set ──────────────────────────────────
        OnboardingSlide(
            id: 3,
            symbol: "slider.horizontal.3",
            tint: BurnPonyTheme.ember,
            title: "You set the rules",
            body: "Choose how many views it allows and when it expires. Add auto-hide so the text disappears again seconds after it is revealed, or a passphrase you share through a different channel than the link."
        ),

        // ── Slide 4 — Send one for real ──────────────────────────────────
        OnboardingSlide(
            id: 4,
            symbol: "paperplane.fill",
            tint: BurnPonyTheme.active,
            title: "Send your first note",
            body: "Not a demo. Tap below and BurnPony will encrypt a real note and give you a real link — one view, five minutes. Send it to yourself and watch it burn.",
            showsSendCTA: true
        ),

        // ── Slide 5 — After it is sent ───────────────────────────────────
        OnboardingSlide(
            id: 5,
            symbol: "clock.arrow.circlepath",
            tint: BurnPonyTheme.ember,
            title: "Watch it, or burn it early",
            body: "Sent Notes shows which notes are still alive, how many views are left and when each one expires. You can burn any note early, and read receipts tell you the moment one is opened.",
            footnote: "Honest limits: whoever has the full link can read the note, and a reader can always photograph what is on screen. Self-destruction limits future access; it does not control the moment of reading."
        ),
    ]
}
