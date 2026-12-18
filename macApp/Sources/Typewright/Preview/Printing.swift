import AppKit
import PDFKit
import WebKit

/// ⌘P: a Typst file's preview, any other file rendered the way Typewright shows it.
@MainActor
enum Printing {
    /// A print operation and what its view needs alive until it's done.
    struct Job {
        let operation: NSPrintOperation
        var keepAlive: AnyObject?
    }

    enum Outcome {
        case job(Job)
        /// The file opened in its own app, which prints it.
        case handedOff
        case failed(String)
    }

    /// Word processor formats AppKit reads itself; other documents go to their own app.
    private static let textDocuments: [String: NSAttributedString.DocumentType] = [
        "doc": .docFormat, "dot": .docFormat,
        "docx": .officeOpenXML, "docm": .officeOpenXML, "dotx": .officeOpenXML, "dotm": .officeOpenXML,
        "odt": .openDocument, "rtf": .rtf, "rtfd": .rtfd,
    ]

    static func printShown(in workspace: Workspace, window: NSWindow?) {
        Task { present(await job(forShownIn: workspace), window: window) }
    }

    static func printPreview(of workspace: Workspace, window: NSWindow?) {
        Task { present(await previewJob(of: workspace), window: window) }
    }

    /// What ⌘P prints for the file shown in `workspace`.
    static func job(forShownIn workspace: Workspace) async -> Outcome {
        guard let file = workspace.selectedFile else { return await previewJob(of: workspace) }
        let name = file.lastPathComponent
        switch workspace.selectedKind {
        case .pdf?:
            guard let document = workspace.filePreview.view.document else { return .failed("“\(name)” isn't a readable PDF.") }
            return pdfJob(document, title: name)
        case .image?:
            guard let image = NSImage(contentsOf: file) else { return .failed("“\(name)” isn't a readable image.") }
            return .job(imageJob(image, title: name))
        case .document?:
            return documentJob(file)
        case .text?:
            let base = LocalFileSchemeHandler.url(for: file.deletingLastPathComponent())
            if MarkdownRenderer.isMarkdown(file) {
                return await webJob(markdownPage(workspace.text), baseURL: base, title: name)
            }
            if ["html", "htm", "xhtml"].contains(file.pathExtension.lowercased()) {
                return await webJob(workspace.text, baseURL: base, title: name)
            }
            let font = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
            let text = NSAttributedString(string: workspace.text, attributes: [.font: font, .foregroundColor: NSColor.black])
            return .job(textJob(text, info: printInfo(), title: name))
        case .typst?, nil:
            return await previewJob(of: workspace)
        case .font?, .folder?, .binary?:
            return .failed("Typewright can't print “\(name)”.")
        }
    }

    /// The preview as it's rendered: a full PDF of the main file, or the HTML page.
    static func previewJob(of workspace: Workspace) async -> Outcome {
        guard let main = workspace.previewFile else { return .failed("Open a Typst file to print its preview.") }
        let title = main.deletingPathExtension().lastPathComponent
        switch workspace.renderMode {
        case .html:
            guard let html = workspace.html else { return .failed("The preview has no output yet.") }
            do {
                let page = try HTMLExport.document(html, root: main.deletingLastPathComponent(),
                                                   fontDirectories: workspace.htmlPreview.fontDirectories, dark: false)
                return await webJob(page, baseURL: nil, title: title)
            } catch {
                return .failed(error.localizedDescription)
            }
        case .pdf, .svg:
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent("Typewright-Print-\(UUID().uuidString).pdf")
            defer { try? FileManager.default.removeItem(at: temp) }
            if let error = await workspace.exportPDF(to: temp) { return .failed(error) }
            // Read now: a document opened from the file loads pages lazily from it, and it's deleted below.
            guard let data = try? Data(contentsOf: temp), let document = PDFDocument(data: data) else {
                return .failed("The PDF couldn't be read.")
            }
            return pdfJob(document, title: title)
        }
    }

    // MARK: - Kinds

    /// One page per sheet, filling the paper: PDFKit would shrink pages into the printer's margins on top of their own.
    private static func pdfJob(_ document: PDFDocument, title: String) -> Outcome {
        guard document.pageCount > 0 else { return .failed("The PDF has no pages.") }
        let info = printInfo()
        info.leftMargin = 0
        info.rightMargin = 0
        info.topMargin = 0
        info.bottomMargin = 0
        let fit = PageFitOptions()
        let operation = NSPrintOperation(view: PDFPagesView(document: document, fit: fit), printInfo: info)
        operation.printPanel.addAccessoryController(fit)
        operation.jobTitle = title
        return .job(Job(operation: operation, keepAlive: document))
    }

