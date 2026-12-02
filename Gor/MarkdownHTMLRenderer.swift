//
//  MarkdownHTMLRenderer.swift
//  Gor
//
//  A small, dependency-free Markdown → HTML converter for the Quick Look "Render" view.
//  Covers GitHub-flavoured Markdown basics (headings, lists, task lists, tables, fenced code,
//  blockquotes, links, images, reference links, emphasis, strikethrough) plus Obsidian
//  extras ([[wikilinks]], ![[embeds]], ==highlight==, YAML front matter).
//

import Foundation

enum MarkdownHTMLRenderer {
    /// Colours are CSS colour strings (e.g. "#1e2430").
    struct Style {
        var background: String
        var foreground: String
        var link: String
        var codeBackground: String
        var border: String
        var muted: String
        var fontSize: Double
    }

    /// Full HTML document, ready for `WKWebView.loadHTMLString`.
    static func document(from markdown: String, title: String, style: Style) -> String {
        let body = render(markdown)
        return """
        <!doctype html>
        <html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escapeHTML(title))</title>
        <style>\(css(style))</style>
        </head><body><main>
        \(body)
        </main></body></html>
        """
    }

    /// Body HTML only.
    static func render(_ markdown: String) -> String {
        var renderer = Renderer()
        return renderer.render(markdown)
    }

    // MARK: - CSS

    private static func css(_ s: Style) -> String {
        """
        :root { color-scheme: light dark; }
        html, body { margin: 0; background: \(s.background); color: \(s.foreground); }
        body { font-family: -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif;
               font-size: \(s.fontSize)px; line-height: 1.6; -webkit-font-smoothing: antialiased; }
        main { max-width: 880px; margin: 0 auto; padding: 28px 36px 56px; }
        h1, h2, h3, h4, h5, h6 { line-height: 1.25; margin: 1.4em 0 .6em; font-weight: 650; }
        h1 { font-size: 2em; border-bottom: 1px solid \(s.border); padding-bottom: .3em; }
        h2 { font-size: 1.5em; border-bottom: 1px solid \(s.border); padding-bottom: .3em; }
        h3 { font-size: 1.25em; } h4 { font-size: 1em; } h5 { font-size: .9em; } h6 { font-size: .85em; color: \(s.muted); }
        main > :first-child { margin-top: 0; }
        p, ul, ol, blockquote, table, pre { margin: 0 0 1em; }
        a, .wikilink { color: \(s.link); text-decoration: none; }
        a:hover { text-decoration: underline; }
        code, pre, kbd { font-family: ui-monospace, "SF Mono", Menlo, monospace; font-size: .88em; }
        code { background: \(s.codeBackground); padding: .15em .4em; border-radius: 4px; }
        pre { background: \(s.codeBackground); padding: 12px 16px; border-radius: 6px; overflow: auto; line-height: 1.45; }
        pre code { background: none; padding: 0; font-size: 1em; }
        pre.frontmatter { opacity: .7; }
        blockquote { padding: 0 1em; color: \(s.muted); border-left: 4px solid \(s.border); }
        ul, ol { padding-left: 2em; } li + li { margin-top: .25em; }
        li.task { list-style: none; } li.task > input { margin: 0 .45em 0 -1.4em; vertical-align: middle; }
        table { border-collapse: collapse; display: block; overflow: auto; }
        th, td { border: 1px solid \(s.border); padding: 6px 13px; }
        th { font-weight: 600; } tr:nth-child(2n) td { background: \(s.codeBackground); }
        img { max-width: 100%; }
        hr { border: 0; border-top: 1px solid \(s.border); margin: 1.6em 0; }
        mark { background: #ffd54a; color: #111; padding: 0 .15em; border-radius: 2px; }
        del { opacity: .7; }
        """
    }

    // MARK: - Helpers

