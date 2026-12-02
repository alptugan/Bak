//
//  MarkdownImageInliner.swift
//  Gor
//
//  The sandboxed web view in a Quick Look preview can't load files from disk, so relative
//  images in rendered Markdown (![](docs/shot.png), <img src="./a.png">, ![[a.png]]) show
//  as broken. This reads each local image in the extension and embeds it as a data: URI.
//

import Foundation

enum MarkdownImageInliner {
    private static let maxImageBytes = 20 * 1024 * 1024
    private static let maxTotalBytes = 80 * 1024 * 1024

    private static let mimeTypes: [String: String] = [
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif",
        "webp": "image/webp", "svg": "image/svg+xml", "bmp": "image/bmp", "ico": "image/x-icon",
        "tif": "image/tiff", "tiff": "image/tiff", "heic": "image/heic", "avif": "image/avif",
    ]

    /// Replaces local `<img src>` paths in `html` with data: URIs, resolved against `folder`.
    static func inlineLocalImages(in html: String, relativeTo folder: URL) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: #"(<img\b[^>]*?\bsrc\s*=\s*)(["'])(.*?)\2"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else { return html }

        let ns = html as NSString
        var result = ""
        var last = 0
        var totalBytes = 0
        var cache: [String: String] = [:]

        for match in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let srcRange = match.range(at: 3)
            let src = ns.substring(with: srcRange)

            var replacement: String? = cache[src]
            if replacement == nil,
               let fileURL = resolve(src, relativeTo: folder),
               let mime = mimeTypes[fileURL.pathExtension.lowercased()],
               let data = read(fileURL),
               totalBytes + data.count <= maxTotalBytes {
                totalBytes += data.count
                replacement = "data:\(mime);base64,\(data.base64EncodedString())"
                cache[src] = replacement
            }

            if let replacement {
                result += ns.substring(with: NSRange(location: last, length: srcRange.location - last))
                result += replacement
                last = NSMaxRange(srcRange)
            }
        }
        result += ns.substring(from: last)
        return result
    }

    // MARK: Helpers

    private static func resolve(_ rawSrc: String, relativeTo folder: URL) -> URL? {
        let src = unescapeHTML(rawSrc).trimmingCharacters(in: .whitespaces)
        guard !src.isEmpty, !src.hasPrefix("#") else { return nil }

        let lower = src.lowercased()
        if lower.hasPrefix("file://") {
            return URL(string: src)
        }
        // Remote, inline or other schemes: leave alone.
        if lower.range(of: #"^[a-z][a-z0-9+.-]*:"#, options: .regularExpression) != nil {
            return nil
        }

        // Drop "?query" / "#fragment" and undo %20 etc.
        var path = src
        if let cut = path.firstIndex(where: { $0 == "?" || $0 == "#" }) { path = String(path[..<cut]) }
        path = path.removingPercentEncoding ?? path

        let direct = path.hasPrefix("/")
            ? URL(fileURLWithPath: path)
            : folder.appendingPathComponent(path).standardizedFileURL
        if FileManager.default.fileExists(atPath: direct.path) { return direct }

        // Obsidian embeds often name just the file, kept in an attachments folder nearby.
        if !path.contains("/") {
            return findNearby(named: path, in: folder)
        }
        return nil
    }

    /// Looks for `name` in the subfolders of `folder` (two levels deep).
    private static func findNearby(named name: String, in folder: URL) -> URL? {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: folder,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return nil }

        var visited = 0
        for case let url as URL in enumerator {
            visited += 1
            if visited > 2000 { break }
            if enumerator.level > 2 { enumerator.skipDescendants(); continue }
            if url.lastPathComponent == name { return url }
        }
        return nil
    }

    private static func read(_ url: URL) -> Data? {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= maxImageBytes else { return nil }
        return try? Data(contentsOf: url)
    }

    private static func unescapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