    private static func imageJob(_ image: NSImage, title: String) -> Job {
        let view = NSImageView(frame: NSRect(origin: .zero, size: image.size))
        view.image = image
        view.imageScaling = .scaleProportionallyUpOrDown
        let info = printInfo()
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.jobTitle = title
        return Job(operation: operation)
    }

    private static func documentJob(_ file: URL) -> Outcome {
        let name = file.lastPathComponent
        if let type = textDocuments[file.pathExtension.lowercased()] {
            var attributes: NSDictionary?
            do {
                let text = try NSAttributedString(url: file, options: [.documentType: type], documentAttributes: &attributes)
                let info = printInfo()
                let layout = attributes as? [NSAttributedString.DocumentAttributeKey: Any] ?? [:]
                if let size = layout[.paperSize] as? NSSize, size.width > 0, size.height > 0 { info.paperSize = size }
                if let margin = layout[.leftMargin] as? CGFloat { info.leftMargin = margin }
                if let margin = layout[.rightMargin] as? CGFloat { info.rightMargin = margin }
                if let margin = layout[.topMargin] as? CGFloat { info.topMargin = margin }
                if let margin = layout[.bottomMargin] as? CGFloat { info.bottomMargin = margin }
                return .job(textJob(text, info: info, title: name))
            } catch {
                return .failed(error.localizedDescription)
            }
        }
        // Spreadsheets, slides and iWork files only render faithfully in their own app; asking it to print could skip the
        // print panel and go straight to the default printer, so the file opens there for the user to print.
        guard NSWorkspace.shared.urlForApplication(toOpen: file) != nil else {
            return .failed("No app on this Mac can print “\(name)”.")
        }
        NSWorkspace.shared.open(file)
        return .handedOff
    }

    private static func textJob(_ text: NSAttributedString, info: NSPrintInfo, title: String) -> Job {
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let view = NSTextView(usingTextLayoutManager: false)
        view.frame = NSRect(x: 0, y: 0, width: width, height: 1)
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textStorage?.setAttributedString(text)
        view.isVerticallyResizable = true
        if let container = view.textContainer, let layout = view.layoutManager {
            layout.ensureLayout(for: container)
            view.setFrameSize(NSSize(width: width, height: ceil(layout.usedRect(for: container).height)))
        }
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.jobTitle = title
        return Job(operation: operation)
    }

    private static func markdownPage(_ markdown: String) -> String {
        "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><style>\(MarkdownRenderer.style)\(MarkdownRenderer.codeCSS)"
            + "body { padding: 0; } body > * { max-width: none; }</style></head>"
            + "<body class=\"markdown-body\">\(MarkdownRenderer.html(markdown))</body></html>"
    }

    /// Loads the page off screen, in light mode as on paper, and prints it once it and its fonts are in.
    private static func webJob(_ html: String, baseURL: URL?, title: String) async -> Outcome {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(LocalFileSchemeHandler(), forURLScheme: LocalFileSchemeHandler.scheme)
        let info = printInfo()
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: info.paperSize.height), configuration: configuration)
        view.appearance = NSAppearance(named: .aqua)
        let loader = PageLoader()
        view.navigationDelegate = loader
        if let error = await loader.load(html, baseURL: baseURL, in: view) { return .failed(error.localizedDescription) }
        _ = try? await view.callAsyncJavaScript("await document.fonts.ready", contentWorld: .page)
        let operation = view.printOperation(with: info)
        // WebKit's print view has no size of its own and prints blank pages without one.
        operation.view?.frame = view.bounds
        operation.jobTitle = title
        return .job(Job(operation: operation, keepAlive: view))
    }

    // MARK: - Running

    private static func printInfo() -> NSPrintInfo {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        return info
    }

    private static func present(_ outcome: Outcome, window: NSWindow?) {
        switch outcome {
        case .job(let job):
            job.operation.showsPrintPanel = true
            job.operation.showsProgressPanel = true
            job.operation.printPanel.options.formUnion([.showsPaperSize, .showsOrientation, .showsScaling, .showsPreview])
            run(job, window: window)
        case .handedOff: break
        case .failed(let detail): failed(detail, window: window)
        }
    }

    /// Runs as a sheet on `window`, or app-modal without one, keeping the job alive until it's done.
    static func run(_ job: Job, window: NSWindow?, completion: @escaping (Bool) -> Void = { _ in }) {
        guard let window else { return completion(job.operation.run()) }
        let runner = Runner(job: job, completion: completion)
        Runner.running.insert(runner)
        job.operation.runModal(for: window, delegate: runner,
                               didRun: #selector(Runner.operationDidRun(_:success:contextInfo:)), contextInfo: nil)
    }

    private static func failed(_ detail: String, window: NSWindow?) {
        PaletteDialog.message("Couldn't Print", detail: detail, over: window)
    }
}

