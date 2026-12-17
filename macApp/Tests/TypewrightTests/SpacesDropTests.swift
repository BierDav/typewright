import AppKit
import XCTest
@testable import Typewright

@MainActor
final class SpacesDropTests: XCTestCase {
    func testFolderDroppedBelowTheSpacesReachesTheSelector() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tw-spaces-drop-\(UUID().uuidString)")
        let space = root.appendingPathComponent("Space")
        try FileManager.default.createDirectory(at: space, withIntermediateDirectories: true)
        try "= Main".write(to: space.appendingPathComponent("main.typ"), atomically: true, encoding: .utf8)
        let controller = MainWindowController(space: space)
        defer {
            controller.state.workspace?.close()
            controller.close()
            try? FileManager.default.removeItem(at: root)
        }
        controller.state.sidebarVisible = true
        controller.showWindow(nil)
        controller.state.setSpacesOpen(true)
        let window = try XCTUnwrap(controller.window)
        let content = try XCTUnwrap(window.contentView)
        func find(_ view: NSView, matching predicate: @escaping (NSView) -> Bool) -> NSView? {
            if predicate(view) { return view }
            return view.subviews.lazy.compactMap { find($0, matching: predicate) }.first
        }
        let deadline = Date().addingTimeInterval(5)
        var row: NSView?
        while row == nil, Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
            row = find(content) { $0.identifier?.rawValue.hasPrefix("spaceDrop:") == true }
        }
        try await Task.sleep(for: .milliseconds(600))
        content.layoutSubtreeIfNeeded()
        let lastRow = try XCTUnwrap(row)
        let rowFrame = lastRow.convert(lastRow.bounds, to: content)
        // Well below the rows and the New Space row, still inside the selector.
        let below = NSPoint(x: rowFrame.midX, y: content.isFlipped ? rowFrame.maxY + 160 : rowFrame.minY - 160)
        var target = content.hitTest(content.convert(below, to: content.superview))
        while let view = target, !view.registeredDraggedTypes.contains(.fileURL) { target = view.superview }
        XCTAssertEqual(target?.identifier?.rawValue, "spacesDrop",
                       "Finder drops below the spaces reach \(target.map { "\(type(of: $0)) \($0.identifier?.rawValue ?? "")" } ?? "nothing")")
        let destination = try XCTUnwrap(target)
        try XCTUnwrap(destination as? any FileDropReceiving).receiver.modifierFlags = { [] }

        // A folder from outside the library asks how to add it, instead of moving into a space.
        let outside = root.appendingPathComponent("Outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let drag = SidebarDropTests.FinderDrag(source: outside, window: window)
        drag.draggingLocation = content.convert(below, to: nil)
        defer { FileDragSession.shared.end() }
        XCTAssertEqual(destination.draggingEntered(drag), .move)
        XCTAssertTrue(destination.prepareForDragOperation(drag))
        XCTAssertTrue(destination.performDragOperation(drag))
        XCTAssertEqual(controller.state.prompt?.page.title, "Import “Outside”")
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: space.appendingPathComponent("Outside").path))
    }
}
