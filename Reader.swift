import SwiftUI
import PDFKit
import UniformTypeIdentifiers

@main
enum Main {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--self-test") { exit(selfTest()) }
        if let i = args.firstIndex(of: "--icon"), i + 1 < args.count { exit(writeIcon(to: args[i + 1])) }
        ReaderApp.main()
    }
}

struct ReaderApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        DocumentGroup(viewing: ReaderDocument.self) { file in
            DocView(doc: file.document, url: file.fileURL)
        }
        .defaultSize(width: 900, height: 960)
        .commands { ReaderCommands() }

        Window("Welcome to Reader", id: "welcome") { WelcomeView() }
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentSize)
            .restorationBehavior(.disabled)
            .windowBackgroundDragBehavior(.enabled)
            .defaultLaunchBehavior(.presented)

        Window("About Reader", id: "about") { AboutView() }
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentSize)
            .restorationBehavior(.disabled)
            .windowBackgroundDragBehavior(.enabled)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    // The Welcome window replaces the open panel at launch.
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }
}

let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.1"
let repoURL = URL(string: "https://github.com/kkjjkamal123/Reader")!

/// Opens files through the shared document controller and reports failures in a standard alert.
func openDocuments(_ urls: [URL]) {
    for url in urls {
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
            if let error { NSApp.presentError(error) }
        }
    }
}

// MARK: - Document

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
            guard let pdf = PDFDocument(data: data), pdf.isLocked || pdf.pageCount > 0 else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [
                    NSLocalizedFailureReasonErrorKey: "The PDF is damaged or incomplete.",
                    NSLocalizedRecoverySuggestionErrorKey: "Download or export the file again, then open the new copy.",
                ])
            }
            content = .pdf(pdf)
        } else {
            content = .text(Self.decode(data), markdown: configuration.contentType.conforms(to: .markdown))
        }
    }

    static func decode(_ data: Data) -> String {
        if let s = String(data: data, encoding: .utf8) { return s }
        var converted: NSString?
        let found = NSString.stringEncoding(for: data, encodingOptions: [
            .suggestedEncodingsKey: [String.Encoding.utf16.rawValue, String.Encoding.windowsCP1252.rawValue],
        ], convertedString: &converted, usedLossyConversion: nil)
        return found != 0 ? converted! as String : String(decoding: data, as: UTF8.self)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        throw CocoaError(.featureUnsupported)
    }
}

// MARK: - Window model

struct Heading: Identifiable {
    let id: Int // character location
    let level: Int
    let title: String
}

extension NSAttributedString.Key {
    static let heading = NSAttributedString.Key("ReaderHeading")
}

extension FocusedValues {
    @Entry var reader: ReaderModel?
}

/// Everything one document window can do; menus reach it through the focused scene value.
@Observable @MainActor
final class ReaderModel: NSObject, PDFDocumentDelegate {
    let pdf: PDFDocument?
    let text: String
    let markdown: Bool
    let url: URL?
    @ObservationIgnored let pdfView = ReaderPDFView()
    @ObservationIgnored weak var textView: ReadingTextView?
    @ObservationIgnored private var pdfMatches: [PDFSelection] = []
    @ObservationIgnored private var textMatches: [NSRange] = []

    var locked = false
    var page = 0
    var pageCount = 0
    var scale = 1.0
    var outline: [Heading] = []
    var query = ""
    var matchCount = 0
    var matchIndex = -1
    var searching = false
    var searchRequest = 0
    var pageFieldRequest = 0
    var displayMode: PDFDisplayMode {
        didSet {
            pdfView.displayMode = displayMode
            UserDefaults.standard.set(displayMode.rawValue, forKey: "pdfDisplayMode")
        }
    }

    init(_ doc: ReaderDocument, url: URL?) {
        self.url = url
        displayMode = PDFDisplayMode(rawValue: UserDefaults.standard.integer(forKey: "pdfDisplayMode")) ?? .singlePageContinuous
        switch doc.content {
        case .pdf(let pdf): (self.pdf, text, markdown) = (pdf, "", false)
        case .text(let s, let md): (pdf, text, markdown) = (nil, s, md)
        }
        super.init()
        guard let pdf else { return }
        locked = pdf.isLocked
        pdfView.autoScales = true
        pdfView.displayMode = displayMode
        pdfView.displaysPageBreaks = true
        pdf.delegate = self
        if !locked { show(pdf) }
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(pageChanged), name: .PDFViewPageChanged, object: pdfView)
        nc.addObserver(self, selector: #selector(scaleChanged), name: .PDFViewScaleChanged, object: pdfView)
    }