    static func escapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Regex replace with a closure receiving the capture groups (index 0 = whole match).
    fileprivate static func replace(
        _ s: String,
        _ pattern: String,
        options: NSRegularExpression.Options = [],
        _ transform: ([String]) -> String
    ) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return s }
        let ns = s as NSString
        let matches = re.matches(in: s, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return s }

        var result = ""
        var last = 0
        for m in matches {
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            var groups: [String] = []
            for g in 0..<m.numberOfRanges {
                let r = m.range(at: g)
                groups.append(r.location == NSNotFound ? "" : ns.substring(with: r))
            }
            result += transform(groups)
            last = NSMaxRange(m.range)
        }
        result += ns.substring(from: last)
        return result
    }

    fileprivate static func firstMatch(_ s: String, _ pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { g in
            let r = m.range(at: g)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }
}

// MARK: - Renderer

private struct Renderer {
    private typealias R = MarkdownHTMLRenderer
    private var references: [String: (url: String, title: String?)] = [:]
    private var usedSlugs: [String: Int] = [:]

    mutating func render(_ markdown: String) -> String {
        var lines = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map(Self.expandLeadingTabs)

        var html = ""

        // YAML front matter
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let end = lines.dropFirst().firstIndex(where: { ["---", "..."].contains($0.trimmingCharacters(in: .whitespaces)) }) {
            let yaml = lines[1..<end].joined(separator: "\n")
            html += "<pre class=\"frontmatter\"><code>\(R.escapeHTML(yaml))</code></pre>\n"
            lines.removeSubrange(0...end)
        }

        // Reference-style link definitions:  [id]: url "title"
        lines = lines.filter { line in
            guard let m = R.firstMatch(line, #"^ {0,3}\[([^\]]+)\]:\s*<?(\S+?)>?(?:\s+["'(](.+)["')])?\s*$"#) else { return true }
            references[m[1].lowercased()] = (m[2], m[3].isEmpty ? nil : m[3])
            return false
        }

        html += renderBlocks(lines)
        return html
    }

    // MARK: Blocks

    private mutating func renderBlocks(_ lines: [String], tight: Bool = false) -> String {
        var html = ""
        var paragraph: [String] = []
        var i = 0

        func flush(_ html: inout String, _ paragraph: inout [String], _ renderer: inout Renderer) {
            guard !paragraph.isEmpty else { return }
            let text = renderer.inlineLines(paragraph)
            html += tight ? text + "\n" : "<p>\(text)</p>\n"
            paragraph.removeAll()
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                flush(&html, &paragraph, &self)
                i += 1
                continue
            }

            // Fenced code block
            if let fence = R.firstMatch(line, #"^( {0,3})(`{3,}|~{3,})\s*([^`\s]*)"#) {
                flush(&html, &paragraph, &self)
                let marker = fence[2]
                let indent = fence[1].count
                let lang = fence[3]
                var code: [String] = []
                i += 1
                while i < lines.count {
                    let l = lines[i]
                    let t = l.trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix(String(marker.first!)) && t.allSatisfy({ $0 == marker.first! }) && t.count >= marker.count {
                        i += 1
                        break
                    }
                    code.append(String(l.dropFirst(min(indent, Self.leadingSpaces(l)))))
                    i += 1
                }
                let cls = lang.isEmpty ? "" : " class=\"language-\(R.escapeHTML(lang))\""
                html += "<pre><code\(cls)>\(R.escapeHTML(code.joined(separator: "\n")))</code></pre>\n"
                continue
            }

            // ATX heading
            if let h = R.firstMatch(line, #"^ {0,3}(#{1,6})(?:\s+(.*?))?(?:\s+#+)?\s*$"#) {
                flush(&html, &paragraph, &self)
                html += heading(level: h[1].count, text: h[2])
                i += 1
                continue
            }

            // Setext heading (text underlined with === or ---)
            if !paragraph.isEmpty, let s = R.firstMatch(line, #"^ {0,3}(=+|-+)\s*$"#) {
                let text = paragraph.joined(separator: " ")
                paragraph.removeAll()
                html += heading(level: s[1].hasPrefix("=") ? 1 : 2, text: text)
                i += 1
                continue
            }

            // Horizontal rule
            if Self.isHorizontalRule(line) {
                flush(&html, &paragraph, &self)
                html += "<hr>\n"
                i += 1
                continue
            }

            // Blockquote (Obsidian callouts render as plain quotes)
            if trimmed.hasPrefix(">") {
                flush(&html, &paragraph, &self)
                var inner: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix(">") {
                        var stripped = String(t.dropFirst())
                        if stripped.hasPrefix(" ") { stripped.removeFirst() }
                        inner.append(stripped)
                    } else if !t.isEmpty, !(inner.last ?? "").isEmpty {
                        inner.append(t) // lazy continuation
                    } else {
                        break
                    }
                    i += 1
                }
                html += "<blockquote>\n\(renderBlocks(inner))</blockquote>\n"
                continue
            }

            // Table
            if paragraph.isEmpty, line.contains("|"), i + 1 < lines.count, Self.isTableSeparator(lines[i + 1]) {
                html += table(lines, &i)
                continue
            }

            // List
            if Self.listMarker(line) != nil {
                flush(&html, &paragraph, &self)
                html += list(lines, &i)
                continue
            }

            // Raw HTML block
            if paragraph.isEmpty, R.firstMatch(trimmed, #"^<(?:/?[A-Za-z][A-Za-z0-9-]*[\s/>]|/?[A-Za-z][A-Za-z0-9-]*$|!--)"#) != nil {
                var block: [String] = []
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    block.append(lines[i])
                    i += 1
                }
                html += block.joined(separator: "\n") + "\n"
                continue
            }

