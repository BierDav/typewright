import PDFKit
import XCTest
@testable import Typewright

@MainActor
final class PrintingTests: XCTestCase {
    private var root: URL!
    private var ws: Workspace!
    private var window: NSWindow!
    private var compiler = ""

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("tw-print-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        compiler = CompilerManager.shared.selection
        CompilerManager.shared.selection = CompilerManager.builtin
        ws = Workspace(url: root)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.orderFront(nil)
    }

    override func tearDown() async throws {
        window.orderOut(nil)
        ws.close()
        CompilerManager.shared.selection = compiler
        try? FileManager.default.removeItem(at: root)
    }

    func testTypstPrintsItsPreviewAsPDFAndHTML() async throws {
        let main = try write("main.typ", "= Typst Heading\nTypst body text.")
        ws.select(main)
        ws.setPreview(main)
        ws.renderMode = .pdf
        try await assertPrints("Typst body text.")

        ws.renderMode = .html
        ws.scheduleCompile(delay: 0)
        try await wait { self.ws.html != nil }
        try await assertPrints("Typst body text.")
    }

    func testMarkdownPrintsRendered() async throws {
        ws.select(try write("notes.md", "# Markdown Heading\n\nSome **bold** words."))
        let text = try await printed()
        XCTAssertTrue(text.contains("Markdown Heading"))
        XCTAssertFalse(text.contains("**"), "rendered, not the source")
    }

    func testHTMLFilePrintsRendered() async throws {
        ws.select(try write("page.html", "<h1>HTML Heading</h1><p>Paragraph <b>text</b></p>"))
        let text = try await printed()
        XCTAssertTrue(text.contains("HTML Heading"))
        XCTAssertFalse(text.contains("<h1>"))
    }

    func testWordDocumentPrints() async throws {
        let docx = root.appendingPathComponent("letter.docx")
        let source = NSAttributedString(string: "Dear reader, this is Word.")
        try source.data(from: NSRange(location: 0, length: source.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
            .write(to: docx)
        ws.select(docx)
        XCTAssertEqual(ws.selectedKind, .document)
        try await assertPrints("Dear reader, this is Word.")
    }

    func testPDFTextAndImageFilesPrint() async throws {
        let pdf = root.appendingPathComponent("file.pdf")
        let source = try write("source.typ", "PDF file text.")
        ws.select(source)
        ws.setPreview(source)
        let exported = await ws.exportPDF(to: pdf)
        XCTAssertNil(exported)
        ws.select(pdf)
        try await assertPrints("PDF file text.")

        ws.select(try write("notes.txt", "Plain text line."))
        try await assertPrints("Plain text line.")

        let image = NSImage(size: NSSize(width: 40, height: 20), flipped: false) { rect in
            NSColor.red.setFill()
            rect.fill()
            return true
        }
        let png = root.appendingPathComponent("photo.png")
        try NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))!.representation(using: .png, properties: [:])!.write(to: png)
        ws.select(png)
        let pages = try await printedDocument().pageCount
        XCTAssertEqual(pages, 1)
    }

    func testHTMLExportIsOneSelfContainedPage() async throws {
        let main = try write("main.typ", "= Exported\n#image(\"dot.svg\")")
        try write("dot.svg", #"<svg xmlns="http://www.w3.org/2000/svg" width="4" height="4"><rect width="4" height="4"/></svg>"#)
        ws.select(main)
        ws.setPreview(main)
        let out = root.appendingPathComponent("out.html")
        let failure = await ws.exportHTML(to: out)
        XCTAssertNil(failure)
        let html = try String(contentsOf: out, encoding: .utf8)
        XCTAssertTrue(html.contains("Exported"))
        XCTAssertTrue(html.contains("<base href="))
        XCTAssertFalse(html.contains("twimage:"), "images travel inside the page")
        XCTAssertTrue(html.contains("src=\"data:image/svg+xml;base64,"))
    }

    // MARK: - Helpers

    @discardableResult
    private func write(_ name: String, _ text: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func assertPrints(_ expected: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        let text = try await printed()
        XCTAssertTrue(text.contains(expected), "printed: \(text)", file: file, line: line)
    }

    private func printed() async throws -> String {
        try await printedDocument().string ?? ""
    }

    /// Prints what ⌘P would to a PDF file instead of a printer.
    private func printedDocument() async throws -> PDFDocument {
        let outcome = await Printing.job(forShownIn: ws)
        guard case .job(let job) = outcome else { throw NoPrintJob(outcome: "\(outcome)") }
        let out = root.appendingPathComponent("printed-\(UUID().uuidString).pdf")
        job.operation.printInfo.jobDisposition = .save
        job.operation.printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = out
        job.operation.showsPrintPanel = false
        job.operation.showsProgressPanel = false
        let ok = await withCheckedContinuation { continuation in
            Printing.run(job, window: window) { continuation.resume(returning: $0) }
        }
        XCTAssertTrue(ok)
        return try XCTUnwrap(PDFDocument(url: out))
    }

    private struct NoPrintJob: Error {
        let outcome: String
    }

    private func wait(_ condition: @escaping () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(condition())
    }
}