    var isPDF: Bool { pdf != nil }
    var isEmpty: Bool { pdf == nil && text.allSatisfy(\.isWhitespace) }
    var title: String { url?.lastPathComponent ?? "Document" }

    private func show(_ pdf: PDFDocument) {
        // PDFKit runs Vision document analysis on every visible page (seconds of CPU per open). Pages that
        // already carry text gain nothing from it, so keep it only for scans, where it provides searchable text.
        let analysis = NSSelectorFromString("setDocumentAnalysisEnabled:")
        if pdf.page(at: 0)?.string?.isEmpty == false, pdfView.responds(to: analysis) {
            pdfView.setValue(false, forKey: "documentAnalysisEnabled")
        }
        pdfView.document = pdf
        pageCount = pdf.pageCount
        if let path = url?.path, let saved = (UserDefaults.standard.dictionary(forKey: "lastPages")?[path] as? Int),
           let p = pdf.page(at: saved) {
            pdfView.go(to: p)
            page = saved
        }
    }

    func unlock(_ password: String) -> Bool {
        guard let pdf, pdf.unlock(withPassword: password) else { return false }
        locked = false
        show(pdf)
        return true
    }

    @objc private func pageChanged() {
        guard let pdf, let current = pdfView.currentPage else { return }
        page = pdf.index(for: current)
        guard let path = url?.path else { return }
        // shortcut: one entry per PDF ever opened, never pruned; prune if this grows past a few thousand.
        var pages = UserDefaults.standard.dictionary(forKey: "lastPages") ?? [:]
        pages[path] = page
        UserDefaults.standard.set(pages, forKey: "lastPages")
    }

    @objc private func scaleChanged() { scale = pdfView.scaleFactor }

    // MARK: Navigation

    func go(toPage index: Int) {
        guard let pdf, let p = pdf.page(at: min(max(0, index), pdf.pageCount - 1)) else { return }
        pdfView.go(to: p)
    }

    func nextPage() { isPDF ? pdfView.goToNextPage(nil) : textView?.scrollPageDown(nil) }
    func previousPage() { isPDF ? pdfView.goToPreviousPage(nil) : textView?.scrollPageUp(nil) }
    func firstPage() { isPDF ? pdfView.goToFirstPage(nil) : textView?.scrollToBeginningOfDocument(nil) }
    func lastPage() { isPDF ? pdfView.goToLastPage(nil) : textView?.scrollToEndOfDocument(nil) }

