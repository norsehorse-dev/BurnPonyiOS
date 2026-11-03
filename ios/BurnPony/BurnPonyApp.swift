//
//  BurnPonyApp.swift
//  BurnPony
//
//  Created by NorseHorse on 7/7/26.
//

import SwiftUI
import SwiftData

@main
struct BurnPonyApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var languages = LanguageManager.shared
    // Lives here rather than in ContentView so the root .id() rebuild on a
    // language change does not reset it. Not persisted: cold launch opens on
    // New Note.
    @State private var selectedTab = 0

    init() {
        // Before any view exists: re-class Bundle.main and point it at the
        // chosen .lproj, so the very first frame is already in the right
        // language rather than flashing the system one.
        LanguageManager.shared.bootstrap()
        #if DEBUG
        // App Store screenshot runs (-demoScreen, see Demo/DemoMode.swift):
        // skip the tour, swap in an in-memory store holding the demo rows,
        // and open on the tab being captured.
        if DemoMode.isActive {
            DemoMode.prepareLaunch()
            sharedModelContainer = DemoMode.makeSeededContainer()
            if DemoMode.screen == .sent { _selectedTab = State(initialValue: 1) }
        }
        #endif
    }

    var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            SentNote.self,
        ])
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)

        do {
            return try ModelContainer(for: schema, configurations: [modelConfiguration])
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()

    /// The chosen language grafted onto the device's actual region, so a
    /// German speaker in Austria still gets Austrian date and number
    /// formatting. Locale(identifier: "de") alone would silently move them
    /// to Germany's conventions.
    private var displayLocale: Locale {
        var components = Locale.Components(locale: .current)
        components.languageComponents = Locale.Language.Components(
            identifier: languages.current.rawValue
        )
        return Locale(components: components)
    }

    var body: some Scene {
        WindowGroup {
            ContentView(selectedTab: $selectedTab)
                .environment(\.locale, displayLocale)
                // The bundle override changes what a lookup RETURNS, not when
                // it happens - SwiftUI has no reason to re-run views that
                // already resolved their strings. Re-identifying the root on a
                // language change forces the whole tree to rebuild, which is
                // the iOS equivalent of AppCompat recreating the Activity.
                .id(languages.current)
        }
        .modelContainer(sharedModelContainer)
    }
}
