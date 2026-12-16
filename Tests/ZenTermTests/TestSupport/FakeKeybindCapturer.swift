import AppKit

@testable import ZenTerm

final class FakeKeybindCapturer: KeybindCapturing {
    private(set) var handler: ((NSEvent) -> Void)?
    private(set) var endCount = 0
    var isArmed: Bool { handler != nil }
    var isCapturing: Bool { isArmed }
    func beginCapture(_ handler: @escaping (NSEvent) -> Void) { self.handler = handler }
    func endCapture() {
        handler = nil
        endCount += 1
    }
    func feed(_ event: NSEvent) { handler?(event) }
}
