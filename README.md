# Reader

A small, quiet macOS viewer for **PDF**, **Markdown** and **plain text** files.

![Reader showing a Markdown file](docs/screenshot.png)

- Markdown is rendered natively: headings, lists (nested and numbered), block quotes, code blocks, rules, tables, links, bold, italic, strikethrough and inline code.
- Opens from Finder (Open With, double-click, drag to the Dock icon) or by dropping files on a window. One window per file; merge them into tabs with Window > Merge All Windows.
- File > Open Recent, light and dark mode, text size that is remembered between launches.
- No timers, no web views, no network.

## Shortcuts

| Keys | Action |
|---|---|
| ⌘O | Open |
| ⌘F | Find (find bar for text, search field for PDF) |
| ⌘G / ⇧⌘G | Find next / previous (text) |
| Return in the PDF search field | Next match |
| ⌘= / ⌘- | Larger / smaller text (zoom for PDF) |

## Build

Requires the Xcode command line tools (Swift 6). No Xcode project, no dependencies.

```sh
./build.sh            # dist/Reader.app
./build.sh --test     # Markdown rendering self-test
./build.sh --dmg      # dist/Reader-1.0.dmg
./build.sh --install  # copy to /Applications
```

The app icon is drawn by `icon.swift` on the first build.

## Requirements

macOS 14 Sonoma or later, Apple silicon. The app is ad-hoc signed, so on another Mac the first launch needs right-click > Open.
