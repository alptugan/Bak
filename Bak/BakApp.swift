//
//  BakApp.swift
//  Bak
//
//  Created by alp tugan on 20.02.2026.
//

import SwiftUI

@main
struct BakApp: App {
    /// Off by default. When on, Bak keeps a menu-bar item and forwards ⌘F / typing to Gor's Quick Look search.
    @AppStorage("keyboardHelperEnabled") private var keyboardHelperEnabled = false

    init() {
        if UserDefaults.standard.bool(forKey: "keyboardHelperEnabled") {
            KeyboardHelper.shared.start()
        }
    }

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                .fixedSize()
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)

        // Lets Bak keep running (and the keyboard helper working) with its window closed.
        MenuBarExtra("Bak", systemImage: "text.magnifyingglass", isInserted: $keyboardHelperEnabled) {
            BakMenu()
        }
    }
}

private struct BakMenu: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var helper = KeyboardHelper.shared

    var body: some View {
        Text(helper.isRunning ? "Search: On" : "Search: Off")
        if !helper.isTrusted {
            Button("Grant Accessibility Access…") { helper.requestAccess() }
        }
        Button("Open Bak…") {
            openWindow(id: "main")
            NSApp.activate()
        }
        Divider()
        Button("Quit Bak") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
