//
//  KeyboardHelper.swift
//  Bak
//
//  Makes ⌘F and typing work in Gor's Quick Look search bar.
//
//  While Quick Look is open, Finder receives every keystroke (⌘F opens Finder's search,
//  letters select files). This helper watches the keyboard with a CGEvent tap (needs
//  Accessibility permission) and, only while a Gor preview is on screen in Finder, sends
//  ⌘F and the keys typed into the search bar to Gor instead of Finder.
//
//  Safety rules — a key is only intercepted when ALL of these hold:
//    1. The helper is turned on in Bak's settings.
//    2. Finder is the frontmost app.
//    3. Gor sent a heartbeat in the last 1.5 s (a Gor preview is on screen right now).
//    4. For anything other than ⌘F: Gor's search bar is open.
//  Otherwise every key passes through untouched. Quitting Bak removes the tap entirely.
//
//  Debug: log stream --predicate 'subsystem == "com.alptugan.Bak"' --level debug
//

import AppKit
import ApplicationServices
internal import Combine
import os

final class KeyboardHelper: ObservableObject {
    static let shared = KeyboardHelper()

    /// Bak has Accessibility permission.
    @Published private(set) var isTrusted = false
    /// The keyboard tap is installed and active.
    @Published private(set) var isRunning = false
    /// A Gor preview has been seen since the helper started (shows the link works).
    @Published private(set) var hasSeenPreview = false

    private static let heartbeatName = Notification.Name("com.alptugan.Bak.Gor.heartbeat")
    private static let commandName = Notification.Name("com.alptugan.Bak.command")
    private static let commandLogKey = "gorCommandLog"
    private static let finderBundleID = "com.apple.finder"
    private static let heartbeatTimeout: TimeInterval = 1.5
    private let log = Logger(subsystem: "com.alptugan.Bak", category: "KeyboardHelper")

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var heartbeatObserver: NSObjectProtocol?

    private var previewID: String?
    private var lastHeartbeat = Date.distantPast
    private var searchOpen = false
    /// Right after ⌘F we forward typing even before Gor confirms the bar is open.
    private var pendingOpenUntil = Date.distantPast
    private var commandSeq = 0

    private init() {
        refreshTrust()
    }

    // MARK: Permission

    func refreshTrust() {
        let trusted = AXIsProcessTrusted()
        if trusted != isTrusted { isTrusted = trusted }
    }

    /// Shows the system prompt and opens the Accessibility pane in System Settings.
    func requestAccess() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Start / stop

    func start() {
        refreshTrust()
        guard tap == nil else { return }
        guard isTrusted else {
            log.info("Not starting: Accessibility permission missing")
            return
        }

        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let newTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: keyboardHelperTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            // Happens when the permission is stale (e.g. after a rebuild changed the app's signature).
            log.error("Could not create the keyboard tap")
            isRunning = false
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        tap = newTap
        runLoopSource = source

        // Continue the command sequence where the log left off, so Gor never ignores new commands.
        let existing = UserDefaults.standard.stringArray(forKey: Self.commandLogKey) ?? []
        commandSeq = existing.compactMap { Int($0.split(separator: "|").first ?? "") }.max() ?? 0

        heartbeatObserver = DistributedNotificationCenter.default().addObserver(
            forName: Self.heartbeatName, object: nil, queue: .main
        ) { [weak self] notification in
            let payload = notification.object as? String
            MainActor.assumeIsolated {
                self?.handleHeartbeat(payload)
            }
        }

        isRunning = true
        log.info("Keyboard helper started")
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        if let heartbeatObserver {
            DistributedNotificationCenter.default().removeObserver(heartbeatObserver)
        }
        tap = nil
        runLoopSource = nil
        heartbeatObserver = nil
        previewID = nil
        searchOpen = false
        isRunning = false
        log.info("Keyboard helper stopped")
    }

    // MARK: Gor heartbeat ("<id>|0", "<id>|1" or "<id>|gone")

    private func handleHeartbeat(_ payload: String?) {
        guard let payload else { return }
        let parts = payload.split(separator: "|").map(String.init)
        guard parts.count == 2 else { return }

        if parts[1] == "gone" {
            if parts[0] == previewID {
                previewID = nil
                searchOpen = false
                pendingOpenUntil = .distantPast
            }
            return
        }

        if !hasSeenPreview {
            hasSeenPreview = true
            log.info("First heartbeat from a Gor preview")
        }
        previewID = parts[0]
        lastHeartbeat = Date()
        searchOpen = parts[1] == "1"
        if searchOpen { pendingOpenUntil = .distantPast }
    }