    func reveal(_ heading: Heading) {
        guard let tv = textView else { return }
        let r = NSRange(location: heading.id, length: 0)
        tv.scrollRangeToVisible(r)
        if let lm = tv.layoutManager, let tc = tv.textContainer {
            // Put the heading at the top of the view rather than just inside it.
            let y = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil), in: tc).minY
            tv.scroll(NSPoint(x: 0, y: max(0, y + tv.textContainerOrigin.y - 12)))
        }
    }

    // MARK: Zoom

    static let defaultFontSize = 16.0

    func zoom(_ direction: Int) {
        if isPDF {
            switch direction {
            case 1: pdfView.zoomIn(nil)
            case -1: pdfView.zoomOut(nil)
            default: pdfView.autoScales = true
            }
        } else {
            let d = UserDefaults.standard
            let size = d.object(forKey: "fontSize") as? Double ?? Self.defaultFontSize
            d.set(direction == 0 ? Self.defaultFontSize : min(40, max(10, size + Double(direction) * 2)), forKey: "fontSize")
        }
    }

    func actualSize() {
        if isPDF { pdfView.scaleFactor = 1 } else { zoom(0) }
    }

    // MARK: Search

    func search() {
        matchIndex = -1
        matchCount = 0
        if let pdf {
            pdf.cancelFindString()
            pdfMatches = []
            pdfView.highlightedSelections = nil
            pdfView.clearSelection()
            searching = !query.isEmpty
            if searching { pdf.beginFindString(query, withOptions: [.caseInsensitive, .diacriticInsensitive]) }
        } else {
            highlightText()
            if !textMatches.isEmpty { select(0) }
        }
    }

    /// Re-applies text highlights; the text view drops them whenever it re-renders.
    func highlightText() {
        guard let tv = textView, let lm = tv.layoutManager else { return }
        let s = tv.string as NSString
        lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: s.length))
        textMatches = []
        guard !query.isEmpty else { matchCount = 0; return }
        var from = 0
        while from < s.length {
            let r = s.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], range: NSRange(location: from, length: s.length - from))
            if r.location == NSNotFound { break }
            textMatches.append(r)
            lm.addTemporaryAttribute(.backgroundColor, value: NSColor.findHighlightColor.withAlphaComponent(0.4), forCharacterRange: r)
            from = r.upperBound
        }
        matchCount = textMatches.count
    }

    func findNext(_ forward: Bool = true) {
        guard matchCount > 0 else {
            if !query.isEmpty { NSSound.beep() }
            return
        }
        select((matchIndex + (forward ? 1 : -1) + matchCount) % matchCount)
    }

    private func select(_ i: Int) {
        matchIndex = i
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if isPDF {
            let sel = pdfMatches[i]
            pdfView.setCurrentSelection(sel, animate: animate)
            if let p = sel.pages.first { pdfView.go(to: sel.bounds(for: p), on: p) }
        } else if let tv = textView {
            let r = textMatches[i]
            tv.setSelectedRange(r)
            tv.scrollRangeToVisible(r)
            if animate { tv.showFindIndicator(for: r) }
        }
    }

    nonisolated func didMatchString(_ instance: PDFSelection) {
        MainActor.assumeIsolated {
            instance.color = .findHighlightColor.withAlphaComponent(0.45)
            pdfMatches.append(instance)
            if pdfMatches.count == 1 { matchCount = 1; select(0) }
        }
    }

    nonisolated func documentDidEndPageFind(_ notification: Notification) {
        MainActor.assumeIsolated { if matchCount != pdfMatches.count { matchCount = pdfMatches.count } }
    }

    nonisolated func documentDidEndDocumentFind(_ notification: Notification) {
        MainActor.assumeIsolated {
            searching = false
            matchCount = pdfMatches.count
            pdfView.highlightedSelections = pdfMatches
        }
    }

    // MARK: Print and export

    func printDocument() {
        guard let window = (isPDF ? pdfView : textView)?.window else { return }
        if isPDF {
            guard !locked else { return NSSound.beep() }
            pdfView.print(with: NSPrintInfo.shared, autoRotate: true, pageScaling: .pageScaleDownToFit)
        } else {
            textPrintOperation(NSPrintInfo.shared).runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        }
    }

    func exportPDF() {
        guard !isPDF, let window = textView?.window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = ((url?.deletingPathExtension().lastPathComponent) ?? "Document") + ".pdf"
        panel.beginSheetModal(for: window) { [self] response in
            guard response == .OK, let dest = panel.url else { return }
            let info = NSPrintInfo.shared.copy() as! NSPrintInfo
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = dest
            let op = textPrintOperation(info)
            op.showsPrintPanel = false
            op.showsProgressPanel = false
            if !op.run() { NSSound.beep() }
        }
    }

    /// A paper-width, light-appearance copy of the text so dark mode never prints white on white.
    private func textPrintOperation(_ info: NSPrintInfo) -> NSPrintOperation {
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let tv = NSTextView(usingTextLayoutManager: false) // TextKit 1 keeps code and quote blocks
        tv.frame = NSRect(x: 0, y: 0, width: width, height: 1)
        tv.appearance = NSAppearance(named: .aqua)
        tv.textStorage?.setAttributedString(render(text, markdown: markdown, size: 11))
        tv.sizeToFit()
        info.isVerticallyCentered = false
        return NSPrintOperation(view: tv, printInfo: info)
    }
}

// MARK: - Document window

