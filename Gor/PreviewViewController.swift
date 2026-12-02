//
//  PreviewViewController.swift
//  Gor
//
//  Created by alp tugan on 20.02.2026.
//

import Cocoa
import Quartz
import SwiftTreeSitter
import TreeSitterJSON
import TreeSitterSwift
import WebKit
import os

class PreviewViewController: NSViewController, QLPreviewingController {
    private static let maximumPreviewBytes = 2 * 1024 * 1024
    private static let maximumPreviewLines = 5_000
    private static let htmlExtensions: Set<String> = ["html", "htm", "xhtml", "shtml"]
    private static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn", "mdwn"]

    private var previewGeneration = 0
    private var previewWorkItem: DispatchWorkItem?
    private var previewCancellation: CancellationToken?
    private var highlightGeneration = 0
    private var pendingPages: [String] = []
    private var scrollObservation: NSObjectProtocol?

    // Code / Render state (HTML & Markdown)
    fileprivate var renderFileURL: URL?
    fileprivate var renderKind: RenderableKind = .html
    fileprivate weak var codeScrollView: NSScrollView?
    fileprivate var renderWebView: WKWebView?
    fileprivate weak var modeToggleView: NSView?
    fileprivate var didFallBackToString = false
    fileprivate var currentMode: PreviewMode = .code
    fileprivate var currentFileExtension = ""

    // Search state
    fileprivate var searchController: InlineSearchBar?
    fileprivate var codeMatches: [NSRange] = []
    fileprivate var codeMatchIndex = -1
    fileprivate var codeSearchQuery = ""

    // Bak keyboard bridge (lets ⌘F and typing reach the search bar; see BakBridge below)
    fileprivate let bridgeID = UUID().uuidString
    fileprivate var bridgeTimer: Timer?
    fileprivate var bridgeTicks = 0
    fileprivate var lastAppliedCommandSeq = 0
    fileprivate var isObservingBakCommands = false

    override var nibName: NSNib.Name? {
        return NSNib.Name("PreviewViewController")
    }

    override func loadView() {
        super.loadView()
    }

    func preparePreviewOfFile(at url: URL, completionHandler: @escaping (Error?) -> Void) {
        previewGeneration &+= 1
        let generation = previewGeneration
        previewWorkItem?.cancel()
        previewCancellation?.cancel()

        let textView = setupTextView()
        textView.string = "Loading preview..."
        currentFileExtension = url.pathExtension
        if let scrollView = textView.enclosingScrollView {
            let ext = url.pathExtension.lowercased()
            if Self.htmlExtensions.contains(ext) {
                installControls(for: url, kind: .html, initialMode: .code, codeScrollView: scrollView)
            } else if Self.markdownExtensions.contains(ext) {
                // "markdownDefaultView" is set in the Bak app: "render" (default) or "code".
                let stored = UserDefaults(suiteName: "com.alptugan.Bak")?.string(forKey: "markdownDefaultView")
                let initialMode: PreviewMode = stored == "code" ? .code : .render
                installControls(for: url, kind: .markdown, initialMode: initialMode, codeScrollView: scrollView)
            } else {
                // Plain source files get the search button only.
                installControls(for: url, kind: nil, initialMode: .code, codeScrollView: scrollView)
            }
        }
        completionHandler(nil)

        let cancellation = CancellationToken()
        let workItem = DispatchWorkItem { [weak self, cancellation] in
            do {
                let content = try Self.loadPreviewContent(from: url)
                guard !cancellation.isCancelled else { return }

                DispatchQueue.main.async {
                    guard let self, !cancellation.isCancelled, self.previewGeneration == generation else { return }
                    self.displayInitialPage(
                        from: content,
                        fileExtension: url.pathExtension,
                        in: textView,
                        generation: generation,
                        cancellation: cancellation
                    )
                }
            } catch {
                guard !cancellation.isCancelled else { return }

                DispatchQueue.main.async {
                    guard let self, !cancellation.isCancelled, self.previewGeneration == generation else { return }
                    textView.string = "Preview unavailable: \(error.localizedDescription)"
                }
            }
        }

        previewCancellation = cancellation
        previewWorkItem = workItem
        DispatchQueue.global(qos: .userInitiated).async(execute: workItem)
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        previewGeneration &+= 1
        previewWorkItem?.cancel()
        previewWorkItem = nil
        previewCancellation?.cancel()
        previewCancellation = nil
        pendingPages = []
        renderWebView?.stopLoading()
        searchController?.close()
        stopBakBridge()
        if let scrollObservation {
            NotificationCenter.default.removeObserver(scrollObservation)
            self.scrollObservation = nil
        }
    }

    private func setupTextView() -> NSTextView {
        view.subviews.forEach { $0.removeFromSuperview() }
        renderWebView?.stopLoading()
        renderWebView?.navigationDelegate = nil
        renderWebView = nil
        renderFileURL = nil
        codeScrollView = nil
        didFallBackToString = false
        currentMode = .code
        searchController = nil // its view was removed with the other subviews
        codeMatches = []
        codeMatchIndex = -1
        codeSearchQuery = ""

        let scrollView = NSTextView.scrollableTextView()
        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.width, .height]

        guard let textView = scrollView.documentView as? NSTextView else {
            fatalError("Expected the scrollable text view to contain an NSTextView")
        }

        let defaults = UserDefaults(suiteName: "com.alptugan.Bak")
        let storedSize = defaults?.double(forKey: "fontSize") ?? 0
        let fontSize = storedSize > 0 ? CGFloat(storedSize) : 12.0
        let syntaxTheme = defaults?.string(forKey: "syntaxTheme") ?? "xcode-dark"

        view.appearance = nil
        let isDarkMode = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let theme = NativeSyntaxHighlighter.theme(named: syntaxTheme, isDarkMode: isDarkMode)

        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let finalBgColor = theme.background

        textView.backgroundColor = finalBgColor
        textView.font = font
        textView.textColor = theme.foreground
        textView.textContainerInset = NSSize(width: 12, height: 12)
        textView.isEditable = false
        textView.isSelectable = true

        // Line numbers (Bak → Preferences → "Show line numbers").
        if defaults?.bool(forKey: "showLineNumbers") == true {
            let ruler = LineNumberRulerView(
                textView: textView,
                font: font,
                textColor: theme.foreground,
                backgroundColor: finalBgColor
            )
            scrollView.verticalRulerView = ruler
            scrollView.hasVerticalRuler = true
            scrollView.rulersVisible = true
        }

        view.wantsLayer = true
        view.layer?.backgroundColor = finalBgColor.cgColor
        view.addSubview(scrollView)

