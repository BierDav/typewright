import AppKit
import WebKit

@MainActor private final class FixtureWebView: WKWebView {
    var usesFlippedCoordinates = false
    override var isFlipped: Bool { usesFlippedCoordinates }
}

@main @MainActor
private struct TrafficLightsTests {
    static func main() {
        _ = NSApplication.shared
        for flipped in [false, true] {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let web = FixtureWebView(frame: NSRect(x: 37, y: 51, width: 700, height: 450))
            web.usesFlippedCoordinates = flipped
            window.contentView!.addSubview(web)
            let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
            let original = kinds.map { window.standardWindowButton($0)! }
            let sizes = original.map(\.frame.size)
            for rect in [NSRect(x: 24, y: 32, width: 60, height: 14), NSRect(x: 71, y: 19, width: 60, height: 14)] {
                hoverButtons(Unmanaged.passUnretained(window).toOpaque(), rect.minX, rect.minY, rect.width, rect.height)
                for (index, button) in original.enumerated() {
                    precondition(window.standardWindowButton(kinds[index]) === button)
                    precondition(button.frame.size == sizes[index])
                    precondition(!button.isHidden)
                    let actual = button.convert(button.bounds, to: web)
                    let expectedX = web.bounds.minX + rect.minX + CGFloat(index) * (rect.width - sizes[index].width) / 2
                    let expectedY = flipped ? web.bounds.minY + rect.midY : web.bounds.maxY - rect.midY
                    precondition(abs(actual.minX - expectedX) < 0.01, "Incorrect horizontal offset")
                    precondition(abs(actual.midY - expectedY) < 0.01, "Incorrect vertical offset")
                }
                web.setFrameOrigin(NSPoint(x: 53, y: 77))
                web.setFrameSize(NSSize(width: 680, height: 500))
            }
            hoverButtons(Unmanaged.passUnretained(window).toOpaque(), 0, 0, 0, 0)
            precondition(original.allSatisfy(\.isHidden))
            window.close()
        }
        print("System traffic-light coordinates passed for flipped and unflipped web views")
    }
}
