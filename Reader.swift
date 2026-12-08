import SwiftUI
import PDFKit
import UniformTypeIdentifiers

@main
enum Main {
    static func main() {
        if CommandLine.arguments.contains("--self-test") { exit(selfTest()) }
        ReaderApp.main()
    }
}

struct ReaderApp: App {
    var body: some Scene {
        DocumentGroup(viewing: ReaderDocument.self) { DocView(doc: $0.document) }
            .defaultSize(width: 820, height: 900)
            .commands { TextEditingCommands() }
    }
}

extension UTType {
    static let markdown = UTType(importedAs: "net.daringfireball.markdown", conformingTo: .plainText)
}

struct ReaderDocument: FileDocument {
    enum Content { case pdf(PDFDocument), text(String, markdown: Bool) }
    static let readableContentTypes: [UTType] = [.pdf, .markdown, .plainText]
    let content: Content

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        if configuration.contentType.conforms(to: .pdf) {
            guard let pdf = PDFDocument(data: data) else { throw CocoaError(.fileReadCorruptFile) }
            content = .pdf(pdf)
        } else {
            let s = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? ""
            content = .text(s, markdown: configuration.contentType.conforms(to: .markdown))
        }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        throw CocoaError(.featureUnsupported)
    }
}

struct DocView: View {
    let doc: ReaderDocument
    @AppStorage("fontSize") private var fontSize = 16.0
    @State private var pdfView = ReaderPDFView()
    @State private var query = ""
    @Environment(\.openDocument) private var openDocument

    var body: some View {
        Group {
            switch doc.content {
            case .pdf(let pdf):
                PDFViewer(view: pdfView, doc: pdf)
                    .searchable(text: $query, prompt: "Find")
                    .onSubmit(of: .search) { findNext(in: pdf) }
            case .text(let s, let md):
                TextViewer(text: s, markdown: md, size: fontSize)
            }
        }
        .frame(minWidth: 480, minHeight: 360)
        .toolbar {
            Button("Smaller", systemImage: "textformat.size.smaller") { zoom(-2) }
                .keyboardShortcut("-")
            Button("Larger", systemImage: "textformat.size.larger") { zoom(2) }
                .keyboardShortcut("=")
        }
        .dropDestination(for: URL.self) { urls, _ in
            Task { for u in urls { try? await openDocument(at: u) } }
            return !urls.isEmpty
        }
    }

    private func zoom(_ step: Double) {
        if case .pdf = doc.content {
            step > 0 ? pdfView.zoomIn(nil) : pdfView.zoomOut(nil)
        } else {
            fontSize = min(40, max(10, fontSize + step))
        }
    }

    private func findNext(in pdf: PDFDocument) {
        guard !query.isEmpty else { return }
        let sel = pdf.findString(query, fromSelection: pdfView.currentSelection, withOptions: .caseInsensitive)
            ?? pdf.findString(query, fromSelection: nil, withOptions: .caseInsensitive)
        guard let sel else { return NSSound.beep() }
        pdfView.setCurrentSelection(sel, animate: true)
        pdfView.scrollSelectionToVisible(nil)
    }
}

final class ReaderPDFView: PDFView {
    override func viewDidMoveToWindow() { window?.makeFirstResponder(self) }
    // ⌘F lands here when the PDF has focus; send it to the toolbar search field.
    @objc func performFindPanelAction(_ sender: Any?) {
        window?.toolbar?.items.lazy.compactMap { $0 as? NSSearchToolbarItem }.first?.beginSearchInteraction()
    }
}

struct PDFViewer: NSViewRepresentable {
    let view: ReaderPDFView
    let doc: PDFDocument
    func makeNSView(context: Context) -> PDFView {
        view.autoScales = true
        view.document = doc
        return view
    }
    func updateNSView(_ v: PDFView, context: Context) {}
}

final class ReadingTextView: NSTextView {
    var column: CGFloat = 720
    override func viewDidMoveToWindow() { window?.makeFirstResponder(self) }
    override func setFrameSize(_ s: NSSize) {
        let pad = max(28, (s.width - column) / 2)
        if textContainerInset.width != pad { textContainerInset = NSSize(width: pad, height: 32) }
        super.setFrameSize(s)
    }
}