        return textView
    }

    private static func loadPreviewContent(from url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        let data = try handle.read(upToCount: maximumPreviewBytes) ?? Data()
        guard !data.contains(0) else {
            throw PreviewError.binaryContent
        }
        guard var content = String(data: data, encoding: .utf8) else {
            throw PreviewError.unsupportedEncoding
        }

        let lines = content.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        if lines.count > maximumPreviewLines {
            content = lines.prefix(maximumPreviewLines).joined(separator: "\n")
            content += "\n\nPreview truncated for performance."
        } else if data.count == maximumPreviewBytes {
            content += "\n\nPreview truncated for performance."
        }

        return content
    }

    private func scheduleHighlighting(
        _ content: String,
        fileExtension: String,
        in textView: NSTextView,
        generation: Int,
        cancellation: CancellationToken
    ) {
        guard NativeSyntaxHighlighter.supports(fileExtension: fileExtension) else { return }
        highlightGeneration &+= 1
        let currentHighlightGeneration = highlightGeneration

        let font = textView.font ?? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let isDarkMode = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let syntaxTheme = UserDefaults(suiteName: "com.alptugan.Bak")?.string(forKey: "syntaxTheme") ?? "xcode-dark"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard !cancellation.isCancelled else { return }
            let highlightedContent = NativeSyntaxHighlighter.highlight(
                content,
                fileExtension: fileExtension,
                font: font,
                themeName: syntaxTheme,
                isDarkMode: isDarkMode
            )
            guard !cancellation.isCancelled, let highlightedContent else { return }

            DispatchQueue.main.async {
                guard let self,
                      !cancellation.isCancelled,
                      self.previewGeneration == generation,
                      self.highlightGeneration == currentHighlightGeneration else { return }
                textView.textStorage?.setAttributedString(highlightedContent)
                self.applyCodeSearchHighlights()
            }
        }
    }

    private func displayInitialPage(
        from content: String,
        fileExtension: String,
        in textView: NSTextView,
        generation: Int,
        cancellation: CancellationToken
    ) {
        let pages = Self.previewPages(from: content)
        guard let firstPage = pages.first else {
            textView.string = ""
            return
        }

        pendingPages = Array(pages.dropFirst())
        textView.string = firstPage
        scheduleHighlighting(firstPage, fileExtension: fileExtension, in: textView, generation: generation, cancellation: cancellation)

        guard let clipView = textView.enclosingScrollView?.contentView else { return }
        clipView.postsBoundsChangedNotifications = true
        scrollObservation = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak self, weak textView] _ in
            guard let self, let textView else { return }
            self.appendNextPageIfNeeded(
                fileExtension: fileExtension,
                to: textView,
                generation: generation,
                cancellation: cancellation
            )
        }
    }

    private func appendNextPageIfNeeded(
        fileExtension: String,
        to textView: NSTextView,
        generation: Int,
        cancellation: CancellationToken
    ) {
        guard !pendingPages.isEmpty,
              !cancellation.isCancelled,
              previewGeneration == generation,
              let scrollView = textView.enclosingScrollView else { return }

        let visibleBottom = scrollView.contentView.bounds.maxY
        let remainingHeight = textView.bounds.maxY - visibleBottom
        guard remainingHeight < scrollView.contentView.bounds.height * 1.5 else { return }

        let nextPage = pendingPages.removeFirst()
        let font = textView.font ?? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let textColor = textView.textColor ?? .textColor
        textView.textStorage?.append(NSAttributedString(string: nextPage, attributes: [
            .font: font,
            .foregroundColor: textColor,
        ]))
        scheduleHighlighting(textView.string, fileExtension: fileExtension, in: textView, generation: generation, cancellation: cancellation)
    }

    private static func previewPages(from content: String) -> [String] {
        let lines = content.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard !lines.isEmpty else { return [""] }

        return stride(from: 0, to: lines.count, by: 200).map { start in
            let end = min(start + 200, lines.count)
            return lines[start..<end].joined(separator: "\n") + "\n"
        }
    }

    private enum PreviewError: LocalizedError {
        case binaryContent
        case unsupportedEncoding

        var errorDescription: String? {
            switch self {
            case .binaryContent:
                return "The file contains binary data."
            case .unsupportedEncoding:
                return "Only UTF-8 text files can be previewed."
            }
        }
    }

    private final class CancellationToken: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
        }
    }
}

// MARK: - Code / Render toggle (HTML & Markdown)

fileprivate enum RenderableKind {
    case html
    case markdown
}

fileprivate enum PreviewMode: Int {
    case code = 0
    case render = 1
}

extension PreviewViewController: WKNavigationDelegate {
    /// Floating glass controls in the top-right corner of the preview:
    /// a "Code | Render" toggle (HTML & Markdown only) and a search button (all files).
    /// (Quick Look's own title bar belongs to the system, so the controls live inside our preview.)
    fileprivate func installControls(
        for url: URL,
        kind: RenderableKind?,
        initialMode: PreviewMode,
        codeScrollView scrollView: NSScrollView
    ) {
        renderFileURL = url
        renderKind = kind ?? .html
        codeScrollView = scrollView
        currentMode = .code

        let bounds = view.bounds
        let height: CGFloat = 32
        let top = bounds.height - Self.controlsMargin - height
        let rightEdge = bounds.width - controlsRightInset

        // Search button: its own glass circle, right-most. Only shown when "Enable Search" is on
        // in Bak, because typing into the search field needs Bak's keyboard helper.
        var nextRightEdge = rightEdge
        modeToggleView = nil
        if Self.isSearchEnabled {
            let searchButton = GlassIconButton(symbol: "magnifyingglass", toolTip: "Find (⌘F)", size: height)
            searchButton.onPress = { [weak self] _ in self?.openSearch() }
            let searchFrame = NSRect(x: rightEdge - height, y: top, width: height, height: height)
            let searchGlass = makeGlassContainer(frame: searchFrame, content: searchButton)
            view.addSubview(searchGlass)
            // The web view is inserted below the first control, so every control stays on top of it.
            modeToggleView = searchGlass
            nextRightEdge = searchFrame.minX - 8
        }

        if let kind {
            let name = kind == .html ? "HTML" : "Markdown"
            let toggle = ModeToggleView(
                symbols: ["chevron.left.forwardslash.chevron.right", kind == .html ? "globe" : "doc.richtext"],
                toolTips: ["Show \(name) source", "Show rendered \(name)"],
                selected: initialMode
            )
            toggle.onChange = { [weak self] mode in self?.show(mode) }
            let size = toggle.frame.size
            let frame = NSRect(x: nextRightEdge - size.width, y: top, width: size.width, height: size.height)
            let toggleGlass = makeGlassContainer(frame: frame, content: toggle)
            view.addSubview(toggleGlass)
            if modeToggleView == nil { modeToggleView = toggleGlass }
        }

        show(initialMode)
        // The Bak bridge (heartbeat + key forwarding) only runs when "Enable Search" is on.
        // With search off, previews behave exactly as before search existed: no timer, no messages.
        if Self.isSearchEnabled {
            startBakBridge()
        } else {
            stopBakBridge()
        }
    }

