# Reader

A calm, fast macOS viewer for **PDF**, **Markdown** and **plain text**, built with Liquid Glass.

![Reader showing a PDF with page thumbnails and search results](docs/pdf.png)

## Highlights

- **Liquid Glass throughout.** Glass toolbar and sidebar, plus floating glass controls for search results, pages and zoom that morph smoothly as you search.
- **PDF reading.** Page thumbnails, a page field you can type into, single page, continuous or two-page layouts, zoom to fit, and Reader reopens every PDF on the page you left it.
- **Fast search.** Find runs as you type, highlights every match and shows "3 of 12 matches". Return, ⌘G and ⇧⌘G step through them.
- **Markdown, rendered natively.** Headings, nested and numbered lists, block quotes, code blocks, rules, tables, links, bold, italic, strikethrough and inline code. A clickable outline of the headings sits in the sidebar.
- **Protected and damaged files handled well.** Password-protected PDFs open to an unlock card; damaged PDFs and empty files explain themselves clearly.
- **Welcome window.** Open a file, pick from recent documents or drop files onto it.
- **Print and export.** Print any document, and save Markdown or text as a PDF with File > Export as PDF.
- **Light on your Mac.** No timers, no web views, no network. Idle CPU stays at 0%, and opening a large PDF uses about a third of the CPU Reader 1.0 needed.
- Respects Reduce Motion and Reduce Transparency, light and dark mode, and full keyboard control.

| Markdown with outline | Light mode |
|---|---|
| ![Markdown document with heading outline](docs/markdown.png) | ![Markdown document in light mode](docs/markdown-light.png) |

![Welcome window with recent documents](docs/welcome.png)

## Shortcuts

| Keys | Action |
|---|---|
| ⌘O | Open |
| ⇧⌘1 | Welcome window |
| ⌘F | Find |
| Return, ⌘G / ⇧⌘G | Next / previous match |
| ⌘= / ⌘- | Zoom in / out (text size for Markdown and text) |
| ⌘0 | Actual size |
| ⌘9 | Zoom to fit (PDF) |
| ⌥⌘↓ / ⌥⌘↑ | Next / previous page |
| ⌘↓ / ⌘↑ | Last / first page |
| ⌥⌘G | Go to page (PDF) |
| ⌃⌘S | Show or hide the sidebar |
| ⌘P | Print |
| ⇧⌘E | Export as PDF (Markdown and text) |

## Install

Download `Reader-1.1.dmg` from [Releases](https://github.com/kkjjkamal123/Reader/releases), open it and drag Reader to Applications. The app is ad-hoc signed, so the first launch on a new Mac needs right-click > Open.

Requires macOS 26 Tahoe or later on Apple silicon. Reader 1.0 remains available for macOS 14 and 15.

## Build

Requires the Xcode command line tools (Swift 6). No Xcode project, no dependencies.

```sh
./build.sh            # dist/Reader.app
./build.sh --test     # self-test: Markdown rendering, text decoding, brand mark
./build.sh --dmg      # dist/Reader-1.1.dmg
./build.sh --install  # quit Reader, then copy it to /Applications
```

The app icon is drawn by the app itself (`Reader --icon <file.png>`) on the first build: the ENTITY pixel E inside Reader's open-book frame.

See [CHANGELOG.md](CHANGELOG.md) for what changed in each version.