@MainActor
private final class Runner: NSObject {
    static var running: Set<Runner> = []
    private let job: Printing.Job
    private let completion: (Bool) -> Void

    init(job: Printing.Job, completion: @escaping (Bool) -> Void) {
        self.job = job
        self.completion = completion
    }

    @objc func operationDidRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        Self.running.remove(self)
        completion(success)
    }
}

/// The print panel's choice of where PDF pages go: the whole paper, or the part the printer reaches.
@MainActor
private final class PageFitOptions: NSViewController, NSPrintPanelAccessorizing {
    private static let key = "printWithinPrinterMargins"

    @objc dynamic var withinPrinterMargins = UserDefaults.standard.bool(forKey: key) {
        didSet { UserDefaults.standard.set(withinPrinterMargins, forKey: Self.key) }
    }

    override func loadView() {
        let toggle = NSButton(checkboxWithTitle: "Fit pages within the printer's margins", target: self, action: #selector(toggled))
        toggle.state = withinPrinterMargins ? .on : .off
        let note = NSTextField(wrappingLabelWithString: "Typst pages have margins of their own. Without this, pages fill the paper, scaled to its size.")
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = 320
        let stack = NSStackView(views: [toggle, note])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 20, bottom: 8, right: 20)
        view = stack
    }

    @objc private func toggled(_ sender: NSButton) {
        withinPrinterMargins = sender.state == .on
    }

    func localizedSummaryItems() -> [[NSPrintPanel.AccessorySummaryKey: String]] {
        [[.itemName: "Pages", .itemDescription: withinPrinterMargins ? "Within the printer's margins" : "Fill the paper"]]
    }

    @objc nonisolated class var keyPathsForValuesAffectingLocalizedSummaryItems: Set<String> { ["withinPrinterMargins"] }

    func keyPathsForValuesAffectingPreview() -> Set<String> { ["withinPrinterMargins"] }
}

/// Prints each page of a PDF on its own sheet, scaled to fit the paper or its printable part, turned to match its orientation.
@MainActor
private final class PDFPagesView: NSView {
    private let document: PDFDocument
    private let fit: PageFitOptions

    init(document: PDFDocument, fit: PageFitOptions) {
        self.document = document
        self.fit = fit
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    private var info: NSPrintInfo { NSPrintOperation.current?.printInfo ?? .shared }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        let paper = info.paperSize
        setFrameSize(NSSize(width: paper.width, height: paper.height * CGFloat(document.pageCount)))
        range.pointee = NSRange(location: 1, length: document.pageCount)
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect {
        let paper = info.paperSize
        return NSRect(x: 0, y: paper.height * CGFloat(page - 1), width: paper.width, height: paper.height)
    }

    // Sheets start at the paper's corner, not the printable part's, which would clip its top and left.
    override func locationOfPrintRect(_ rect: NSRect) -> NSPoint { .zero }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let paper = info.paperSize
        let printable = info.imageablePageBounds
        for index in 0..<document.pageCount {
            let sheet = rectForPage(index + 1)
            guard sheet.intersects(dirtyRect), let page = document.page(at: index) else { continue }
            let area = fit.withinPrinterMargins
                ? NSRect(x: sheet.minX + printable.minX, y: sheet.minY + paper.height - printable.maxY,
                         width: printable.width, height: printable.height)
                : sheet
            var size = page.bounds(for: .cropBox).size
            if page.rotation % 180 != 0 { size = NSSize(width: size.height, height: size.width) }
            let turn = size.width != size.height && (size.width > size.height) != (area.width > area.height)
            if turn { size = NSSize(width: size.height, height: size.width) }
            let scale = min(area.width / size.width, area.height / size.height)
            context.saveGState()
            // Unflipped, so the page draws upright.
            context.translateBy(x: area.midX - size.width * scale / 2, y: area.midY + size.height * scale / 2)
            context.scaleBy(x: scale, y: -scale)
            if turn {
                context.translateBy(x: size.width, y: 0)
                context.rotate(by: .pi / 2)
            }
            page.draw(with: .cropBox, to: context)
            context.restoreGState()
        }
    }
}

/// Waits for one page load of a web view.
@MainActor
private final class PageLoader: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Error?, Never>?

    func load(_ html: String, baseURL: URL?, in view: WKWebView) async -> Error? {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            view.loadHTMLString(html, baseURL: baseURL)
        }
    }

    private func finish(_ error: Error?) {
        continuation?.resume(returning: error)
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(nil) }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(error) }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(error)
    }
}