    fileprivate static let controlsMargin: CGFloat = 10

    /// "Enable Search" in Bak (stored as "keyboardHelperEnabled").
    fileprivate static var isSearchEnabled: Bool {
        UserDefaults(suiteName: "com.alptugan.Bak")?.bool(forKey: "keyboardHelperEnabled") == true
    }

    /// Distance from the right edge: margin plus the scroll bar when scroll bars are always visible.
    private var controlsRightInset: CGFloat {
        let scrollerWidth = NSScroller.preferredScrollerStyle == .legacy
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
            : 0
        return Self.controlsMargin + scrollerWidth
    }

    private func show(_ mode: PreviewMode) {
        currentMode = mode
        switch mode {
        case .code:
            renderWebView?.isHidden = true
            codeScrollView?.isHidden = false
        case .render:
            let webView = renderWebView ?? makeRenderWebView()
            webView.isHidden = false
            codeScrollView?.isHidden = true
        }

        // If the search panel is open, search again in the view that is now showing.
        if let searchController, searchController.isVisible {
            clearSearch()
            search(searchController.query, backwards: false, restart: true)
        }
    }

    // MARK: Search
    //
    // The search bar lives inside the preview (top-right, under the controls).
    // Note: while Quick Look is open, Finder receives the keyboard first (⌘F, letter keys),
    // so typing may not reach this field. Selecting text and clicking the magnifier
    // pre-fills and runs the search, and next/previous work with the mouse.

    fileprivate func openSearch() {
        let bar = searchController ?? makeSearchController()
        if currentMode == .render, let webView = renderWebView {
            // Pre-fill with the text selected in the rendered page, if any.
            webView.evaluateJavaScript("window.getSelection().toString()") { result, _ in
                bar.show(prefill: result as? String)
            }
        } else {
            var prefill: String?
            if let textView = codeTextView {
                let range = textView.selectedRange()
                if range.length > 0, range.length < 200 {
                    prefill = (textView.string as NSString).substring(with: range)
                }
            }
            bar.show(prefill: prefill)
        }
    }

    private var codeTextView: NSTextView? { codeScrollView?.documentView as? NSTextView }

    private func makeSearchController() -> InlineSearchBar {
        let bar = InlineSearchBar()
        bar.onTextChange = { [weak self] text in self?.search(text, backwards: false, restart: true) }
        bar.onSearch = { [weak self] text, backwards in self?.search(text, backwards: backwards, restart: false) }
        bar.onClose = { [weak self] in self?.clearSearch() }
        bar.onVisibilityChange = { [weak self] _ in self?.postBakHeartbeat() }

        let bounds = view.bounds
        let size = bar.frame.size
        let frame = NSRect(
            x: bounds.width - controlsRightInset - size.width,
            y: bounds.height - Self.controlsMargin - 32 - 8 - size.height,
            width: size.width,
            height: size.height
        )
        let container = makeGlassContainer(frame: frame, content: bar)
        container.isHidden = true
        bar.container = container
        view.addSubview(container) // added after the web view's anchor, so it stays on top
        searchController = bar
        return bar
    }

    fileprivate func search(_ text: String, backwards: Bool, restart: Bool) {
        if currentMode == .render, renderWebView != nil {
            findInRender(text, backwards: backwards, restart: restart)
        } else {
            findInCode(text, backwards: backwards, restart: restart)
        }
    }

    fileprivate func clearSearch() {
        codeMatches = []
        codeMatchIndex = -1
        codeSearchQuery = ""
        applyCodeSearchHighlights()
        renderWebView?.evaluateJavaScript("window.getSelection().removeAllRanges()", completionHandler: nil)
    }

    // Code view: highlight every match, the current one stronger, and scroll to it.

    private func findInCode(_ text: String, backwards: Bool, restart: Bool) {
        guard let textView = codeTextView else { return }
        if restart || text != codeSearchQuery {
            appendAllPendingPages(to: textView) // search the whole file, not only what has scrolled in
            codeSearchQuery = text
            codeMatches = Self.ranges(of: text, in: textView.string)
            codeMatchIndex = -1
        }

        guard !codeMatches.isEmpty else {
            applyCodeSearchHighlights()
            searchController?.setStatus(text.isEmpty ? "" : "No matches", notFound: !text.isEmpty)
            return
        }

        if codeMatchIndex < 0 {
            codeMatchIndex = backwards ? codeMatches.count - 1 : 0
        } else {
            codeMatchIndex = (codeMatchIndex + (backwards ? -1 : 1) + codeMatches.count) % codeMatches.count
        }
        applyCodeSearchHighlights()

        let current = codeMatches[codeMatchIndex]
        textView.scrollRangeToVisible(current)
        textView.showFindIndicator(for: current)
        searchController?.setStatus("\(codeMatchIndex + 1) of \(codeMatches.count)", notFound: false)
    }