    // MARK: Key handling

    /// Returns true to swallow the key (it was sent to Gor), false to let it through.
    fileprivate func shouldSwallow(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard type == .keyDown else { return false }

        // Rules 2 and 3: Finder in front and a Gor preview on screen right now.
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.finderBundleID,
              let previewID,
              Date().timeIntervalSince(lastHeartbeat) < Self.heartbeatTimeout else {
            return false
        }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags.intersection([.maskCommand, .maskShift, .maskControl, .maskAlternate])

        // ⌘F → open Gor's search instead of Finder's.
        if keyCode == KeyCode.f, flags == .maskCommand {
            send("open", to: previewID)
            pendingOpenUntil = Date().addingTimeInterval(1.0)
            return true
        }

        // Rule 4: everything else only while the search bar is open.
        guard searchOpen || Date() < pendingOpenUntil else { return false }

        switch keyCode {
        case KeyCode.escape:
            send("escape", to: previewID)
            searchOpen = false
            pendingOpenUntil = .distantPast
            return true
        case KeyCode.returnKey, KeyCode.keypadEnter:
            send(flags.contains(.maskShift) ? "shift-enter" : "enter", to: previewID)
            return true
        case KeyCode.delete:
            send("backspace", to: previewID)
            return true
        case KeyCode.upArrow:
            send("prev", to: previewID)
            return true
        case KeyCode.downArrow:
            send("next", to: previewID)
            return true
        case KeyCode.leftArrow, KeyCode.rightArrow, KeyCode.tab, KeyCode.forwardDelete:
            return true // would move Finder's selection; the search field has no caret to move
        default:
            break
        }

        if flags.contains(.maskCommand) {
            switch keyCode {
            case KeyCode.g:
                send(flags.contains(.maskShift) ? "prev" : "next", to: previewID)
                return true
            case KeyCode.v:
                if let text = NSPasteboard.general.string(forType: .string)?
                    .components(separatedBy: .newlines).first, !text.isEmpty {
                    send("insert", to: previewID, payload: text)
                }
                return true
            case KeyCode.a:
                send("selectall", to: previewID)
                return true
            default:
                return false // other ⌘ shortcuts (⌘W, ⌘Q, …) keep working
            }
        }
        if flags.contains(.maskControl) { return true }

        // Plain typing, including Space (which would otherwise close Quick Look).
        var length = 0
        var chars = [UniChar](repeating: 0, count: 8)
        event.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &length, unicodeString: &chars)
        let text = String(utf16CodeUnits: chars, count: length)
        if !text.isEmpty, !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            send("insert", to: previewID, payload: text)
        }
        return true
    }

    private func send(_ command: String, to target: String, payload: String = "") {
        commandSeq += 1
        let line = "\(commandSeq)|\(target)|\(command)|\(payload)"
        DistributedNotificationCenter.default().postNotificationName(
            Self.commandName, object: line, userInfo: nil, deliverImmediately: true
        )
        // Mirror in Bak's defaults; Gor polls this in case notifications don't reach the sandbox.
        var lines = UserDefaults.standard.stringArray(forKey: Self.commandLogKey) ?? []
        lines.append(line)
        if lines.count > 40 { lines.removeFirst(lines.count - 40) }
        UserDefaults.standard.set(lines, forKey: Self.commandLogKey)
        log.debug("Sent \(command, privacy: .public)")
    }

    private enum KeyCode {
        static let a: Int64 = 0
        static let f: Int64 = 3
        static let g: Int64 = 5
        static let v: Int64 = 9
        static let returnKey: Int64 = 36
        static let tab: Int64 = 48
        static let delete: Int64 = 51
        static let escape: Int64 = 53
        static let keypadEnter: Int64 = 76
        static let forwardDelete: Int64 = 117
        static let leftArrow: Int64 = 123
        static let rightArrow: Int64 = 124
        static let downArrow: Int64 = 125
        static let upArrow: Int64 = 126
    }
}

/// C callback for the event tap. The tap's run-loop source is on the main run loop,
/// so this always runs on the main thread.
private nonisolated func keyboardHelperTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let helper = Unmanaged<KeyboardHelper>.fromOpaque(refcon).takeUnretainedValue()
    let swallow = MainActor.assumeIsolated {
        helper.shouldSwallow(type: type, event: event)
    }
    return swallow ? nil : Unmanaged.passUnretained(event)
}
