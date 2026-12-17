import XCTest
@testable import Typewright

@MainActor
final class PaletteFilesTests: XCTestCase {
    func testHiddenFoldersListOnlyWhenAskedFor() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tw-folders-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["b", "A", ".hidden"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try Data().write(to: root.appendingPathComponent("file.txt"))
        XCTAssertEqual(PaletteFiles.subfolders(of: root, hidden: false).map(\.lastPathComponent), ["A", "b"])
        XCTAssertEqual(PaletteFiles.subfolders(of: root, hidden: true).map(\.lastPathComponent), [".hidden", "A", "b"])
    }

    func testArrowKeysMoveTheDialogSelection() {
        XCTAssertEqual(PaletteDialog.arrowDelta(125), 1)
        XCTAssertEqual(PaletteDialog.arrowDelta(126), -1)
        XCTAssertNil(PaletteDialog.arrowDelta(36))
    }
}