    private static func ranges(of query: String, in text: String) -> [NSRange] {
        guard !query.isEmpty else { return [] }
        let ns = text as NSString
        var result: [NSRange] = []
        var searchRange = NSRange(location: 0, length: ns.length)
        while result.count < 10_000 {
            let found = ns.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], range: searchRange)
            guard found.location != NSNotFound, found.length > 0 else { break }
            result.append(found)
            let next = NSMaxRange(found)
            searchRange = NSRange(location: next, length: ns.length - next)
        }
        return result
    }

    /// Re-applied after syntax highlighting replaces the text storage.
    fileprivate func applyCodeSearchHighlights() {
        guard let textView = codeTextView, let layoutManager = textView.layoutManager else { return }
        let length = (textView.string as NSString).length
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: length))
        let all = NSColor.systemYellow.withAlphaComponent(0.3)
        let current = NSColor.systemOrange.withAlphaComponent(0.8)
        for (index, range) in codeMatches.enumerated() where NSMaxRange(range) <= length {
            layoutManager.addTemporaryAttribute(
                .backgroundColor,
                value: index == codeMatchIndex ? current : all,
                forCharacterRange: range
            )
        }
    }

    private func appendAllPendingPages(to textView: NSTextView) {
        guard !pendingPages.isEmpty, let cancellation = previewCancellation else { return }
        let rest = pendingPages.joined()
        pendingPages.removeAll()
        let font = textView.font ?? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.textStorage?.append(NSAttributedString(string: rest, attributes: [
            .font: font,
            .foregroundColor: textView.textColor ?? .textColor,
        ]))
        scheduleHighlighting(
            textView.string,
            fileExtension: currentFileExtension,
            in: textView,
            generation: previewGeneration,
            cancellation: cancellation
        )
    }

    // Render view: WKWebView's find selects and scrolls to each match.

    private func findInRender(_ text: String, backwards: Bool, restart: Bool) {
        guard let webView = renderWebView else { return }
        guard !text.isEmpty else {
            searchController?.setStatus("", notFound: false)
            return
        }
        let run = { [weak self, weak webView] in
            let configuration = WKFindConfiguration()
            configuration.backwards = backwards
            configuration.caseSensitive = false
            configuration.wraps = true
            webView?.find(text, configuration: configuration) { result in
                self?.searchController?.setStatus(result.matchFound ? "" : "No matches", notFound: !result.matchFound)
            }
        }
        if restart {
            // Start from the top each time the text changes, so typing refines the first match.
            webView.evaluateJavaScript("window.getSelection().removeAllRanges()") { _, _ in run() }
        } else {
            run()
        }
    }

    private func makeRenderWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // HTML pages may need JavaScript (p5.js etc.); Markdown never does.
        configuration.defaultWebpagePreferences.allowsContentJavaScript = renderKind == .html
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.websiteDataStore = .nonPersistent()

        let frame = codeScrollView?.frame ?? view.bounds
        let webView = WKWebView(frame: frame, configuration: configuration)
        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self
        webView.allowsMagnification = true
        webView.setValue(false, forKey: "drawsBackground")
        // Keep the floating toggle above the web view.
        if let modeToggleView { view.addSubview(webView, positioned: .below, relativeTo: modeToggleView) } else { view.addSubview(webView) }
        renderWebView = webView

        if let url = renderFileURL {
            switch renderKind {
            case .html:
                // Allow relative CSS / JS / images next to the file to load.
                webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
            case .markdown:
                loadMarkdown(from: url, into: webView)
            }
        }
        return webView
    }

    private func loadMarkdown(from url: URL, into webView: WKWebView) {
        let generation = previewGeneration
        let style = markdownStyle()
        let title = url.lastPathComponent

        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak webView] in
            let data = (try? FileHandle(forReadingFrom: url).read(upToCount: 8 * 1024 * 1024)) ?? nil
            let text = String(decoding: data ?? Data(), as: UTF8.self)
            let folder = url.deletingLastPathComponent()
            let rendered = MarkdownHTMLRenderer.document(from: text, title: title, style: style)
            // The web view can't read files next to the .md, so embed local images directly.
            let html = MarkdownImageInliner.inlineLocalImages(in: rendered, relativeTo: folder)

            DispatchQueue.main.async {
                guard let self, let webView, self.previewGeneration == generation else { return }
                webView.loadHTMLString(html, baseURL: folder)
            }
        }
    }

    /// Colours for the rendered Markdown, taken from the theme chosen in Bak.
    private func markdownStyle() -> MarkdownHTMLRenderer.Style {
        let defaults = UserDefaults(suiteName: "com.alptugan.Bak")
        let themeName = defaults?.string(forKey: "syntaxTheme") ?? "xcode-dark"
        let storedSize = defaults?.double(forKey: "fontSize") ?? 0
        let fontSize = storedSize > 0 ? storedSize : 12
        let isDarkMode = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let theme = NativeSyntaxHighlighter.theme(named: themeName, isDarkMode: isDarkMode)

        let bg = theme.background
        let fg = theme.foreground
        func mix(_ fraction: CGFloat) -> NSColor { bg.blended(withFraction: fraction, of: fg) ?? fg }

        return MarkdownHTMLRenderer.Style(
            background: bg.cssHex,
            foreground: fg.cssHex,
            link: theme.palette.type.cssHex,
            codeBackground: mix(0.08).cssHex,
            border: mix(0.2).cssHex,
            muted: mix(0.62).cssHex,
            fontSize: max(fontSize + 2, 13)
        )
    }

    /// HTML only: if the sandbox blocks reading the folder, load the page as a string instead.
    private func fallBackToHTMLString(in webView: WKWebView) {
        guard renderKind == .html, !didFallBackToString, let url = renderFileURL else { return }
        didFallBackToString = true
        let data = (try? Data(contentsOf: url)) ?? Data()
        let html = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
        webView.loadHTMLString(html, baseURL: url.deletingLastPathComponent())
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fallBackToHTMLString(in: webView)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fallBackToHTMLString(in: webView)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        // Keep the preview on this document: in-page anchors are fine, web links open in the browser.
        guard navigationAction.navigationType == .linkActivated,
              let target = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }

        if target.fragment != nil,
           let current = webView.url,
           target.scheme == current.scheme,
           target.path == current.path || target.path == current.deletingLastPathComponent().path {
            decisionHandler(.allow)
            return
        }

        decisionHandler(.cancel)
        if let scheme = target.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) {
            NSWorkspace.shared.open(target)
        }
    }
}

private extension NSColor {
    var cssHex: String {
        guard let c = usingColorSpace(.sRGB) else { return "#000000" }
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
    }
}

private enum NativeSyntaxHighlighter {
    private enum Language {
        case swift
        case json
        case markup
        case markdown
        case nativeTokens
    }

    struct Theme {
        let background: NSColor
        let foreground: NSColor
        let palette: TokenPalette
    }

    struct TokenPalette {
        let keyword: NSColor
        let string: NSColor
        let comment: NSColor
        let number: NSColor
        let type: NSColor
        let constant: NSColor
        let property: NSColor
    }

    static func supports(fileExtension: String) -> Bool {
        language(for: fileExtension) != nil
    }

