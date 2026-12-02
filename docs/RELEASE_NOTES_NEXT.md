# Bak.Gor - v3.7

## Highlights

- Rebuilt Quick Look syntax highlighting around native macOS APIs to avoid the memory pressure and responsiveness issues of the previous JavaScript-based engine.
- Added bounded previews for large files: Bak.Gor reads at most 2 MB and renders up to 5,000 lines, with a clear truncation notice when a preview is limited.
- Improved perceived loading speed by displaying previews in 200-line pages as you scroll.
- Added cancellation and stale-result protection so changing the selected file does not allow older preview or highlighting work to overwrite the current preview.
- Added theme-aware native syntax colors and respects the theme selected in the Bak app.
- Added font-size support in the native preview.

## Supported Highlighting

Tree-sitter parsing is used for:

- Swift
- JSON and JSONC

Native token highlighting is available for:

- CSS and SCSS
- YAML and YML
- Rust
- EJS
- Property lists
- Python
- JavaScript, MJS, and CJS
- XML
- TOML

## Reliability and Performance

- Binary files are detected and rejected instead of being rendered as text.
- Only UTF-8 text is previewed, preventing incorrect decoding and unstable output.
- Highlighting happens off the main thread to keep Quick Look responsive.
- The prior `HighlighterSwift` / Highlight.js runtime is no longer used by the preview extension.

## Upgrade Notes

- Existing theme names remain supported and are mapped to native light or dark palettes.
- Syntax colors are intentionally native implementations rather than exact Highlight.js theme replicas.
- Large previews may be truncated by design to preserve Finder and Quick Look responsiveness.

## Known Limitations

- Native token highlighting prioritizes speed and bounded memory use; it is not a full language parser for every supported extension.
- Full syntax-tree parsing is currently provided for Swift and JSON/JSONC only.