            // Indented code block
            if paragraph.isEmpty, line.hasPrefix("    ") {
                var code: [String] = []
                while i < lines.count {
                    let l = lines[i]
                    if l.hasPrefix("    ") {
                        code.append(String(l.dropFirst(4)))
                    } else if l.trimmingCharacters(in: .whitespaces).isEmpty,
                              i + 1 < lines.count, lines[i + 1].hasPrefix("    ") {
                        code.append("")
                    } else {
                        break
                    }
                    i += 1
                }
                html += "<pre><code>\(R.escapeHTML(code.joined(separator: "\n")))</code></pre>\n"
                continue
            }

            paragraph.append(line)
            i += 1
        }

        flush(&html, &paragraph, &self)
        return html
    }

    private mutating func heading(level: Int, text: String) -> String {
        let plain = text.trimmingCharacters(in: .whitespaces)
        var slug = plain.lowercased()
            .replacingOccurrences(of: #"[^\p{L}\p{N}\s-]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"\s+"#, with: "-", options: .regularExpression)
        if let count = usedSlugs[slug] {
            usedSlugs[slug] = count + 1
            slug += "-\(count)"
        } else {
            usedSlugs[slug] = 1
        }
        return "<h\(level) id=\"\(R.escapeHTML(slug))\">\(inline(plain))</h\(level)>\n"
    }

    // MARK: Lists

    private struct ListMarker {
        let indent: Int
        let ordered: Bool
        let start: Int
        let contentOffset: Int
    }

    private static func listMarker(_ line: String) -> ListMarker? {
        guard let m = R.firstMatch(line, #"^( *)([-*+]|(\d{1,9})[.)])( +|$)"#) else { return nil }
        if isHorizontalRule(line) { return nil }
        let indent = m[1].count
        let spacing = m[4].count
        let markerWidth = m[2].count
        // More than 4 spaces after the marker means indented code inside the item; count only one.
        let contentOffset = indent + markerWidth + (spacing > 4 || spacing == 0 ? 1 : spacing)
        return ListMarker(indent: indent, ordered: !m[3].isEmpty, start: Int(m[3]) ?? 1, contentOffset: contentOffset)
    }

    private mutating func list(_ lines: [String], _ i: inout Int) -> String {
        guard let first = Self.listMarker(lines[i]) else { return "" }
        var items: [[String]] = []
        var offset = first.contentOffset
        var loose = false

        while i < lines.count {
            let line = lines[i]
            let blank = line.trimmingCharacters(in: .whitespaces).isEmpty

            if let m = Self.listMarker(line), m.indent < offset {
                guard m.ordered == first.ordered, m.indent <= first.indent + 3 else { break }
                if let last = items.last?.last, last.isEmpty { loose = true }
                let content = line.count >= m.contentOffset ? String(line.dropFirst(m.contentOffset)) : ""
                items.append([content])
                offset = m.contentOffset
                i += 1
                continue
            }

            if blank {
                // Keep going only if the list continues after the blank line(s).
                var j = i + 1
                while j < lines.count, lines[j].trimmingCharacters(in: .whitespaces).isEmpty { j += 1 }
                guard j < lines.count else { break }
                let next = lines[j]
                let continuesItem = Self.leadingSpaces(next) >= offset
                let nextItem = Self.listMarker(next).map { $0.ordered == first.ordered && $0.indent < offset } ?? false
                guard continuesItem || nextItem else { break }
                items[items.count - 1].append("")
                i += 1
                continue
            }

            if Self.leadingSpaces(line) >= offset {
                items[items.count - 1].append(String(line.dropFirst(offset)))
                i += 1
                continue
            }

            // Lazy paragraph continuation
            let previous = items.last?.last ?? ""
            if !previous.isEmpty,
               Self.listMarker(line) == nil,
               !Self.isHorizontalRule(line),
               R.firstMatch(line, #"^ {0,3}(#{1,6}\s|`{3,}|~{3,}|>)"#) == nil {
                items[items.count - 1].append(line.trimmingCharacters(in: .whitespaces))
                i += 1
                continue
            }
            break
        }

        let tag = first.ordered ? "ol" : "ul"
        let startAttr = first.ordered && first.start != 1 ? " start=\"\(first.start)\"" : ""
        var html = "<\(tag)\(startAttr)>\n"
        for var item in items {
            while item.last?.isEmpty == true { item.removeLast() }
            var cls = ""
            var checkbox = ""
            if let firstLine = item.first, let task = R.firstMatch(firstLine, #"^\[([ xX])\]\s+"#) {
                cls = " class=\"task\""
                checkbox = "<input type=\"checkbox\" disabled\(task[1] == " " ? "" : " checked")>"
                item[0] = String(firstLine.dropFirst(task[0].count))
            }
            let content = renderBlocks(item, tight: !loose).trimmingCharacters(in: .whitespacesAndNewlines)
            html += "<li\(cls)>\(checkbox)\(content)</li>\n"
        }
        html += "</\(tag)>\n"
        return html
    }

    // MARK: Tables

    private static func isTableSeparator(_ line: String) -> Bool {
        R.firstMatch(line, #"^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$"#) != nil && line.contains("-")
            && (line.contains("|") || line.contains(":"))
    }

    private static func tableCells(_ line: String) -> [String] {
        var row = line.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "\\|", with: "\u{E002}")
        if row.hasPrefix("|") { row.removeFirst() }
        if row.hasSuffix("|") { row.removeLast() }
        return row.components(separatedBy: "|").map {
            $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{E002}", with: "|")
        }
    }

    private mutating func table(_ lines: [String], _ i: inout Int) -> String {
        let header = Self.tableCells(lines[i])
        let aligns: [String] = Self.tableCells(lines[i + 1]).map { cell in
            switch (cell.hasPrefix(":"), cell.hasSuffix(":")) {
            case (true, true): return " style=\"text-align:center\""
            case (false, true): return " style=\"text-align:right\""
            case (true, false): return " style=\"text-align:left\""
            default: return ""
            }
        }
        func align(_ c: Int) -> String { c < aligns.count ? aligns[c] : "" }

        var html = "<table>\n<thead><tr>"
        for (c, cell) in header.enumerated() { html += "<th\(align(c))>\(inline(cell))</th>" }
        html += "</tr></thead>\n<tbody>\n"
        i += 2
        while i < lines.count, lines[i].contains("|"), !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
            let cells = Self.tableCells(lines[i])
            html += "<tr>"
            for c in 0..<header.count {
                html += "<td\(align(c))>\(c < cells.count ? inline(cells[c]) : "")</td>"
            }
            html += "</tr>\n"
            i += 1
        }
        html += "</tbody></table>\n"
        return html
    }

    // MARK: Inline

    /// Paragraph lines: two trailing spaces or a trailing backslash make a hard line break.
    private func inlineLines(_ lines: [String]) -> String {
        var parts: [String] = []
        for (index, raw) in lines.enumerated() {
            let line = String(raw.drop(while: { $0 == " " }))
            let isLast = index == lines.count - 1
            if !isLast, line.hasSuffix("  ") {
                parts.append(inline(line.trimmingCharacters(in: .whitespaces)) + "<br>")
            } else if !isLast, line.hasSuffix("\\") {
                parts.append(inline(String(line.dropLast())) + "<br>")
            } else {
                parts.append(inline(line.trimmingCharacters(in: .whitespaces)))
            }
        }
        return parts.joined(separator: "\n")
    }

    private func inline(_ text: String) -> String {
        var stash: [String] = []
        func keep(_ html: String) -> String {
            stash.append(html)
            return "\u{E000}\(stash.count - 1)\u{E001}"
        }

        var s = text

        // Backslash escapes
        s = R.replace(s, #"\\([\\`*_{}\[\]()#+\-.!|~<>=])"#) { keep(R.escapeHTML($0[1])) }

        // Code spans
        s = R.replace(s, #"(`+)([\s\S]*?[^`])\1(?!`)"#) { g in
            var code = g[2]
            if code.hasPrefix(" "), code.hasSuffix(" "), code.count > 2 { code = String(code.dropFirst().dropLast()) }
            return keep("<code>\(R.escapeHTML(code))</code>")
        }

        // Autolinks <https://…> and <name@host>
        s = R.replace(s, #"<((?:https?|ftp|mailto):[^\s<>]+)>"#) { g in
            keep("<a href=\"\(R.escapeHTML(g[1]))\">\(R.escapeHTML(g[1]))</a>")
        }
        s = R.replace(s, #"<([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})>"#) { g in
            keep("<a href=\"mailto:\(R.escapeHTML(g[1]))\">\(R.escapeHTML(g[1]))</a>")
        }

        // Inline raw HTML tags and comments
        s = R.replace(s, #"<!--[\s\S]*?-->|</?[A-Za-z][A-Za-z0-9-]*(?:\s+[^<>]*?)?/?>"#) { keep($0[0]) }

        // Obsidian embeds ![[file.png|alt]] and wikilinks [[Note#Heading|Alias]]
        s = R.replace(s, #"!\[\[([^\]|]+)(?:\|([^\]]*))?\]\]"#) { g in
            let target = g[1].trimmingCharacters(in: .whitespaces)
            let src = target.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? target
            let isImage = R.firstMatch(target.lowercased(), #"\.(png|jpe?g|gif|webp|svg|bmp|tiff?|heic|avif)$"#) != nil
            if isImage {
                let width = Int(g[2]).map { " width=\"\($0)\"" } ?? ""
                let alt = g[2].isEmpty || !width.isEmpty ? target : g[2]
                return keep("<img src=\"\(R.escapeHTML(src))\" alt=\"\(R.escapeHTML(alt))\"\(width)>")
            }
            return keep("<span class=\"wikilink\">↳ \(R.escapeHTML(target))</span>")
        }
        s = R.replace(s, #"\[\[([^\]|]+)(?:\|([^\]]*))?\]\]"#) { g in
            let label = g[2].isEmpty ? g[1] : g[2]
            return keep("<span class=\"wikilink\">\(R.escapeHTML(label))</span>")
        }

        let urlPart = #"<?([^\s()<>]*(?:\([^\s()]*\)[^\s()<>]*)*)>?(?:\s+(?:"([^"]*)"|'([^']*)'|\(([^)]*)\)))?"#
        let labelPart = #"\[((?:[^\[\]]|\[[^\[\]]*\])*)\]"#

        // Images ![alt](src "title")
        s = R.replace(s, "!" + labelPart + #"\(\s*"# + urlPart + #"\s*\)"#) { g in
            let title = [g[3], g[4], g[5]].first { !$0.isEmpty }
            return keep(image(src: g[2], alt: g[1], title: title))
        }

        // Links [text](href "title")
        s = R.replace(s, labelPart + #"\(\s*"# + urlPart + #"\s*\)"#) { g in
            let title = [g[3], g[4], g[5]].first { !$0.isEmpty }
            return keep(link(href: g[2], label: g[1], title: title))
        }

        // Reference images/links ![alt][id], [text][id], [text][], [text]
        if !references.isEmpty {
            s = R.replace(s, "(!?)" + labelPart + #"(?:\[([^\]]*)\])?"#) { g in
                let id = (g[3].isEmpty ? g[2] : g[3]).lowercased()
                guard let ref = references[id] else { return g[0] }
                return keep(g[1] == "!" ? image(src: ref.url, alt: g[2], title: ref.title)
                                        : link(href: ref.url, label: g[2], title: ref.title))
            }
        }

        // Escape whatever is left as text
        s = s.replacingOccurrences(of: "&(?!#?[A-Za-z0-9]+;)", with: "&amp;", options: .regularExpression)
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")

        // Bare URLs (GitHub style)
        s = R.replace(s, #"(?<![\w"'=/])(https?://[^\s<\x{E000}]+[^\s<.,:;"')\]!?\x{E000}])"#) { g in
            keep("<a href=\"\(g[1])\">\(g[1])</a>")
        }

        // Emphasis
        s = R.replace(s, #"\*\*\*(?=\S)([\s\S]*?\S)\*\*\*"#) { "<strong><em>\($0[1])</em></strong>" }
        s = R.replace(s, #"\*\*(?=\S)([\s\S]*?\S)\*\*"#) { "<strong>\($0[1])</strong>" }
        s = R.replace(s, #"(?<![\p{L}\p{N}_])__(?=\S)([\s\S]*?\S)__(?![\p{L}\p{N}_])"#) { "<strong>\($0[1])</strong>" }
        s = R.replace(s, #"(?<!\*)\*(?=[^\s*])([\s\S]*?[^\s*])\*(?!\*)"#) { "<em>\($0[1])</em>" }
        s = R.replace(s, #"(?<![\p{L}\p{N}_])_(?=[^\s_])([\s\S]*?[^\s_])_(?![\p{L}\p{N}_])"#) { "<em>\($0[1])</em>" }
        s = R.replace(s, #"~~(?=\S)([\s\S]*?\S)~~"#) { "<del>\($0[1])</del>" }
        s = R.replace(s, #"==(?=\S)([\s\S]*?\S)=="#) { "<mark>\($0[1])</mark>" }

        // Restore stashed HTML
        s = R.replace(s, "\u{E000}(\\d+)\u{E001}") { g in
            Int(g[1]).flatMap { $0 < stash.count ? stash[$0] : nil } ?? ""
        }
        return s
    }

    private func image(src: String, alt: String, title: String?) -> String {
        let titleAttr = title.map { " title=\"\(R.escapeHTML($0))\"" } ?? ""
        return "<img src=\"\(R.escapeHTML(src))\" alt=\"\(R.escapeHTML(alt))\"\(titleAttr)>"
    }

    private func link(href: String, label: String, title: String?) -> String {
        let titleAttr = title.map { " title=\"\(R.escapeHTML($0))\"" } ?? ""
        return "<a href=\"\(R.escapeHTML(href))\"\(titleAttr)>\(inline(label))</a>"
    }

    // MARK: Line utilities

    private static func leadingSpaces(_ line: String) -> Int {
        line.prefix(while: { $0 == " " }).count
    }

    private static func expandLeadingTabs(_ line: String) -> String {
        guard line.hasPrefix("\t") || line.hasPrefix(" ") else { return line }
        var prefix = ""
        var rest = Substring(line)
        while let c = rest.first, c == " " || c == "\t" {
            prefix += c == "\t" ? String(repeating: " ", count: 4 - prefix.count % 4) : " "
            rest = rest.dropFirst()
        }
        return prefix + rest
    }

    private static func isHorizontalRule(_ line: String) -> Bool {
        R.firstMatch(line, #"^ {0,3}([-*_])(?:\s*\1){2,}\s*$"#) != nil
    }
}
