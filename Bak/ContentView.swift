//
//  ContentView.swift
//  Bak
//
//  Created by alp tugan on 20.02.2026.
//

import SwiftUI
import ServiceManagement
internal import Combine

struct ContentView: View {
    @State private var launchAtLogin: Bool = false
    @State private var cacheResetStatus: String = ""
    @State private var isExtensionActive: Bool = false

    @AppStorage("fontSize") private var fontSize: Double = 12.0
    @AppStorage("syntaxTheme") private var syntaxTheme: String = "xcode-dark"
    @AppStorage("markdownDefaultView") private var markdownDefaultView: String = "render"
    @AppStorage("showLineNumbers") private var showLineNumbers = false
    @AppStorage("keyboardHelperEnabled") private var keyboardHelperEnabled = false
    @ObservedObject private var keyboardHelper = KeyboardHelper.shared

    let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    let syntaxThemes = [
        "a11y-dark", "a11y-light", "atom-one-dark", "atom-one-light", "color-brewer",
        "darcula", "dark", "default", "docco", "dracula", "github", "github-dark", "github-dark-dimmed",
        "github-gist", "intellij-light", "monokai", "night-owl", "nord", "obsidian", "ocean",
        "shades-of-purple", "srcery", "stackoverflow-dark", "vs-dark", "vs-light", "vs2015", "xcode", "xcode-dark"
    ]

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Form {

                // MARK: Extension
                Section {
                    LabeledContent {
                        StatusBadge(isOn: isExtensionActive, onText: "Active", offText: "Disabled")
                    } label: {
                        Label("Quick Look extension", systemImage: "eye")
                    }

                    LabeledContent {
                        HStack(spacing: 8) {
                            if !cacheResetStatus.isEmpty {
                                Text(cacheResetStatus)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .transition(.opacity)
                            }
                            Button("Reset", action: resetCache)
                                .focusable(false)
                        }
                    } label: {
                        Label("Quick Look cache", systemImage: "arrow.clockwise")
                        Text("Use this if previews stop updating.")
                    }

                    if !isExtensionActive {
                        LabeledContent {
                            Button("Open Settings…") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .focusable(false)
                        } label: {
                            Label("Turn on Gor", systemImage: "puzzlepiece.extension")
                            Text("General → Login Items & Extensions → Quick Look")
                        }
                    }
                } header: {
                    Text("Extension")
                }

                // MARK: Appearance
                Section("Appearance") {
                    Picker(selection: $syntaxTheme) {
                        ForEach(syntaxThemes, id: \.self) { theme in
                            Text(theme).tag(theme)
                        }
                    } label: {
                        Label("Theme", systemImage: "paintpalette")
                    }
                    .focusable(false)

                    LabeledContent {
                        HStack(spacing: 10) {
                            Slider(value: $fontSize, in: 8...36, step: 1)
                                .frame(width: 150)
                                .focusable(false)
                            Text("\(Int(fontSize)) pt")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 40, alignment: .trailing)
                        }
                    } label: {
                        Label("Font size", systemImage: "textformat.size")
                    }

                    Toggle(isOn: $showLineNumbers) {
                        Label("Line numbers", systemImage: "list.number")
                    }
                    .focusable(false)
                }

                // MARK: Markdown
                Section("Markdown") {
                    Picker(selection: $markdownDefaultView) {
                        Text("Rendered").tag("render")
                        Text("Code").tag("code")
                    } label: {
                        Label("Opens as", systemImage: "doc.richtext")
                    }
                    .pickerStyle(.segmented)
                    .focusable(false)
                }