struct DocView: View {
    @State private var model: ReaderModel // seeded once: a window shows one document for its whole life
    @AppStorage("fontSize") private var fontSize = ReaderModel.defaultFontSize
    @AppStorage("sidebar") private var showSidebar = true
    @FocusState private var searchFocused: Bool
    @State private var ready = false // thumbnails and controls join after the first frame so the page shows sooner
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(doc: ReaderDocument, url: URL?) {
        _model = State(initialValue: ReaderModel(doc, url: url))
    }

    var body: some View {
        Group {
            if (model.isPDF && !model.locked) || !model.outline.isEmpty {
                NavigationSplitView(columnVisibility: Binding(
                    get: { showSidebar ? .all : .detailOnly },
                    set: { showSidebar = $0 != .detailOnly })
                ) {
                    sidebar.navigationSplitViewColumnWidth(min: 150, ideal: 190, max: 320)
                } detail: {
                    content
                }
            } else {
                content
            }
        }
        .frame(minWidth: 560, minHeight: 420)
        .searchable(text: $model.query, placement: .toolbar, prompt: "Find in Document")
        .searchFocused($searchFocused)
        .onSubmit(of: .search) { model.findNext() }
        .task(id: model.query) {
            try? await Task.sleep(for: .milliseconds(180))
            if !Task.isCancelled { model.search() }
        }
        .onChange(of: model.searchRequest) { searchFocused = true }
        .toolbar {
            if model.isPDF && !model.locked {
                ToolbarItem {
                    Menu("Page Layout", systemImage: "doc.text") {
                        Picker("Page Layout", selection: $model.displayMode) { PageLayoutChoices() }
                            .pickerStyle(.inline)
                    }
                    .help("Page Layout")
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            openDocuments(urls)
            return !urls.isEmpty
        }
        .focusedSceneValue(\.reader, model)
        .onAppear { dismissWindow(id: "welcome") }
        .task {
            try? await Task.sleep(for: .milliseconds(150))
            withAnimation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.2)) { ready = true }
        }
    }

