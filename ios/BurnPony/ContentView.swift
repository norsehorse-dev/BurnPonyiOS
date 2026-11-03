//
//  ContentView.swift
//  BurnPony
//
//  Root tab structure. Replaces the SwiftData template list; the template
//  Item model is superseded by SentNote and no longer part of the schema.
//

import SwiftUI
import SwiftData

struct ContentView: View {
    // First-run walkthrough (tester feedback round 2, item 1). Flipped true
    // when the tour is finished or skipped; Settings flips it back to false
    // to replay it, which is why this is a binding-driven cover rather than
    // a one-shot @State.
    @AppStorage("onboardingCompleted") private var onboardingCompleted = false

    // Upgrade guard, mirroring SettingsStore.resolveOnboardingState() on
    // Android. "onboardingCompleted" did not exist before 1.1, so defaulting
    // it to false would drop every existing 1.0 user into a full-screen
    // first-run tour on upgrade. Anyone with a note in Sent has demonstrably
    // used the app. The cover stays suppressed until this check has run, so
    // there is no one-frame flash of the tour before it is dismissed again.
    @AppStorage("onboardingUpgradeChecked") private var upgradeChecked = false
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    // Owned by BurnPonyApp, ABOVE the root .id(), so it survives the rebuild a
    // language change triggers without persisting across launches - switching
    // language from Settings keeps you in Settings, but a cold launch still
    // opens on New Note.
    @Binding var selectedTab: Int

    var body: some View {
        TabView(selection: $selectedTab) {
            ComposeView()
                .tabItem { Label("New Note", systemImage: "flame.fill") }
                .tag(0)
            SentNotesView()
                .tabItem { Label("Sent", systemImage: "paperplane.fill") }
                .tag(1)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(2)
        }
        .tint(BurnPonyTheme.ember)
        .preferredColorScheme(.dark)
        .task {
            // A counted fetch, not @Query: a @Query here would re-evaluate the
            // whole TabView body on every SwiftData write, including each
            // status-poll update in Sent Notes.
            guard !upgradeChecked else { return }
            upgradeChecked = true
            var descriptor = FetchDescriptor<SentNote>()
            descriptor.fetchLimit = 1
            let existing = (try? modelContext.fetchCount(descriptor)) ?? 0
            if existing > 0 { onboardingCompleted = true }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // Saved copies past their max age are cleared on launch and
            // whenever the app comes back to the foreground.
            if phase == .active { SavedCopyRetention.purgeExpired(in: modelContext) }
        }
        .fullScreenCover(isPresented: Binding(
            get: { upgradeChecked && !onboardingCompleted },
            set: { presented in if !presented { onboardingCompleted = true } }
        )) {
            OnboardingView { onboardingCompleted = true }
        }
    }
}

#Preview {
    ContentView(selectedTab: .constant(0))
        .modelContainer(for: SentNote.self, inMemory: true)
}
