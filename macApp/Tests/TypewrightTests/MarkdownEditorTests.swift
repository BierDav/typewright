import AppKit
import WebKit
import XCTest
@testable import Typewright

@MainActor
final class MarkdownEditorTests: XCTestCase {
    private func evaluate(_ view: WKWebView, _ script: String, until done: (Any?) -> Bool) async throws -> Any? {
        var result: Any?
        for _ in 0..<80 {
            try await Task.sleep(for: .milliseconds(100))
            result = try? await view.evaluateJavaScript(script)
            if done(result) { break }
        }
        return result
    }

    func testEditsBlocksAndKeepsTheRest() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "tw-markdown-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "Resources"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let image = NSImage(size: NSSize(width: 8, height: 4), flipped: false) { rect in
            NSColor.red.setFill()
            rect.fill()
            return true
        }
        let png = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        try png.write(to: root.appending(path: "Resources/logo.png"))
        let file = root.appending(path: "notes.md")
        let source = "# Hi\n\n![](Resources/logo.png)\n\n| a |\n|---|\n| 1 |\n\nLast  line.\n"
        try source.write(to: file, atomically: true, encoding: .utf8)

        let workspace = Workspace(url: file)
        defer { workspace.close() }
        XCTAssertTrue(workspace.showsMarkdown)
        XCTAssertFalse(Workspace.isPreviewable(file))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let editor = workspace.markdownEditor
        window.contentView = editor.view
        editor.show(file, text: workspace.text)

        // Relative images load through the file's folder.
        let widths = try await evaluate(editor.view, "[...document.images].map(i => i.complete ? i.naturalWidth : -1)") {
            ($0 as? [Int]) == [8]
        }
        XCTAssertEqual(widths as? [Int], [8])
        let kinds = try await evaluate(editor.view, "[...document.querySelectorAll('.blk')].map(b => b.className.split(' ')[1]).join()") { _ in true }
        XCTAssertEqual(kinds as? String, "k-heading,k-paragraph,k-table,k-paragraph")

        // An edit in one block changes only its lines.
        _ = try await editor.view.evaluateJavaScript("""
            const h = document.querySelector('h1.t'); h.focus(); h.textContent = 'Hello';
            h.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertText', data: 'o' })); true
            """)
        _ = try await evaluate(editor.view, "1") { _ in workspace.text != source }
        XCTAssertEqual(workspace.text, source.replacingOccurrences(of: "# Hi", with: "# Hello"))

        // A change from the source editor reaches the page.
        workspace.markdownEditorDidChange(workspace.text.replacingOccurrences(of: "Last  line.", with: "Last line, changed."))
        editor.show(file, text: workspace.text)
        let last = try await evaluate(editor.view, "[...document.querySelectorAll('.k-paragraph .t')].map(t => t.textContent).join('|')") {
            ($0 as? String)?.contains("changed") == true
        }
        XCTAssertEqual(last as? String, "|Last line, changed.")

        // Links dropped from a web page come with its styles, which don't belong in the file.
        _ = try await editor.view.evaluateJavaScript("""
            const p = [...document.querySelectorAll('.k-paragraph .t')].at(-1);
            p.insertAdjacentHTML('beforeend', '<a href="https://x.y" class="c" style="color: red">z</a>');
            p.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertFromDrop' })); true
            """)
        _ = try await evaluate(editor.view, "1") { _ in workspace.text.contains("x.y") }
        XCTAssertTrue(workspace.text.hasSuffix("changed.[z](https://x.y)\n"), workspace.text)
    }

    func testEditsTables() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "tw-tables-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "notes.md")
        let source = "Before\n\n|Name|Size|\n|---|--:|\n|one|1|\n|two|2|\n\nAfter\n"
        try source.write(to: file, atomically: true, encoding: .utf8)
        let workspace = Workspace(url: file)
        defer { workspace.close() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let editor = workspace.markdownEditor
        window.contentView = editor.view
        editor.show(file, text: workspace.text)
        let cells = try await evaluate(editor.view, "[...document.querySelectorAll('.cell')].map(c => c.textContent).join()") {
            ($0 as? String)?.isEmpty == false
        }
        XCTAssertEqual(cells as? String, "Name,Size,one,1,two,2")
        _ = try await editor.view.evaluateJavaScript("""
            window.cell = (row, col) => document.querySelectorAll('.grid tr')[row].cells[col].firstChild;
            window.key = (key, more = {}) => document.activeElement.dispatchEvent(
                new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true, ...more }));
            window.type = text => document.execCommand('insertText', false, text);
            window.menu = (grip, title) => {
                document.querySelector(grip).click();
                [...document.querySelectorAll('.menu .item')].find(i => i.querySelector('b').textContent === title)
                    .dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true }));
            };
            true
            """)
        func edit(_ script: String, _ table: String, line: UInt = #line) async throws {
            _ = try await editor.view.evaluateJavaScript("{ \(script) } true")
            let expected = "Before\n\n\(table)\n\nAfter\n"
            _ = try await evaluate(editor.view, "1") { _ in workspace.text == expected }
            XCTAssertEqual(workspace.text, expected, line: line)
        }

        // Typing rewrites only its row, with pipes escaped.
        try await edit("cell(1, 0).focus(); getSelection().selectAllChildren(cell(1, 0)); type('a|b')",
                       "|Name|Size|\n|---|--:|\n| a\\|b | 1 |\n|two|2|")
        // Tab after the last cell adds a row.
        try await edit("cell(2, 1).focus(); key('Tab'); type('three'); key('Tab'); type('3')",
                       "|Name|Size|\n|---|--:|\n| a\\|b | 1 |\n|two|2|\n| three | 3 |")
        // Enter goes down, and leaves the table from an empty last row.
        try await edit("cell(3, 0).focus(); key('Enter'); key('Enter')",
                       "|Name|Size|\n|---|--:|\n| a\\|b | 1 |\n|two|2|\n| three | 3 |")
        let outside = try await editor.view.evaluateJavaScript("document.activeElement.textContent")
        XCTAssertEqual(outside as? String, "After")
        // The menus change whole rows and columns.
        try await edit("cell(3, 0).focus(); menu('.row-grip', 'Delete row')", "|Name|Size|\n|---|--:|\n| a\\|b | 1 |\n|two|2|")
        try await edit("cell(0, 1).focus(); menu('.col-grip', 'Move left')",
                       "| Size | Name |\n| --: | --- |\n| 1 | a\\|b |\n| 2 | two |")
        try await edit("cell(0, 1).focus(); menu('.col-grip', 'Align center')",
                       "| Size | Name |\n| --: | :-: |\n| 1 | a\\|b |\n| 2 | two |")
        // Undo brings the cell back.
        try await edit("ed.undo()", "| Size | Name |\n| --: | --- |\n| 1 | a\\|b |\n| 2 | two |")
        let restored = try await evaluate(editor.view, "document.activeElement === cell(0, 1)") { $0 as? Bool == true }
        XCTAssertEqual(restored as? Bool, true)
        // Math and HTML read the same once the file is parsed again.
        _ = try await editor.view.evaluateJavaScript(#"cell(2, 1).focus(); type('$\\|x\\|'); type('$'); ed.insertMarkdown('<a id="b"></a><img src="a.png" width="9">')"#)
        let shown = try await evaluate(editor.view, "cell(2, 1).querySelector('.tw-math')?.dataset.tex + cell(2, 1).querySelector('img')?.width") {
            ($0 as? String)?.hasSuffix("9") == true
        }
        XCTAssertEqual(shown as? String, #"\Vert x\Vert9"#)
        try await edit("cell(2, 0).focus(); type('0')", "| Size | Name |\n| --: | --- |\n| 1 | a\\|b |\n"
                       + #"| 02 | $\Vert x\Vert$<a id="b"></a><img src="a.png" width="9">two |"#)
    }
}