struct TextViewer: NSViewRepresentable {
    let text: String
    let markdown: Bool
    let size: Double

    func makeNSView(context: Context) -> NSScrollView {
        let tv = ReadingTextView(usingTextLayoutManager: false) // TextKit 1: NSTextBlock backgrounds
        tv.isEditable = false
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.isVerticallyResizable = true
        tv.autoresizingMask = .width
        tv.textContainer?.widthTracksTextView = true
        tv.backgroundColor = .textBackgroundColor
        let sv = NSScrollView()
        sv.hasVerticalScroller = true
        sv.documentView = tv
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        guard let tv = sv.documentView as? ReadingTextView, context.coordinator.size != size else { return }
        context.coordinator.size = size
        tv.column = size * 45
        tv.textStorage?.setAttributedString(render(text, markdown: markdown, size: size))
        tv.setFrameSize(tv.frame.size)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var size = 0.0 }
}

func render(_ text: String, markdown: Bool, size: CGFloat) -> NSAttributedString {
    let body = NSFont.systemFont(ofSize: size)
    let plain = NSMutableParagraphStyle()
    plain.lineHeightMultiple = 1.3
    guard markdown, let md = try? AttributedString(markdown: text, options: .init(
        allowsExtendedAttributes: true, interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible))
    else {
        return NSAttributedString(string: text, attributes: [.font: body, .foregroundColor: NSColor.textColor, .paragraphStyle: plain])
    }

    let out = NSMutableAttributedString()
    var marked = Set<Int>(), boxes = [Int: NSTextBlock](), lastRow: Int?
    func box(_ id: Int, _ make: () -> NSTextBlock) -> NSTextBlock {
        if let b = boxes[id] { return b }
        let b = make()
        b.setValue(100, type: .percentageValueType, for: .width)
        boxes[id] = b
        return b
    }

    for (intent, range) in md.runs[\.presentationIntent] {
        let comps = intent?.components ?? []
        let ps = plain.mutableCopy() as! NSMutableParagraphStyle
        ps.paragraphSpacingBefore = size * 0.75
        var font = body, color = NSColor.textColor, prefix = "", indent: CGFloat = 0
        var isCode = false, row: Int?

        for (i, c) in comps.enumerated().reversed() {
            switch c.kind {
            case .header(let level):
                font = .systemFont(ofSize: size * [1.9, 1.5, 1.25, 1.1, 1, 0.9][min(level, 6) - 1], weight: .bold)
                ps.paragraphSpacingBefore = size * 1.3
            case .listItem(let n):
                indent += size * 1.6
                ps.paragraphSpacingBefore = size * 0.3
                if marked.insert(c.identity).inserted {
                    prefix = i + 1 < comps.count && comps[i + 1].kind == .orderedList ? "\(n).\t" : "•\t"
                }
            case .blockQuote:
                color = .secondaryLabelColor
                ps.textBlocks.append(box(c.identity) {
                    let b = NSTextBlock()
                    b.setWidth(3, type: .absoluteValueType, for: .border, edge: .minX)
                    b.setBorderColor(.tertiaryLabelColor, for: .minX)
                    b.setWidth(size, type: .absoluteValueType, for: .padding, edge: .minX)
                    b.setWidth(size * 0.6, type: .absoluteValueType, for: .margin, edge: .minY)
                    return b
                })
            case .codeBlock:
                isCode = true
                font = .monospacedSystemFont(ofSize: size * 0.88, weight: .regular)
                ps.paragraphSpacingBefore = 0
                ps.lineHeightMultiple = 1.15
                ps.textBlocks.append(box(c.identity) {
                    let b = NSTextBlock()
                    b.backgroundColor = .quaternarySystemFill
                    b.setWidth(size * 0.8, type: .absoluteValueType, for: .padding)
                    b.setWidth(size * 0.6, type: .absoluteValueType, for: .margin, edge: .minY)
                    return b
                })
            case .thematicBreak:
                color = .clear
                font = .systemFont(ofSize: size * 0.4)
                ps.textBlocks.append(box(c.identity) {
                    let b = NSTextBlock()
                    b.setWidth(1, type: .absoluteValueType, for: .border, edge: .maxY)
                    b.setBorderColor(.separatorColor, for: .maxY)
                    return b
                })
            case .tableHeaderRow:
                font = .boldSystemFont(ofSize: size)
                row = c.identity
            case .tableRow:
                row = c.identity
                ps.paragraphSpacingBefore = size * 0.3
            default: break
            }
        }

        // shortcut: table cells are tab-separated with fixed tab stops; long cells misalign.
        if row != nil { ps.tabStops = (1...8).map { NSTextTab(textAlignment: .left, location: CGFloat($0) * size * 10) } }
        if !prefix.isEmpty || indent > 0 {
            ps.headIndent = indent
            ps.firstLineHeadIndent = prefix.isEmpty ? indent : indent - size * 1.2
            ps.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
        }
        if out.length > 0 { out.append(NSAttributedString(string: row != nil && row == lastRow ? "\t" : "\n")) }
        lastRow = row
        let start = out.length
        out.append(NSAttributedString(string: prefix, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]))

        for run in md[range].runs {
            var s = String(md[run.range].characters)
            if isCode { if run.range.upperBound == range.upperBound, s.hasSuffix("\n") { s.removeLast() } }
            else { s = s.replacingOccurrences(of: "\n", with: "\u{2028}") }
            var f = font
            var attrs: [NSAttributedString.Key: Any] = [.foregroundColor: color]
            let inline = run.inlinePresentationIntent ?? []
            if inline.contains(.stronglyEmphasized) { f = NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask) }
            if inline.contains(.emphasized) { f = NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask) }
            if inline.contains(.strikethrough) { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if inline.contains(.code) {
                f = .monospacedSystemFont(ofSize: f.pointSize * 0.9, weight: .regular)
                attrs[.backgroundColor] = NSColor.quaternarySystemFill
            }
            if let link = run.link { attrs[.link] = link }
            attrs[.font] = f
            out.append(NSAttributedString(string: s, attributes: attrs))
        }
        out.addAttribute(.paragraphStyle, value: ps, range: NSRange(location: start, length: out.length - start))
    }
    return out
}

