import AppKit
import XCTest

@testable import ZenTerm

final class AppButtonTests: WindowTestCase {
    private func mountInWindow(onTap: @escaping () -> Void) -> (AppButton, NSWindow) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered,
            defer: false)
        let button = AppButton(title: "Full Notes", variant: .quietLink, onTap: onTap)
        button.translatesAutoresizingMaskIntoConstraints = true
        button.frame = NSRect(x: 20, y: 20, width: 100, height: ChromeMetrics.Height.control)
        window.contentView?.addSubview(button)
        window.orderFrontRegardless()
        return (button, window)
    }

    private func mouse(_ type: NSEvent.EventType, at button: AppButton) throws -> NSEvent {
        let point = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        return try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: button.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1))
    }

    func test_aReleaseWithoutAPressOnTheButton_doesNotFireIt() throws {
        var taps = 0
        let (button, window) = mountInWindow { taps += 1 }
        defer { window.orderOut(nil) }

        window.sendEvent(try mouse(.leftMouseUp, at: button))

        XCTAssertEqual(taps, 0)
    }
}
