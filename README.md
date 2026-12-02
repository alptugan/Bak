<h1 align="center">Bak.Gör</h1>
<p align="center">A native macOS Quick Look extension on steroids. Experience instant syntax highlighting, rendered Markdown, line numbers and in-preview search right inside Finder.</p>

<p align="center">

<p align="center">
  <a href="https://github.com/alptugan/Bak/commits/main/">
    <img src="https://img.shields.io/github/commit-activity/t/alptugan/Bak?style=plastic&label=Commit%20History&labelColor=ffcc00&color=444" alt="GitHub commit activity" width="120" />
  </a>
</p>

</p>

<!--p align="center">﹏﹏ ‿︵ ﹏﹏</p-->

<p align="center">・・・・・・・・・・ ༄ ・・・・・・・・・・</p> 
<p align="center">
Download the app from <a href="https://github.com/alptugan/Bak/releases/latest">Releases</a><br>
(Requires macOS 15.7 or later).<br>
<strong style="color:#ff9900">⚠️ PLEASE FOLLOW "Installation" & "Troubleshoot" instructions ⚠️</strong>
</p>
<br>
<p align="center">
    <img src="./docs/bak-gor-v2.png" width="30%" align="middle" />
    <img src="./docs/bak-settings-frame.png" width="60%" align="middle" />
</p>

<p align="center"> ⁂ </p>

## Overview
Bak.Gör is a macOS Quick Look extension that previews plain-text-based files directly in Finder via the Space key. (`Xcode 26+`, `Swift 5.9+`, `macOS 15.7+`)

<p style="margin-top:20px" align="center">
<img src="./docs/bakgor-before-after.jpeg" width="100%">
</p>

## Features

### Syntax highlighting with themes
Source files open with syntax highlighting in the theme and font size you pick in `Bak.app` (28 themes, light and dark).

- **Highlighted:** `Swift`, `JSON`, `JavaScript` (`.js` `.mjs` `.cjs`), `CSS` / `SCSS`, `HTML`, `XML`, `Plist`, `YAML`, `TOML`, `Python`, `Rust`, `EJS`, `Markdown`
- **Previewed as plain text:** most other text-based files (`TypeScript`, `C`, `C++`, `Java`, `Ruby`, `Go`, `Bash`, `Processing (*.pde)`, `Arduino (*.ino)`, config files, …)

### Line numbers
Turn on **Line numbers** in `Bak.app` to show a line-number column next to the code. Wrapped lines keep a single number, so the numbers match your editor.

<p style="margin-top:20px" align="center">
<img src="./docs/preview-code-line-numbers.png" width="100%">
</p>

### Rendered Markdown
Markdown files (`.md`, `.markdown`, …) get a **Code | Render** switch in the top-right corner of the preview:

- **Render** shows the formatted page: headings, lists and task lists, tables, code blocks, quotes, links and images.
- Obsidian extras work too: `[[wikilinks]]`, `![[image.png]]` embeds, `==highlights==` and YAML front matter.
- **Code** shows the Markdown source with syntax highlighting.
- Choose which one opens first in `Bak.app` → **Markdown → Opens as**.

<p style="margin-top:20px" align="center">
<img src="./docs/preview-markdown.png" width="100%">
</p>

### Search inside the preview (⌘F)
With **Enable Search** turned on in `Bak.app`, previews get a search button (🔍), and **⌘F** opens it while Quick Look is open.