                // MARK: Search
                Section {
                    Toggle(isOn: $keyboardHelperEnabled) {
                        Label("Enable Search", systemImage: "magnifyingglass")
                        Text("Adds a search button to previews. ⌘F and typing go to the preview instead of Finder.")
                    }
                    .focusable(false)
                    .onChange(of: keyboardHelperEnabled) { _, enabled in
                        if enabled { keyboardHelper.start() } else { keyboardHelper.stop() }
                    }

                    if keyboardHelperEnabled {
                        LabeledContent {
                            if keyboardHelper.isTrusted {
                                StatusBadge(isOn: true, onText: "Granted", offText: "")
                            } else {
                                Button("Grant Access…") { keyboardHelper.requestAccess() }
                                    .focusable(false)
                            }
                        } label: {
                            Label("Accessibility", systemImage: "hand.raised")
                        }

                        LabeledContent {
                            StatusBadge(
                                isOn: keyboardHelper.isRunning,
                                onText: keyboardHelper.hasSeenPreview ? "Linked" : "Running",
                                offText: "Not running"
                            )
                        } label: {
                            Label("Keyboard helper", systemImage: "bolt.horizontal")
                            if keyboardHelper.isTrusted && !keyboardHelper.isRunning {
                                Text("After updating Bak, remove it from Privacy & Security → Accessibility with −, then add it again.")
                                    .foregroundStyle(.orange)
                            }
                        }

                        Toggle(isOn: $launchAtLogin) {
                            Label("Open Bak at login", systemImage: "power")
                            Text("Bak stays in the menu bar so ⌘F keeps working.")
                        }
                        .focusable(false)
                        .onChange(of: launchAtLogin) { _, enabled in
                            setLaunchAtLogin(enabled)
                        }
                    }
                } header: {
                    Text("Search")
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 480, height: 720)
        .onAppear {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            checkExtensionStatus()
        }
        .onReceive(timer) { _ in
            checkExtensionStatus()
            // Pick up a freshly granted Accessibility permission without restarting Bak.
            keyboardHelper.refreshTrust()
            if keyboardHelperEnabled && keyboardHelper.isTrusted && !keyboardHelper.isRunning {
                keyboardHelper.start()
            }
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 6) {
            Image("BakLogo")
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 104, height: 104)
                .shadow(color: .black.opacity(0.25), radius: 10, y: 5)
                .padding(.bottom, 6)
            Text("Bak.Gör")
                .font(.system(.title, design: .rounded, weight: .bold))
            Text("Quick Look for source code")
                .font(.callout)
                .foregroundStyle(.secondary)
            if !appVersion.isEmpty {
                Text("Version \(appVersion)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 34)
        .padding(.bottom, 4)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            print("Launch at login change failed: \(error)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func resetCache() {
        let task = Process()
        task.launchPath = "/bin/zsh"
        task.arguments = ["-c", "pluginkit -e use -i com.alptugan.Bak.Gor >/dev/null 2>&1; qlmanage -r >/dev/null 2>&1; qlmanage -r cache >/dev/null 2>&1"]
        do {
            try task.run()
            task.waitUntilExit()
            withAnimation {
                cacheResetStatus = task.terminationStatus == 0 ? "Done" : "Failed"
            }
            checkExtensionStatus()
        } catch {
            withAnimation { cacheResetStatus = "Failed" }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            withAnimation { cacheResetStatus = "" }
        }
    }

    private func checkExtensionStatus() {
        let task = Process()
        task.launchPath = "/usr/bin/pluginkit"
        task.arguments = ["-m", "-i", "com.alptugan.Bak.Gor"]

        let pipe = Pipe()
        let errorPipe = Pipe() // Pipe for standard error to prevent console spam

        task.standardOutput = pipe
        task.standardError = errorPipe

        do {
            try task.run()
            task.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            if let output = String(data: data, encoding: .utf8), let _ = String(data: errorData, encoding: .utf8) {
                // Determine active state by checking if any line starts with + or !
                let lines = output.components(separatedBy: .newlines)
                let isActive = lines.contains { line in
                    let trimmedLine = line.trimmingCharacters(in: .whitespaces)
                    // Ensure the line is actually referencing our plugin
                    guard trimmedLine.contains("com.alptugan.Bak.Gor") else { return false }
                    return trimmedLine.hasPrefix("+") || trimmedLine.hasPrefix("!")
                }

                if self.isExtensionActive != isActive {
                    withAnimation {
                        self.isExtensionActive = isActive
                    }
                }
            }
        } catch {
            print("Failed to run pluginkit: \(error)")
        }
    }
}

#Preview {
    ContentView()
}

/// Small coloured status pill (green when on, red when off).
private struct StatusBadge: View {
    let isOn: Bool
    let onText: String
    let offText: String

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(isOn ? Color.green : Color.red)
                .frame(width: 7, height: 7)
            Text(isOn ? onText : offText)
                .font(.callout)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .background((isOn ? Color.green : Color.red).opacity(0.14), in: Capsule())
    }
}