    @ViewBuilder private var sidebar: some View {
        if let pdf = model.pdf {
            if ready { Thumbnails(pdfView: model.pdfView, document: pdf).transition(.opacity) }
        } else {
            List(model.outline) { h in
                Button { model.reveal(h) } label: {
                    Text(h.title)
                        .font(h.level == 1 ? .body.weight(.semibold) : .body)
                        .foregroundStyle(h.level > 2 ? .secondary : .primary)
                        .lineLimit(2)
                        .padding(.leading, CGFloat(h.level - 1) * 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private var content: some View {
        if model.locked {
            UnlockView(model: model)
        } else if model.isEmpty {
            ContentUnavailableView {
                Label("Nothing to Read Yet", systemImage: "doc.text")
            } description: {
                Text("“\(model.title)” is an empty file. Add some text and open it again.")
            }
        } else {
            Group {
                if model.isPDF {
                    PDFViewer(view: model.pdfView)
                } else {
                    TextViewer(model: model, size: fontSize)
                }
            }
            .ignoresSafeArea(edges: .top) // scroll under the glass toolbar
            .overlay(alignment: .bottom) {
                if ready { ControlBar(model: model).transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
        }
    }
}

struct PageLayoutChoices: View {
    var body: some View {
        Label("Single Page", systemImage: "doc").tag(PDFDisplayMode.singlePage)
        Label("Continuous Scroll", systemImage: "rectangle.split.1x2").tag(PDFDisplayMode.singlePageContinuous)
        Label("Two Pages", systemImage: "book").tag(PDFDisplayMode.twoUpContinuous)
    }
}

/// Floating Liquid Glass controls: search results, page navigation and zoom.
struct ControlBar: View {
    @Bindable var model: ReaderModel
    @AppStorage("fontSize") private var fontSize = ReaderModel.defaultFontSize
    @FocusState private var pageFocused: Bool
    @Namespace private var glass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                if !model.query.isEmpty {
                    HStack(spacing: 2) {
                        iconButton("Previous Match", "chevron.up") { model.findNext(false) }
                        Text(matchLabel)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .frame(minWidth: 120)
                        iconButton("Next Match", "chevron.down") { model.findNext() }
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 36)
                    .glassEffect(.regular.tint(.accentColor.opacity(0.18)), in: .capsule)
                    .glassEffectID("search", in: glass)
                }
                if model.isPDF {
                    HStack(spacing: 2) {
                        iconButton("Previous Page", "chevron.left") { model.previousPage() }
                            .disabled(model.page == 0)
                        TextField("Page", value: Binding(get: { model.page + 1 }, set: { model.go(toPage: $0 - 1) }), format: .number)
                            .textFieldStyle(.plain)
                            .multilineTextAlignment(.center)
                            .monospacedDigit()
                            .frame(width: CGFloat(String(model.pageCount + 1).count) * 8 + 10)
                            .focused($pageFocused)
                            .accessibilityLabel("Page number")
                        Text("of \(model.pageCount)")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        iconButton("Next Page", "chevron.right") { model.nextPage() }
                            .disabled(model.page >= model.pageCount - 1)
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 36)
                    .glassEffect(.regular, in: .capsule)
                    .glassEffectID("pages", in: glass)
                }
                HStack(spacing: 2) {
                    iconButton("Zoom Out", "minus.magnifyingglass") { model.zoom(-1) }
                    Button(zoomLabel) { model.isPDF ? model.zoom(0) : model.actualSize() }
                        .buttonStyle(.borderless)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .frame(minWidth: 48)
                        .help(model.isPDF ? "Zoom to Fit" : "Actual Size")
                    iconButton("Zoom In", "plus.magnifyingglass") { model.zoom(1) }
                }
                .padding(.horizontal, 6)
                .frame(height: 36)
                .glassEffect(.regular, in: .capsule)
                .glassEffectID("zoom", in: glass)
            }
        }
        .font(.callout)
        .padding(.bottom, 18)
        .animation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.25), value: model.query.isEmpty)
        .animation(reduceMotion ? nil : .snappy, value: matchLabel)
        .onChange(of: model.pageFieldRequest) { pageFocused = true }
    }

    private var matchLabel: String {
        if model.matchCount == 0 { return model.searching ? "Searching…" : "No Matches" }
        let noun = model.matchCount == 1 ? "match" : "matches"
        return model.matchIndex < 0 ? "\(model.matchCount) \(noun)" : "\(model.matchIndex + 1) of \(model.matchCount) \(noun)"
    }

    private var zoomLabel: String {
        "\(Int((model.isPDF ? model.scale : fontSize / ReaderModel.defaultFontSize) * 100 + 0.5))%"
    }

    private func iconButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .frame(width: 28, height: 28)
            .contentShape(.rect)
            .help(title)
    }
}

struct UnlockView: View {
    let model: ReaderModel
    @State private var password = ""
    @State private var failures = 0
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.doc.fill")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
                .symbolEffect(.bounce, value: failures)
            Text("“\(model.title)” is protected")
                .font(.title3.bold())
            Text(failures == 0 ? "Enter its password to start reading." : "That password didn’t match. Try again.")
                .foregroundStyle(failures == 0 ? .secondary : Color.red)
                .contentTransition(.opacity)
            SecureField("Password", text: $password)
                .textFieldStyle(.roundedBorder)
                .frame(width: 240)
                .focused($focused)
                .onSubmit(unlock)
            Button("Unlock", action: unlock)
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(password.isEmpty)
        }
        .padding(36)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .keyframeAnimator(initialValue: 0.0, trigger: reduceMotion ? 0 : failures) { view, x in
            view.offset(x: x)
        } keyframes: { _ in
            KeyframeTrack {
                SpringKeyframe(-12, duration: 0.08)
                SpringKeyframe(10, duration: 0.08)
                SpringKeyframe(-6, duration: 0.08)
                SpringKeyframe(0, duration: 0.2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .underPageBackgroundColor))
        .onAppear { focused = true }
    }

    private func unlock() {
        guard !password.isEmpty else { return }
        withAnimation(reduceMotion ? nil : .smooth) {
            if !model.unlock(password) {
                failures += 1
                password = ""
            }
        }
    }
}

// MARK: - PDF

final class ReaderPDFView: PDFView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }
}

struct PDFViewer: NSViewRepresentable {
    let view: ReaderPDFView
    func makeNSView(context: Context) -> PDFView { view }
    func updateNSView(_ v: PDFView, context: Context) {}
}

struct Thumbnails: NSViewRepresentable {
    let pdfView: PDFView
    let document: PDFDocument