func selfTest() -> Int32 {
    let sample = """
    # Title
    Some **bold**, *italic*, `code` and a [link](https://example.com).

    - one
    - two
      1. nested

    > quoted

    ```
    let x = 1
    let y = 2
    ```

    ---
    """
    let r = render(sample, markdown: true, size: 16)
    let s = r.string as NSString
    var failures = 0
    func check(_ ok: Bool, _ what: String) {
        print(ok ? "ok  " : "FAIL", what)
        if !ok { failures += 1 }
    }
    func font(_ text: String) -> NSFont? {
        let at = s.range(of: text).location
        return at == NSNotFound ? nil : r.attribute(.font, at: at, effectiveRange: nil) as? NSFont
    }
    check(!r.string.contains("#") && !r.string.contains("**") && !r.string.contains("```"), "markup removed")
    check((font("Title")?.pointSize ?? 0) > 20, "heading is large")
    check(font("bold")?.fontDescriptor.symbolicTraits.contains(.bold) == true, "bold")
    check(font("italic")?.fontDescriptor.symbolicTraits.contains(.italic) == true, "italic")
    check(font("code")?.isFixedPitch == true, "inline code is monospaced")
    check(r.attribute(.link, at: s.range(of: "link").location, effectiveRange: nil) != nil, "link")
    check(r.string.contains("•\tone\n•\ttwo\n1.\tnested"), "lists have markers")
    let nested = r.attribute(.paragraphStyle, at: s.range(of: "nested").location, effectiveRange: nil) as? NSParagraphStyle
    let top = r.attribute(.paragraphStyle, at: s.range(of: "one").location, effectiveRange: nil) as? NSParagraphStyle
    check((nested?.headIndent ?? 0) > (top?.headIndent ?? 0), "nested list is indented")
    check(r.string.contains("let x = 1\nlet y = 2") && font("let y")?.isFixedPitch == true, "code block")
    let quote = r.attribute(.paragraphStyle, at: s.range(of: "quoted").location, effectiveRange: nil) as? NSParagraphStyle
    check(quote?.textBlocks.isEmpty == false, "block quote has a bar")
    check(render("# not a heading", markdown: false, size: 16).string == "# not a heading", "plain text untouched")
    print(failures == 0 ? "all passed" : "\(failures) failed")
    return failures == 0 ? 0 : 1
}
