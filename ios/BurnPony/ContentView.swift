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
    var body: some View {
        TabView {
            ComposeView()
                .tabItem { Label("New Note", systemImage: "flame.fill") }
            SentNotesView()
                .tabItem { Label("Sent", systemImage: "paperplane.fill") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
        }
        .tint(BurnPonyTheme.ember)
        .preferredColorScheme(.dark)
    }
}

#Preview {
    ContentView()
        .modelContainer(for: SentNote.self, inMemory: true)
}
