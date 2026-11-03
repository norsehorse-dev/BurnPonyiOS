//
//  OnboardingView.swift
//  BurnPony
//
//  First-run walkthrough, presented as a full-screen cover over ContentView
//  while @AppStorage("onboardingCompleted") is false. Replayable at any time
//  from Settings → "Replay the walkthrough".
//
//  Layout:
//    ┌───────────────────────────────┐
//    │                        Skip   │  ← hidden on the last page
//    ├───────────────────────────────┤
//    │        paged TabView          │  ← OnboardingPage, swipeable
//    ├───────────────────────────────┤
//    │  ●○○○○          [Next/Done]   │  ← dots + advance button
//    └───────────────────────────────┘
//
//  Slide 4 hosts the live send action. When the sheet reports a successful
//  send the pager auto-advances, so finishing the tour and having actually
//  used the product are the same gesture.
//

import SwiftUI

struct OnboardingView: View {
    let onComplete: () -> Void

    @State private var page = 0
    @State private var showingSendSheet = false
    @State private var sentAtLeastOne = false

    private let slides = OnboardingSlides.all
    private var isLastPage: Bool { page == slides.count - 1 }

    var body: some View {
        ZStack {
            BurnPonyTheme.background.ignoresSafeArea()

            VStack(spacing: 0) {

                // ── Top bar: Skip ────────────────────────────────────────
                HStack {
                    Spacer()
                    if !isLastPage {
                        Button("Skip") { onComplete() }
                            .foregroundStyle(BurnPonyTheme.dim)
                            .padding(.horizontal, 20)
                    }
                }
                .frame(height: 44)

                // ── Pager ────────────────────────────────────────────────
                TabView(selection: $page) {
                    ForEach(slides) { slide in
                        OnboardingPage(
                            slide: slide,
                            alreadySent: sentAtLeastOne,
                            onSendTapped: { showingSendSheet = true }
                        )
                        .tag(slide.id)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                // ── Bottom bar: dots + advance ───────────────────────────
                HStack {
                    HStack(spacing: 8) {
                        ForEach(slides) { slide in
                            Circle()
                                .fill(page == slide.id
                                      ? BurnPonyTheme.ember
                                      : BurnPonyTheme.dim.opacity(0.3))
                                .frame(width: page == slide.id ? 10 : 8,
                                       height: page == slide.id ? 10 : 8)
                        }
                    }
                    Spacer()
                    Button {
                        if isLastPage {
                            onComplete()
                        } else {
                            withAnimation { page += 1 }
                        }
                    } label: {
                        Text(isLastPage ? "Get Started" : "Next")
                            .fontWeight(.bold)
                            .padding(.horizontal, 26)
                            .padding(.vertical, 13)
                    }
                    .background(BurnPonyTheme.emberGradient)
                    .foregroundStyle(BurnPonyTheme.buttonInk)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showingSendSheet) {
            OnboardingSendSheet(
                onSent: {
                    sentAtLeastOne = true
                    showingSendSheet = false
                    // Give the sheet time to dismiss before the pager moves,
                    // otherwise the animation fights the dismissal. Re-check
                    // the page on the way out: the user may have swiped back
                    // during those 350ms, and yanking them forward from a
                    // slide they chose is worse than not advancing at all.
                    let sendPage = slides.first(where: { $0.showsSendCTA })?.id
                    Task {
                        try? await Task.sleep(for: .milliseconds(350))
                        await MainActor.run {
                            guard page == sendPage, page < slides.count - 1 else { return }
                            withAnimation { page += 1 }
                        }
                    }
                },
                onDismiss: { showingSendSheet = false }
            )
        }
    }
}

// MARK: - A single slide

private struct OnboardingPage: View {
    let slide: OnboardingSlide
    let alreadySent: Bool
    let onSendTapped: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Spacer(minLength: 24)

                // Icon in a tinted circle
                ZStack {
                    Circle()
                        .fill(slide.tint.opacity(0.15))
                        .frame(width: 140, height: 140)
                    Image(systemName: slide.symbol)
                        .font(.system(size: 62))
                        .foregroundStyle(slide.tint)
                }

                Spacer(minLength: 36)

                Text(slide.title)
                    .font(.title.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(BurnPonyTheme.ink)

                Spacer(minLength: 18)

                Text(slide.body)
                    .font(.body)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(BurnPonyTheme.dim)

                // Slide 0. Selecting a row re-identifies the root, which
                // rebuilds this carousel in the new language — so the picker
                // IS the slide, and the copy above it is intentionally brief.
                if slide.showsLanguagePicker {
                    Spacer(minLength: 28)
                    LanguagePickerRows(compact: true)
                }

                if slide.showsSendCTA {
                    Spacer(minLength: 30)
                    if alreadySent {
                        sentConfirmation
                    } else {
                        sendButton
                    }
                }

                if let footnote = slide.footnote {
                    Spacer(minLength: 26)
                    Text(footnote)
                        .font(.caption)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(BurnPonyTheme.dim.opacity(0.85))
                        .padding(14)
                        .background(BurnPonyTheme.panel)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                Spacer(minLength: 24)
            }
            .padding(.horizontal, 32)
            .frame(maxWidth: .infinity)
        }
    }

    private var sendButton: some View {
        VStack(spacing: 8) {
            Button(action: onSendTapped) {
                HStack(spacing: 8) {
                    Image(systemName: "flame.fill")
                    Text("Send a note now")
                        .fontWeight(.bold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
            }
            .background(BurnPonyTheme.emberGradient)
            .foregroundStyle(BurnPonyTheme.buttonInk)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            Text("Creates a real note: one view, expires in five minutes.")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(BurnPonyTheme.dim)
        }
    }

    private var sentConfirmation: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(BurnPonyTheme.active)
            VStack(alignment: .leading, spacing: 2) {
                Text("Note sent")
                    .foregroundStyle(BurnPonyTheme.ink)
                Text("It is waiting for you in Sent Notes.")
                    .font(.caption)
                    .foregroundStyle(BurnPonyTheme.dim)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(BurnPonyTheme.active.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