    func makeNSView(context: Context) -> PDFThumbnailView {
        let t = PDFThumbnailView()
        t.pdfView = pdfView
        t.thumbnailSize = CGSize(width: 116, height: 150)
        t.backgroundColor = .clear
        t.setAccessibilityLabel("Page thumbnails")
        return t
    }

    func updateNSView(_ t: PDFThumbnailView, context: Context) {}
}

// MARK: - Text

final class ReadingTextView: NSTextView {
    var column: CGFloat = 720
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }
    override func setFrameSize(_ s: NSSize) {
        let pad = max(28, (s.width - column) / 2)
        if textContainerInset.width != pad { textContainerInset = NSSize(width: pad, height: 40) }
        super.setFrameSize(s)
    }
}

struct TextViewer: NSViewRepresentable {
    let model: ReaderModel
    let size: Double

    func makeNSView(context: Context) -> NSScrollView {
        let tv = ReadingTextView(usingTextLayoutManager: false) // TextKit 1: NSTextBlock backgrounds
        tv.isEditable = false
        tv.isVerticallyResizable = true
        tv.autoresizingMask = .width
        tv.textContainer?.widthTracksTextView = true
        tv.backgroundColor = .textBackgroundColor
        tv.setAccessibilityLabel(model.title)
        let sv = NSScrollView()
        sv.hasVerticalScroller = true
        sv.documentView = tv
        model.textView = tv
        return sv
    }

