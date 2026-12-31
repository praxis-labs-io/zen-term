import AppKit
import ZenTermCore

// The key window's controller as AppDelegate's key routing sees it, so a test can stand in for it without a window.
protocol KeyTarget: AnyObject {
    var isModalOverlayOpen: Bool { get }
    var isConfirmOpen: Bool { get }
    var sessionCWD: URL? { get }
    func handle(_ chord: KeyAction)
    func passesThrough(_ chord: KeyChord, as action: KeyAction, firstResponder: NSResponder?) -> Bool
    func keyReachedFocus(_ event: NSEvent)
    func markUsed()
    func showToast(_ content: ToastContent)
    func showFontSize(_ text: String)
}