- **Code view:** every match is highlighted, the current match in orange, with a counter such as `3 of 17`.
- **Rendered Markdown:** jumps to each match in the page.
- **Return** / **⇧Return**, **↓** / **↑** or **⌘G** / **⇧⌘G** move between matches. **Esc** closes the search bar (press it again to close Quick Look).
- Search needs a one-time Accessibility permission. See [Optional: Search in Quick Look](#optional-search-in-quick-look-f).

### The Bak app
All options live in one window, styled after macOS System Settings:

<p style="margin-top:20px" align="center">
<img src="./docs/bak-settings.png" width="60%">
</p>

| Section | Options |
|---|---|
| **Extension** | Shows whether the Quick Look extension is active, and resets the Quick Look cache |
| **Appearance** | Theme, font size, line numbers |
| **Markdown** | Open Markdown as **Rendered** or **Code** |
| **Search** | **Enable Search**, Accessibility status, open Bak at login |

> [!NOTE]
> **HTML files** are always shown by macOS's own HTML preview, which takes priority over third-party Quick Look extensions. Bak.Gör can't replace it, so HTML files don't get the Code | Render switch or search.

<br/>
<p align="center"> ⁂ </p>

## Motivation
Whenever I need to quickly review a `CSS`, `JSON`, or any other source code file, I usually have to double-click and wait for the IDE like VS Code or Xcode to initialize. I just want to hit the Space key in Finder and see the formatted, syntax-highlighted inside of the document instantly. To overcome this tedious process, I've developed Bak.Gör. The name of the extension is derived from Turkish:

- **Bak** = Look
- **Gör** = See

<br/>
<p align="center"> ⁂ </p>

## Installation
1. Download the latest <a href="https://github.com/alptugan/Bak/releases/latest">release</a>.
2. Copy `Bak.app` to `/Applications`.
3. Launch the `Bak.app` ⚠️ **once**, and set your preferred theme and font size.
4. Open **System Settings → General → Login Items & Extensions → Quick Look** (on older macOS: **System Settings → General → Quick Look**).
5. Enable **Gor**.
6. Click on any source code file and hit space.

<p style="margin-top:20px" align="center">
<img src="./docs/bakgor02.jpeg" width="100%">
</p>

### Optional: Search in Quick Look (⌘F)
Turn on **Enable Search** to get a search button in previews. While Quick Look is open, Finder normally receives the keyboard (⌘F opens Finder's own search, typing jumps between files), so Bak forwards ⌘F and your typing to the preview's search bar instead.

1. Open `Bak.app` and turn on **Enable Search** (in the **Search** section).
2. Click **Grant Access…** and allow **Bak** in **System Settings → Privacy & Security → Accessibility**.
3. Wait until Bak shows **Keyboard helper: Running** (it changes to **Linked** after you open a preview).
   - If access shows **Granted** but the helper is **Not running**, remove Bak from the Accessibility list with **−**, then add it again with **+** (pick `/Applications/Bak.app`).
   - ⚠️ Do this **after every update or rebuild** of Bak. Bak is ad-hoc signed, so each new build looks like a different app to macOS, and the old permission stops working even though its switch still looks on.
4. Optional: turn on **Open Bak at login**. Bak needs to keep running (it lives in the menu bar) for search to work.

Bak only takes keys while Finder is in front **and** a Bak.Gör preview is open; everything else goes to Finder as usual. Quitting Bak gives the keyboard back to Finder completely. With **Enable Search** off, previews show no search button and Bak doesn't watch the keyboard at all.

<br/>
<p align="center"> ⁂ </p>

## How to Add New File Types?


## Troubleshoot
1. If the extension doesn't preview `CSS` files, try the followings;

    - While holding down `Option` key, right-click on the `Finder` icon and choose `relaunch`

        or

    - Reset Quick Look cache and try again. Or use the **Reset** button in the app (**Extension → Quick Look cache**).


2. **The app cannot be opened**, etc... Gate Keeper related issues. Refer to the [section](https://github.com/alptugan/icns-creator#option-1-disable-the-gate-keeper-recommended).
    - Sometimes unsigned apps should be dequaratined. Refer to run the following code or use apps like [this](https://github.com/alienator88/Sentinel/tree/main). 
    
        Run this command to strip away the Apple quarantine flag (which is attached automatically when the file is downloaded or transferred):
    
        `xattr -cr /Applications/Bak.app` 
    - Run this command to force a fresh Ad-Hoc signature onto the app using the new Mac's internal security credentials:

        `codesign --force --deep --sign - /Applications/Bak.app`

3. **No search button in previews, ⌘F still opens Finder's search, or typing jumps between files.**
    - Check that **Enable Search** is on in `Bak.app` and that Bak is running (magnifier icon in the menu bar).
    - If Bak shows **Not running** while Accessibility says **Granted**: remove Bak from **System Settings → Privacy & Security → Accessibility** with **−** and add it again. This is needed after every update or rebuild.
    - Debug log: `log stream --predicate 'subsystem == "com.alptugan.Bak"' --level debug`

4. **Markdown opens with another app's preview (e.g. Obsidian).** Other apps can install their own Markdown Quick Look extension. Turn theirs off in **System Settings → General → Login Items & Extensions → Quick Look**.

5. **Settings don't change an open preview.** Previews read the settings when they open. Press Space again (or select another file) to see the change.


<br/>
<p align="center"> ⁂ </p>

## Architecture
- Bak — Host SwiftUI app: settings window, menu-bar item and the keyboard helper for search
- Gor — Quick Look Preview Extension (the actual previewer)
- License: [GPL-3.0](https://github.com/alptugan/Bak/blob/6051b31ce56e64833cc7b989cf78af2a700491c6/LICENSE)

```shell
Bak/
├── BakApp.swift                            # App entry point, menu-bar item
├── ContentView.swift                       # Settings window
├── KeyboardHelper.swift                    # Forwards ⌘F / typing to the preview's search (Accessibility)
Gor/
├── PreviewViewController.swift             # QL preview: highlighting, Code/Render switch, search, glass controls
├── MarkdownHTMLRenderer.swift              # Markdown → HTML for the Render view (no dependencies)
├── LineNumberRulerView.swift               # Line-number column
├── PreviewProvider.swift                   # Data-based QL provider (unused)
├── Info.plist                              # Extension config & supported UTIs
├── Base.lproj/PreviewViewController.xib
```

<br/>
<p align="center"> ⁂ </p>

## Dependencies & Acknowledgments
- **[SwiftTreeSitter](https://github.com/tree-sitter/swift-tree-sitter)** and **[Tree-sitter](https://github.com/tree-sitter/tree-sitter)** (MIT) power the Swift and JSON highlighting, with the **[tree-sitter-swift](https://github.com/alex-pinkus/tree-sitter-swift)** and **[tree-sitter-json](https://github.com/tree-sitter/tree-sitter-json)** grammars (MIT).
- Other languages and the Markdown renderer use Bak.Gör's own built-in code, with no extra packages.

<br/>
<p align="center"> ⁂ </p>

## Contact

If you have any questions, suggestions, or feedback, please feel free to use Issues section.