    func updateNSView(_ sv: NSScrollView, context: Context) {
        guard let tv = sv.documentView as? ReadingTextView, context.coordinator.size != size else { return }
        let first = context.coordinator.size == 0
        context.coordinator.size = size
        tv.column = size * 45
        let rendered = render(model.text, markdown: model.markdown, size: size)
        tv.textStorage?.setAttributedString(rendered)
        tv.setFrameSize(tv.frame.size)
        model.highlightText()
        guard first, model.markdown else { return }
        var headings: [Heading] = []
        rendered.enumerateAttribute(.heading, in: NSRange(location: 0, length: rendered.length)) { level, r, _ in
            guard let level = level as? Int else { return }
            let title = (rendered.string as NSString).substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { headings.append(Heading(id: r.location, level: level, title: title)) }
        }
        DispatchQueue.main.async { model.outline = headings } // not during a view update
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
        var isCode = false, row: Int?, heading: Int?

        for (i, c) in comps.enumerated().reversed() {
            switch c.kind {
            case .header(let level):
                heading = level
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
            if let heading { attrs[.heading] = heading }
            attrs[.font] = f
            out.append(NSAttributedString(string: s, attributes: attrs))
        }
        out.addAttribute(.paragraphStyle, value: ps, range: NSRange(location: start, length: out.length - start))
    }
    return out
}

// MARK: - Menus

struct ReaderCommands: Commands {
    @FocusedValue(\.reader) private var reader
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Reader") { openWindow(id: "about") }
        }
        CommandGroup(replacing: .printItem) {
            Button("Export as PDF…") { reader?.exportPDF() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(reader == nil || reader?.isPDF == true)
            Button("Print…") { reader?.printDocument() }
                .keyboardShortcut("p")
                .disabled(reader == nil || reader?.locked == true)
        }
        CommandGroup(replacing: .textEditing) {
            Button("Find…") { reader?.searchRequest += 1 }
                .keyboardShortcut("f")
            Button("Find Next") { reader?.findNext() }
                .keyboardShortcut("g")
            Button("Find Previous") { reader?.findNext(false) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
        }
        SidebarCommands()
        CommandGroup(before: .toolbar) {
            Button("Zoom In") { reader?.zoom(1) }.keyboardShortcut("=")
            Button("Zoom Out") { reader?.zoom(-1) }.keyboardShortcut("-")
            Button("Actual Size") { reader?.actualSize() }.keyboardShortcut("0")
            Button("Zoom to Fit") { reader?.zoom(0) }
                .keyboardShortcut("9")
                .disabled(reader?.isPDF != true)
            if let reader, reader.isPDF {
                Picker("Page Layout", selection: Binding(get: { reader.displayMode }, set: { reader.displayMode = $0 })) {
                    PageLayoutChoices()
                }
            }
            Divider()
        }
        CommandMenu("Go") {
            Button("Previous Page") { reader?.previousPage() }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Button("Next Page") { reader?.nextPage() }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            Divider()
            Button("First Page") { reader?.firstPage() }
                .keyboardShortcut(.upArrow)
            Button("Last Page") { reader?.lastPage() }
                .keyboardShortcut(.downArrow)
            Divider()
            Button("Go to Page…") { reader?.pageFieldRequest += 1 }
                .keyboardShortcut("g", modifiers: [.command, .option])
                .disabled(reader?.isPDF != true || reader?.locked == true)
        }
        CommandGroup(before: .windowList) {
            Button("Welcome to Reader") { openWindow(id: "welcome") }
                .keyboardShortcut("1", modifiers: [.command, .shift])
            Divider()
        }
        CommandGroup(replacing: .help) {
            Link("Reader Help", destination: repoURL.appending(path: "#readme"))
            Link("Release Notes", destination: repoURL.appending(path: "releases"))
        }
    }
}

// MARK: - Welcome and About

struct WelcomeView: View {
    @State private var recents: [URL] = []
    @State private var selection: Set<URL> = []
    @State private var dropTargeted = false
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                Spacer()
                ReaderMark()
                    .fill(.white)
                    .frame(width: 124, height: 110)
                    .scaleEffect(appeared ? 1 : 0.86)
                    .opacity(appeared ? 1 : 0)
                    .accessibilityHidden(true)
                Text("Reader")
                    .font(.system(size: 34, weight: .bold))
                    .padding(.top, 22)
                Text("Version \(appVersion)")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.top, 2)
                Spacer()
                Button {
                    NSDocumentController.shared.openDocument(nil)
                } label: {
                    Label("Open Document…", systemImage: "folder")
                        .frame(minWidth: 180)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.extraLarge)
                .keyboardShortcut("o")
                Text("or drop a PDF, Markdown or text file here")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.top, 12)
                    .padding(.bottom, 34)
            }
            .foregroundStyle(.white)
            .frame(width: 320)
            .background {
                LinearGradient(colors: [Color(white: 0.13), .black], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            }
            .environment(\.colorScheme, .dark)

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Recent Documents").font(.headline)
                    Spacer()
                    if !recents.isEmpty {
                        Button("Clear") {
                            NSDocumentController.shared.clearRecentDocuments(nil)
                            withAnimation(reduceMotion ? nil : .smooth) { recents = [] }
                        }
                        .buttonStyle(.borderless)
                        .font(.callout)
                        .focusEffectDisabled()
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 22)
                .padding(.bottom, 8)
                if recents.isEmpty {
                    ContentUnavailableView {
                        Label("No Recent Documents", systemImage: "clock")
                    } description: {
                        Text("Documents you open appear here for quick return visits.")
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    List(recents, id: \.self, selection: $selection) { RecentRow(url: $0) }
                        .scrollContentBackground(.hidden)
                        .contextMenu(forSelectionType: URL.self) { urls in
                            Button("Open") { openDocuments(Array(urls)) }
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(Array(urls)) }
                        } primaryAction: { urls in
                            openDocuments(urls.filter { FileManager.default.fileExists(atPath: $0.path) })
                        }
                }
            }
            .frame(width: 360)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(height: 440)
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                    .padding(8)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            openDocuments(urls)
            return !urls.isEmpty
        } isTargeted: { t in
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) { dropTargeted = t }
        }
        .onAppear {
            recents = NSDocumentController.shared.recentDocumentURLs
            withAnimation(reduceMotion ? nil : .spring(duration: 0.7, bounce: 0.3).delay(0.1)) { appeared = true }
        }
    }
}