    static func highlight(
        _ source: String,
        fileExtension: String,
        font: NSFont,
        themeName: String,
        isDarkMode: Bool
    ) -> NSAttributedString? {
        guard let language = language(for: fileExtension) else {
            return nil
        }

        if language == .nativeTokens {
            return tokenHighlight(source, font: font, themeName: themeName, isDarkMode: isDarkMode)
        }

        if language == .markup {
            return markupHighlight(source, font: font, themeName: themeName, isDarkMode: isDarkMode)
        }

        if language == .markdown {
            return markdownHighlight(source, font: font, themeName: themeName, isDarkMode: isDarkMode)
        }

        guard let configuration = configuration(for: language) else { return nil }

        let parser = Parser()
        do {
            try parser.setLanguage(configuration.language)
        } catch {
            return nil
        }

        guard let tree = parser.parse(source),
              let query = configuration.queries[.highlights] else {
            return nil
        }

        let theme = theme(named: themeName, isDarkMode: isDarkMode)
        let result = NSMutableAttributedString(
            string: source,
            attributes: [
                .font: font,
            .foregroundColor: theme.foreground,
            ]
        )
        let sourceRange = NSRange(location: 0, length: (source as NSString).length)
        let highlights = query.execute(in: tree)
            .resolve(with: .init(string: source))
            .highlights()

        for highlight in highlights {
            let range = highlight.range
            guard NSMaxRange(range) <= NSMaxRange(sourceRange) else { continue }
            result.addAttribute(.foregroundColor, value: color(for: highlight.name, theme: theme), range: range)
        }

        return result
    }

    private static func language(for fileExtension: String) -> Language? {
        switch fileExtension.lowercased() {
        case "swift":
            return .swift
        case "json", "jsonc":
            return .json
        case "html", "htm", "xhtml", "shtml":
            return .markup
        case "md", "markdown", "mdown", "mkd", "mkdn", "mdwn":
            return .markdown
        case "css", "scss", "yaml", "yml", "rs", "ejs", "plist", "py", "js", "mjs", "cjs", "xml", "toml":
            return .nativeTokens
        default:
            return nil
        }
    }

    private static func configuration(for language: Language) -> LanguageConfiguration? {
        do {
            switch language {
            case .swift:
                return try LanguageConfiguration(tree_sitter_swift(), name: "Swift")
            case .json:
                return try LanguageConfiguration(tree_sitter_json(), name: "JSON")
            case .markup, .markdown, .nativeTokens:
                return nil
            }
        } catch {
            return nil
        }
    }

