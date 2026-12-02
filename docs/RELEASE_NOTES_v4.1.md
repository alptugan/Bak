# Bak.Gör v4.1

Markdown files now open as formatted pages, code can show line numbers, and you can search inside any preview with ⌘F. The Bak app also has a new settings window.

<p align="center">
<img src="https://raw.githubusercontent.com/alptugan/Bak/main/docs/preview-markdown.png" width="100%">
</p>

## What's New

### Rendered Markdown
- Markdown files (`.md`, `.markdown`, `.mdown`, `.mkd`, …) get a **Code | Render** switch in the top-right corner of the preview.
- **Render** shows the formatted page: headings, lists, task lists, tables, code blocks, quotes, links, images and front matter.
- Obsidian syntax is supported: `[[wikilinks]]`, `![[image.png]]` embeds and `==highlights==`.
- Local images next to the Markdown file are shown, including Obsidian attachments in nearby subfolders.
- Choose whether Markdown opens as **Rendered** or **Code** in Bak → **Markdown → Opens as**.
- The **Code** view now highlights Markdown and HTML syntax.

### Line Numbers
- Turn on **Line numbers** in Bak → **Appearance** to show a line-number column next to the code.
- A wrapped line keeps one number, so the numbers match your editor.

<p align="center">
<img src="https://raw.githubusercontent.com/alptugan/Bak/main/docs/preview-code-line-numbers.png" width="100%">
</p>

### Search Inside the Preview (⌘F)
- Turn on **Enable Search** in Bak → **Search** to get a search button in every preview.
- While Quick Look is open, **⌘F** opens Bak.Gör's search bar at the top of the preview instead of Finder's search.
- In code, every match is highlighted, the current one in orange, with a counter such as `3 of 17`. The whole file is searched, not just the part shown on screen.
- In rendered Markdown, search jumps to each match on the page.
- **Return** / **⇧Return**, **↓** / **↑** or **⌘G** / **⇧⌘G** move between matches; **⌘V** pastes; **Esc** closes the bar.
- Search is **off by default**. It needs a one-time Accessibility permission (see Upgrade Notes).

### New Bak Settings Window
- Redesigned in the style of macOS System Settings, with a new app icon.
- Sections: **Extension** (status and Quick Look cache reset), **Appearance**, **Markdown** and **Search**.
- **Turn on Gor** shortcut that opens the right System Settings page when the extension is disabled.
- **Open Bak at login** option, and a menu-bar item while search is on.

<p align="center">
<img src="https://raw.githubusercontent.com/alptugan/Bak/main/docs/bak-settings.png" width="60%">
</p>

### Preview Controls
- The Code | Render switch and the search button are floating glass controls (Liquid Glass on macOS 26) placed so they don't cover the scroll bar.

## How Search Works (and Privacy)
Finder normally receives the keyboard while Quick Look is open, so the Bak app forwards keys to the preview. It only does this when **all** of these are true:

1. **Enable Search** is on.
2. Finder is the frontmost app.
3. A Bak.Gör preview is on screen right now.
4. Apart from ⌘F, the search bar is open.

Every other key goes to Finder as usual. Keys are never logged or stored. Quitting Bak gives the keyboard back to Finder completely, and with search off Bak doesn't watch the keyboard and previews run no background timers.

## Upgrade Notes
- **Using search after updating:** Bak is ad-hoc signed, so macOS treats every new version as a different app. Open **System Settings → Privacy & Security → Accessibility**, remove Bak with **−**, then add `/Applications/Bak.app` again with **+**. The old entry may still look switched on, but it no longer works.
- **Settings and open previews:** previews read settings when they open. Press Space again to see a change.
- **Quick Look location:** the extension switch is now under **System Settings → General → Login Items & Extensions → Quick Look** (**Gor**).
- **Network access:** the preview extension may now make outgoing connections, so web images in rendered Markdown (badges, remote screenshots) can load. Nothing else is sent anywhere.
- **Minimum macOS:** 15.7.

## Known Limitations
- **HTML files** are always shown by macOS's own HTML preview, which takes priority over third-party extensions, so they don't get the Code | Render switch or search.
- If another app installs its own Markdown Quick Look extension (for example Obsidian), turn it off under **Login Items & Extensions → Quick Look** so Bak.Gör handles `.md` files.
- The floating switch can cover a little content in the top-right corner of a rendered page.

## Install
1. Download `Bak.app` below and move it to `/Applications`.
2. If macOS says the app can't be opened: `xattr -cr /Applications/Bak.app`
3. Open Bak once, then enable **Gor** under **System Settings → General → Login Items & Extensions → Quick Look**.
4. Optional: turn on **Enable Search** in Bak and grant Accessibility access.

See the [README](https://github.com/alptugan/Bak#readme) for troubleshooting.