struct RecentRow: View {
    let url: URL
    var body: some View {
        let exists = FileManager.default.fileExists(atPath: url.path)
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(url.lastPathComponent).lineLimit(1)
                Text(exists ? (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath : "Moved or deleted")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .opacity(exists ? 1 : 0.45)
        .padding(.vertical, 3)
        .help(url.path)
    }
}

struct AboutView: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 128, height: 128)
                .accessibilityHidden(true)
            Text("Reader")
                .font(.system(size: 26, weight: .bold))
            Text("Version \(appVersion)")
                .foregroundStyle(.secondary)
            Text("A calm, fast viewer for PDF, Markdown and plain text.")
                .multilineTextAlignment(.center)
                .padding(.top, 10)
            Link("github.com/kkjjkamal123/Reader", destination: repoURL)
                .padding(.top, 4)
            Text("An ENTITY product · © 2026")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.top, 14)
        }
        .padding(.horizontal, 36)
        .padding(.top, 30)
        .padding(.bottom, 26)
        .frame(width: 340)
    }
}

// MARK: - Brand mark

/// The ENTITY pixel "E" inside Reader's own frame: an open book.
struct ReaderMark: Shape {
    static let rows = [
        "....########..........########....",
        "..##........##......##........##..",
        ".#............##..##............#.",
        "##..............##..............##",
        "##..............................##",
        "##..........############........##",
        "##........###..........#........##",
        "##........#...##########........##",
        "##........#...##########........##",
        "##........#.#####...............##",
        "##........#.####................##",
        "##........#.##..................##",
        "##........#.##..................##",
        "##........#..###########........##",
        "##........#............#........##",
        "##........#..###########........##",
        "##........#.##..................##",
        "##........#.##..................##",
        "##........#.####................##",
        "##........#.#####...............##",
        "##........#...##########........##",
        "##........#...##########........##",
        "##........###..........#........##",
        "##..........############........##",
        "##..............................##",
        "##..########..........########..##",
        "####........##......##........####",
        "#.............##..##.............#",
        "################..################",
        "...............####...............",
    ]

    func path(in r: CGRect) -> Path {
        let cols = CGFloat(Self.rows[0].count), n = CGFloat(Self.rows.count)
        let s = min(r.width / cols, r.height / n)
        let x0 = r.midX - s * cols / 2, y0 = r.midY - s * n / 2
        var p = Path()
        for (y, row) in Self.rows.enumerated() {
            for (x, c) in row.enumerated() where c == "#" {
                p.addRect(CGRect(x: x0 + CGFloat(x) * s, y: y0 + CGFloat(y) * s, width: s, height: s))
            }
        }
        return p
    }
}

/// Draws the 1024 px app icon: the white mark on a black squircle.
func writeIcon(to path: String) -> Int32 {
    let size = 1024
    guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 1 }
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: CGColor(gray: 0, alpha: 0.35))
    let squircle = Path(roundedRect: tile, cornerRadius: 185, style: .continuous).cgPath
    ctx.addPath(squircle)
    ctx.setFillColor(CGColor(gray: 0, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(squircle)
    ctx.clip()
    let shade = CGGradient(colorsSpace: nil, colors: [CGColor(gray: 0.17, alpha: 1), CGColor(gray: 0.02, alpha: 1)] as CFArray, locations: nil)!
    ctx.drawLinearGradient(shade, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // The mark is drawn top-down, so flip it into CoreGraphics' bottom-up space.
    let mark = ReaderMark().path(in: CGRect(x: 0, y: 0, width: 544, height: 480))
    ctx.translateBy(x: 240, y: 512 + 240 - 8)
    ctx.scaleBy(x: 1, y: -1)
    ctx.addPath(mark.cgPath)
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fillPath()
    guard let image = ctx.makeImage(),
          let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return 1 }
    return (try? data.write(to: URL(fileURLWithPath: path))) == nil ? 1 : 0
}

// MARK: - Self-test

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
    check(r.attribute(.heading, at: s.range(of: "Title").location, effectiveRange: nil) as? Int == 1, "heading is in the outline")
    check(r.attribute(.heading, at: s.range(of: "bold").location, effectiveRange: nil) == nil, "body text is not in the outline")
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
    check(ReaderDocument.decode(Data([0xFF, 0xFE, 0x48, 0x00, 0x69, 0x00])) == "Hi", "UTF-16 text decodes")
    check(ReaderDocument.decode(Data([0x63, 0x61, 0x66, 0xE9])) == "café", "Latin-1 text decodes")
    check(Set(ReaderMark.rows.map(\.count)).count == 1, "mark rows are even")
    print(failures == 0 ? "all passed" : "\(failures) failed")
    return failures == 0 ? 0 : 1
}
