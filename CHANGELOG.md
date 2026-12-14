# Changelog

## 1.1 (2026-12-15)

### New look
- Liquid Glass design: glass toolbar and sidebar, plus floating glass controls for search results, page navigation and zoom that morph with spring animations.
- New app icon and brand mark: the ENTITY pixel E inside Reader's own open-book frame.
- Welcome window with an Open button, recent documents and a drop zone. It replaces the bare open panel at launch and returns from Window > Welcome to Reader (⇧⌘1).
- About window with version and project link.

### Easier to use
- PDF page thumbnails in a sidebar, a page field you can type into, and Single Page, Continuous Scroll and Two Pages layouts.
- Reader reopens each PDF on the page you were reading.
- Search runs as you type, highlights every match, counts results and steps through them with Return, ⌘G and ⇧⌘G, for PDFs and text alike.
- Markdown documents get a clickable heading outline in the sidebar.
- Password-protected PDFs open to an unlock card; damaged PDFs show a clear explanation; empty files show a friendly empty state.
- Text files in UTF-16 and legacy encodings open with the right characters.
- Print (⌘P) for every document, and Export as PDF (⇧⌘E) for Markdown and text, always printed on a light page.
- New View and Go menu commands with shortcuts: Actual Size, Zoom to Fit, page layouts, next, previous, first and last page, Go to Page.
- Help menu links to the guide and release notes.
- Honors Reduce Motion and Reduce Transparency.

### Faster
- Opening a 1,500-page PDF uses about 0.7 s of CPU instead of 2.1 to 2.6 s, and memory drops from about 105 MB to 81 MB. PDFKit's on-device page analysis now runs only for scanned PDFs, where it supplies searchable text.
- Idle CPU stays at 0%.

### Requirements
- macOS 26 Tahoe or later on Apple silicon (1.0 supports macOS 14 and 15).

## 1.0 (2026-12-08)

- First release: a document-based viewer for PDF, Markdown and plain text.
- Native Markdown rendering with headings, lists, quotes, code blocks, rules, tables and inline styles.
- PDF search field, remembered text size, light and dark mode, Open Recent and drag and drop.