    private static func tokenHighlight(_ source: String, font: NSFont, themeName: String, isDarkMode: Bool) -> NSAttributedString {
        let theme = theme(named: themeName, isDarkMode: isDarkMode)
        let result = NSMutableAttributedString(
            string: source,
            attributes: [
                .font: font,
                .foregroundColor: theme.foreground,
            ]
        )
        let sourceRange = NSRange(location: 0, length: (source as NSString).length)
        let palette = theme.palette

        let tokenPatterns: [(String, NSColor)] = [
            (#"(?m)(//[^\n]*|#[^\n]*|/\*[\s\S]*?\*/)"#, palette.comment),
            (#"(?s)("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')"#, palette.string),
            (#"(?<![A-Za-z0-9_])(true|false|null|nil|None|yes|no)(?![A-Za-z0-9_])"#, palette.constant),
            (#"(?<![A-Za-z0-9_])(\d+(?:\.\d+)?)(?![A-Za-z0-9_])"#, palette.number),
            (#"(?<![A-Za-z0-9_])(class|struct|enum|protocol|func|let|var|if|else|for|while|return|import|from|def|async|await|function|const|new|public|private|static|use|mod|impl|match|case|in|extends|interface|type|where)(?![A-Za-z0-9_])"#, palette.keyword),
            (#"</?[A-Za-z][A-Za-z0-9:_-]*"#, palette.type),
            (#"(?m)^\s*[-A-Za-z0-9_.]+(?=\s*:)"#, palette.property),
        ]

        for (pattern, color) in tokenPatterns {
            guard let expression = try? NSRegularExpression(pattern: pattern) else { continue }
            expression.enumerateMatches(in: source, range: sourceRange) { match, _, _ in
                guard let range = match?.range else { return }
                result.addAttribute(.foregroundColor, value: color, range: range)
            }
        }

        return result
    }

    /// Regex-based Markdown source highlighting. Later patterns win, so code is applied last.
    private static func markdownHighlight(_ source: String, font: NSFont, themeName: String, isDarkMode: Bool) -> NSAttributedString {
        let theme = theme(named: themeName, isDarkMode: isDarkMode)
        let result = NSMutableAttributedString(
            string: source,
            attributes: [
                .font: font,
                .foregroundColor: theme.foreground,
            ]
        )
        let sourceRange = NSRange(location: 0, length: (source as NSString).length)
        let palette = theme.palette
        let boldFont = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)

        let tokenPatterns: [(String, NSColor, NSFont?)] = [
            (#"(?m)^\s*(?:[-*+]|\d+[.)])(?=\s)"#, palette.number, nil),               // list markers
            (#"(?m)^\s*>.*$"#, palette.comment, nil),                                  // blockquotes
            (#"(?m)^\s*(?:[-*_]\s*){3,}$"#, palette.comment, nil),                     // rules
            (#"(\*\*|__)(?=\S)[\s\S]*?\S\1"#, palette.constant, boldFont),             // bold
            (#"(?<![*\w])([*_])(?=[^\s*_])[^\n]*?[^\s*_]\1(?![*\w])"#, palette.constant, nil), // italic
            (#"!?\[[^\]\n]*\]\([^)\n]*\)|!?\[\[[^\]\n]+\]\]"#, palette.type, nil),     // links, wikilinks
            (#"(?m)^\s{0,3}#{1,6}\s.*$"#, palette.keyword, boldFont),                  // headings
            (#"(?m)\A---\n[\s\S]*?\n---$"#, palette.comment, nil),                     // front matter
            (#"`[^`\n]+`"#, palette.string, nil),                                      // inline code
            (#"(?m)^\s*(```|~~~)[\s\S]*?^\s*\1"#, palette.string, nil),                // fenced code
        ]

        for (pattern, color, patternFont) in tokenPatterns {
            guard let expression = try? NSRegularExpression(pattern: pattern) else { continue }
            expression.enumerateMatches(in: source, range: sourceRange) { match, _, _ in
                guard let range = match?.range else { return }
                result.addAttribute(.foregroundColor, value: color, range: range)
                if let patternFont { result.addAttribute(.font, value: patternFont, range: range) }
            }
        }

        return result
    }

    /// Regex-based HTML highlighting. Later patterns win, so comments are applied last.
    private static func markupHighlight(_ source: String, font: NSFont, themeName: String, isDarkMode: Bool) -> NSAttributedString {
        let theme = theme(named: themeName, isDarkMode: isDarkMode)
        let result = NSMutableAttributedString(
            string: source,
            attributes: [
                .font: font,
                .foregroundColor: theme.foreground,
            ]
        )
        let sourceRange = NSRange(location: 0, length: (source as NSString).length)
        let palette = theme.palette

        let tokenPatterns: [(String, NSColor)] = [
            (#"&[A-Za-z0-9#]+;"#, palette.constant),                          // entities
            (#"</?[A-Za-z][A-Za-z0-9:_-]*|/?>"#, palette.keyword),            // tags
            (#"(?<=\s)[A-Za-z_:@][A-Za-z0-9_:.@-]*(?=\s*=)"#, palette.property), // attribute names
            (#"(?<=\s)(?:async|defer|disabled|checked|selected|hidden|required|readonly|autofocus|multiple)(?=[\s/>])"#, palette.property),
            (#"(?<==)\s*("[^"]*"|'[^']*')"#, palette.string),                 // attribute values
            (#"<!DOCTYPE[^>]*>"#, palette.type),
            (#"<!--[\s\S]*?-->"#, palette.comment),
        ]

        for (pattern, color) in tokenPatterns {
            guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            expression.enumerateMatches(in: source, range: sourceRange) { match, _, _ in
                guard let range = match?.range else { return }
                result.addAttribute(.foregroundColor, value: color, range: range)
            }
        }

        return result
    }

    static func theme(named name: String, isDarkMode: Bool) -> Theme {
        let lowercasedName = name.lowercased()
        let background: NSColor
        let foreground: NSColor

        switch lowercasedName {
        case "a11y-light", "atom-one-light", "color-brewer", "default", "docco", "github", "github-gist", "intellij-light", "vs-light", "xcode":
            background = NSColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1)
            foreground = NSColor(red: 0.16, green: 0.18, blue: 0.22, alpha: 1)
        case "dracula", "shades-of-purple":
            background = NSColor(red: 0.16, green: 0.16, blue: 0.21, alpha: 1)
            foreground = NSColor(red: 0.97, green: 0.96, blue: 0.95, alpha: 1)
        case "monokai", "srcery":
            background = NSColor(red: 0.15, green: 0.16, blue: 0.13, alpha: 1)
            foreground = NSColor(red: 0.97, green: 0.97, blue: 0.89, alpha: 1)
        case "nord", "github-dark-dimmed":
            background = NSColor(red: 0.18, green: 0.23, blue: 0.29, alpha: 1)
            foreground = NSColor(red: 0.90, green: 0.93, blue: 0.96, alpha: 1)
        case "ocean", "night-owl", "obsidian", "vs-dark", "vs2015", "xcode-dark", "dark", "darcula", "stackoverflow-dark", "atom-one-dark", "a11y-dark":
            background = NSColor(red: 0.08, green: 0.11, blue: 0.16, alpha: 1)
            foreground = NSColor(red: 0.87, green: 0.90, blue: 0.94, alpha: 1)
        default:
            background = isDarkMode ? NSColor(red: 0.08, green: 0.11, blue: 0.16, alpha: 1) : NSColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1)
            foreground = isDarkMode ? NSColor(red: 0.87, green: 0.90, blue: 0.94, alpha: 1) : NSColor(red: 0.16, green: 0.18, blue: 0.22, alpha: 1)
        }

        return Theme(background: background, foreground: foreground, palette: tokenPalette(isLight: lowercasedName.contains("light") || lowercasedName == "github" || lowercasedName == "xcode" || lowercasedName == "default" || lowercasedName == "docco" || lowercasedName == "color-brewer"))
    }

    private static func tokenPalette(isLight: Bool) -> TokenPalette {
        if !isLight {
            return TokenPalette(
                keyword: NSColor(red: 0.98, green: 0.45, blue: 0.58, alpha: 1),
                string: NSColor(red: 0.67, green: 0.85, blue: 0.49, alpha: 1),
                comment: NSColor(red: 0.52, green: 0.56, blue: 0.65, alpha: 1),
                number: NSColor(red: 0.95, green: 0.73, blue: 0.45, alpha: 1),
                type: NSColor(red: 0.47, green: 0.76, blue: 0.96, alpha: 1),
                constant: NSColor(red: 0.82, green: 0.65, blue: 0.95, alpha: 1),
                property: NSColor(red: 0.60, green: 0.80, blue: 0.90, alpha: 1)
            )
        }

        return TokenPalette(
            keyword: NSColor(red: 0.67, green: 0.10, blue: 0.30, alpha: 1),
            string: NSColor(red: 0.12, green: 0.42, blue: 0.10, alpha: 1),
            comment: NSColor(red: 0.39, green: 0.42, blue: 0.47, alpha: 1),
            number: NSColor(red: 0.65, green: 0.33, blue: 0.06, alpha: 1),
            type: NSColor(red: 0.12, green: 0.34, blue: 0.68, alpha: 1),
            constant: NSColor(red: 0.48, green: 0.18, blue: 0.61, alpha: 1),
            property: NSColor(red: 0.10, green: 0.42, blue: 0.52, alpha: 1)
        )
    }

    private static func color(for captureName: String, theme: Theme) -> NSColor {
        let palette = theme.palette
        if captureName.hasPrefix("comment") {
            return palette.comment
        }
        if captureName.hasPrefix("string") {
            return palette.string
        }
        if captureName.hasPrefix("number") || captureName.hasPrefix("constant") {
            return palette.number
        }
        if captureName.hasPrefix("type") || captureName.hasPrefix("constructor") {
            return palette.type
        }
        return palette.keyword
    }
}

// MARK: - Glass mode toggle

/// Two borderless icon buttons on one capsule; the selected one sits on a soft inner capsule
/// (the look of Apple's floating glass controls). No segmented-control bezel.
fileprivate final class ModeToggleView: NSView {
    var onChange: ((PreviewMode) -> Void)?

    private let inset: CGFloat = 3
    private let buttonSize = NSSize(width: 34, height: 26)
    private var buttons: [NSButton] = []
    private let indicator = NSView()
    private var selected: PreviewMode

    init(symbols: [String], toolTips: [String], selected: PreviewMode) {
        self.selected = selected
        let width = inset * 2 + buttonSize.width * CGFloat(symbols.count)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: buttonSize.height + inset * 2))

        indicator.wantsLayer = true
        indicator.layer?.cornerRadius = buttonSize.height / 2
        indicator.layer?.cornerCurve = .continuous
        addSubview(indicator)

        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        for (index, symbol) in symbols.enumerated() {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: toolTips[index])?
                .withSymbolConfiguration(config) ?? NSImage()
            let button = NSButton(image: image, target: self, action: #selector(tapped(_:)))
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
            button.focusRingType = .none
            button.toolTip = toolTips[index]
            button.tag = index
            button.setAccessibilityLabel(toolTips[index])
            button.frame = NSRect(x: inset + buttonSize.width * CGFloat(index), y: inset,
                                  width: buttonSize.width, height: buttonSize.height)
            addSubview(button)
            buttons.append(button)
        }

        updateSelection(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    @objc private func tapped(_ sender: NSButton) {
        guard let mode = PreviewMode(rawValue: sender.tag), mode != selected else { return }
        selected = mode
        updateSelection(animated: true)
        onChange?(mode)
    }

    private func updateSelection(animated: Bool) {
        let target = buttons[selected.rawValue].frame
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.allowsImplicitAnimation = true
                indicator.animator().frame = target
            }
        } else {
            indicator.frame = target
        }
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            indicator.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor
        }
        for button in buttons {
            button.contentTintColor = button.tag == selected.rawValue ? .labelColor : .secondaryLabelColor
        }
    }
}

// MARK: - Glass helpers

/// Wraps `content` in Liquid Glass (macOS 26+) or a frosted HUD material, rounded to a capsule.
fileprivate func makeGlassContainer(frame: NSRect, content: NSView) -> NSView {
    content.frame = NSRect(origin: .zero, size: frame.size)
    let container: NSView
    if #available(macOS 26.0, *) {
        let glass = NSGlassEffectView(frame: frame)
        glass.cornerRadius = frame.height / 2
        glass.contentView = content
        container = glass
    } else {
        let material = NSVisualEffectView(frame: frame)
        material.material = .hudWindow
        material.blendingMode = .withinWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = frame.height / 2
        material.layer?.masksToBounds = true
        material.addSubview(content)
        container = material
    }
    container.autoresizingMask = [.minXMargin, .minYMargin]
    return container
}

fileprivate func symbolButton(_ symbol: String, toolTip: String, pointSize: CGFloat, target: AnyObject, action: Selector) -> NSButton {
    let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
    let image = NSImage(systemSymbolName: symbol, accessibilityDescription: toolTip)?
        .withSymbolConfiguration(config) ?? NSImage()
    let button = NSButton(image: image, target: target, action: action)
    button.isBordered = false
    button.imagePosition = .imageOnly
    button.imageScaling = .scaleNone
    button.focusRingType = .none
    button.toolTip = toolTip
    button.contentTintColor = .labelColor
    button.setAccessibilityLabel(toolTip)
    return button
}

/// A single borderless icon button, meant to sit inside a glass circle.
fileprivate final class GlassIconButton: NSView {
    var onPress: ((_ screenPoint: NSPoint) -> Void)?

    init(symbol: String, toolTip: String, size: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        let button = symbolButton(symbol, toolTip: toolTip, pointSize: 13, target: self, action: #selector(pressed))
        button.frame = bounds
        button.autoresizingMask = [.width, .height]
        addSubview(button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func pressed() { onPress?(NSEvent.mouseLocation) }
}

// MARK: - In-preview search bar

/// Search field + match count + previous / next / close, shown in a glass capsule
/// inside the preview, under the top-right controls.
fileprivate final class InlineSearchBar: NSView, NSSearchFieldDelegate {
    var onTextChange: ((String) -> Void)?
    var onSearch: ((String, _ backwards: Bool) -> Void)?
    var onClose: (() -> Void)?
    /// Called when the bar is shown or hidden (the preview tells Bak, so Bak knows when to forward typing).
    var onVisibilityChange: ((Bool) -> Void)?

    private let field = NSSearchField()
    private let status = NSTextField(labelWithString: "")
    /// After opening with text already in the field, the first typed key replaces it (like a selection).
    private var replaceOnNextInput = false

    /// The glass capsule this bar sits in (set by the preview). Glass wraps its content in an
    /// internal view, so `superview` is not the container: show/hide must use this reference.
    weak var container: NSView?

    var isVisible: Bool { !(container?.isHidden ?? true) }
    var query: String { field.stringValue }

    init() {
        let height: CGFloat = 36
        let pad: CGFloat = 7
        let fieldWidth: CGFloat = 190
        let statusWidth: CGFloat = 66
        let buttonSize: CGFloat = 26
        let width = pad + fieldWidth + 6 + statusWidth + buttonSize * 3 + pad
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))

        field.placeholderString = "Find"
        field.sendsSearchStringImmediately = true
        field.focusRingType = .none
        field.delegate = self
        field.sizeToFit()
        field.frame = NSRect(x: pad, y: ((height - field.frame.height) / 2).rounded(),
                             width: fieldWidth, height: field.frame.height)
        addSubview(field)

        status.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        status.textColor = .secondaryLabelColor
        status.alignment = .right
        status.lineBreakMode = .byTruncatingTail
        status.sizeToFit()
        status.frame = NSRect(x: pad + fieldWidth + 6, y: ((height - status.frame.height) / 2).rounded(),
                              width: statusWidth - 6, height: status.frame.height)
        addSubview(status)

        let buttons = [
            symbolButton("chevron.up", toolTip: "Previous", pointSize: 12, target: self, action: #selector(previousTapped)),
            symbolButton("chevron.down", toolTip: "Next", pointSize: 12, target: self, action: #selector(nextTapped)),
            symbolButton("xmark", toolTip: "Done", pointSize: 11, target: self, action: #selector(closeTapped)),
        ]
        let buttonsX = pad + fieldWidth + 6 + statusWidth
        for (index, button) in buttons.enumerated() {
            button.frame = NSRect(x: buttonsX + buttonSize * CGFloat(index), y: (height - buttonSize) / 2,
                                  width: buttonSize, height: buttonSize)
            addSubview(button)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(prefill: String?) {
        if let prefill = prefill?.trimmingCharacters(in: .whitespacesAndNewlines),
           !prefill.isEmpty, !prefill.contains("\n") {
            field.stringValue = prefill
        }
        let wasVisible = isVisible
        container?.isHidden = false
        focusField()
        replaceOnNextInput = !field.stringValue.isEmpty
        if field.stringValue.isEmpty {
            setStatus("", notFound: false)
        } else {
            onTextChange?(field.stringValue)
        }
        if !wasVisible { onVisibilityChange?(true) }
    }

    func close() {
        let wasVisible = isVisible
        container?.isHidden = true
        if wasVisible { onVisibilityChange?(false) }
    }

    // MARK: Keys forwarded by Bak (Finder keeps the real keyboard focus)

    func insertForwardedText(_ text: String) {
        if replaceOnNextInput {
            field.stringValue = text
            replaceOnNextInput = false
        } else {
            field.stringValue += text
        }
        onTextChange?(field.stringValue)
    }

    func deleteBackwardForwarded() {
        if replaceOnNextInput {
            field.stringValue = ""
            replaceOnNextInput = false
        } else if !field.stringValue.isEmpty {
            field.stringValue.removeLast()
        }
        onTextChange?(field.stringValue)
    }

    func selectAllForwarded() {
        replaceOnNextInput = !field.stringValue.isEmpty
        field.currentEditor()?.selectAll(nil)
    }

    func findNextForwarded(backwards: Bool) { onSearch?(query, backwards) }

    func closeForwarded() { userClose() }

    func setStatus(_ text: String, notFound: Bool) {
        status.stringValue = text
        status.textColor = notFound ? .systemRed : .secondaryLabelColor
        field.textColor = notFound ? .systemRed : .labelColor
    }

    private func focusField() {
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    private func userClose() {
        close()
        onClose?()
    }

    @objc private func nextTapped() { onSearch?(query, false) }
    @objc private func previousTapped() { onSearch?(query, true) }
    @objc private func closeTapped() { userClose() }

    func controlTextDidChange(_ obj: Notification) {
        onTextChange?(field.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            // Return = next, Shift-Return = previous
            onSearch?(query, NSApp.currentEvent?.modifierFlags.contains(.shift) == true)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            userClose()
            return true
        }
        return false
    }
}

// MARK: - Bak keyboard bridge
//
// While Quick Look is open, Finder owns the keyboard: ⌘F opens Finder's search and letters
// select files. When the user turns on "Enable Search" in Bak, Bak watches the keyboard
// and forwards keys to this preview:
//   • Gor → Bak: a heartbeat every 0.5 s while the preview is on screen ("<id>|<searchOpen 0/1>").
//     Bak only intercepts anything while heartbeats keep arriving, so a closed or crashed
//     preview can never keep the keyboard.
//   • Bak → Gor: commands "<seq>|<target id or *>|<command>|<payload>", sent as a distributed
//     notification and also mirrored in Bak's defaults ("gorCommandLog"), polled here 4×/s as a backup.
//   • All of this runs only while "Enable Search" is on in Bak.
// Without Bak running, nothing here changes how the preview behaves.

fileprivate enum BakBridge {
    static let heartbeat = Notification.Name("com.alptugan.Bak.Gor.heartbeat")
    static let command = Notification.Name("com.alptugan.Bak.command")
    static let commandLogKey = "gorCommandLog"
    static let defaults = UserDefaults(suiteName: "com.alptugan.Bak")
    static let log = Logger(subsystem: "com.alptugan.Bak", category: "Gor")

    static func sequence(of line: String) -> Int {
        Int(line.split(separator: "|", maxSplits: 1).first ?? "") ?? 0
    }
}

extension PreviewViewController {
    fileprivate func startBakBridge() {
        // Ignore commands sent before this preview existed.
        let existing = BakBridge.defaults?.stringArray(forKey: BakBridge.commandLogKey) ?? []
        lastAppliedCommandSeq = max(lastAppliedCommandSeq, existing.map(BakBridge.sequence).max() ?? 0)

        if !isObservingBakCommands {
            DistributedNotificationCenter.default().addObserver(
                self,
                selector: #selector(handleBakCommandNotification(_:)),
                name: BakBridge.command,
                object: nil,
                suspensionBehavior: .deliverImmediately
            )
            isObservingBakCommands = true
        }

        bridgeTimer?.invalidate()
        bridgeTicks = 0
        // 4 checks a second: notifications are the main path, the defaults poll is only a backup.
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.bakBridgeTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        bridgeTimer = timer
        postBakHeartbeat()
    }

    fileprivate func stopBakBridge() {
        let wasRunning = bridgeTimer != nil || isObservingBakCommands
        bridgeTimer?.invalidate()
        bridgeTimer = nil
        if isObservingBakCommands {
            DistributedNotificationCenter.default().removeObserver(self, name: BakBridge.command, object: nil)
            isObservingBakCommands = false
        }
        // Tell Bak right away that this preview is gone, so it stops intercepting keys.
        guard wasRunning else { return }
        DistributedNotificationCenter.default().postNotificationName(
            BakBridge.heartbeat, object: "\(bridgeID)|gone", userInfo: nil, deliverImmediately: true
        )
    }

    private func bakBridgeTick() {
        guard view.window != nil else { return } // not on screen: no heartbeat, so Bak lets keys through
        bridgeTicks += 1
        if bridgeTicks % 2 == 0 { postBakHeartbeat() } // every 0.5 s
        pollBakCommandLog()
    }

    fileprivate func postBakHeartbeat() {
        guard view.window != nil else { return }
        let open = searchController?.isVisible == true ? 1 : 0
        DistributedNotificationCenter.default().postNotificationName(
            BakBridge.heartbeat, object: "\(bridgeID)|\(open)", userInfo: nil, deliverImmediately: true
        )
    }

    @objc private func handleBakCommandNotification(_ notification: Notification) {
        guard let line = notification.object as? String else { return }
        applyBakCommand(line)
    }

    private func pollBakCommandLog() {
        guard let lines = BakBridge.defaults?.stringArray(forKey: BakBridge.commandLogKey) else { return }
        for line in lines where BakBridge.sequence(of: line) > lastAppliedCommandSeq {
            applyBakCommand(line)
        }
    }

    private func applyBakCommand(_ line: String) {
        let parts = line.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3, let seq = Int(parts[0]), seq > lastAppliedCommandSeq else { return }
        lastAppliedCommandSeq = seq

        let target = parts[1]
        let command = parts[2]
        let payload = parts.count > 3 ? parts[3] : ""
        guard target == bridgeID || target == "*", view.window != nil else { return }
        BakBridge.log.debug("Command \(seq): \(command, privacy: .public)")

        if command == "open" {
            guard Self.isSearchEnabled else { return }
            openSearch()
            return
        }

        guard let bar = searchController, bar.isVisible else { return }
        switch command {
        case "insert": bar.insertForwardedText(payload)
        case "backspace": bar.deleteBackwardForwarded()
        case "selectall": bar.selectAllForwarded()
        case "enter", "next": bar.findNextForwarded(backwards: false)
        case "shift-enter", "prev": bar.findNextForwarded(backwards: true)
        case "escape": bar.closeForwarded()
        default: break
        }
    }
}
