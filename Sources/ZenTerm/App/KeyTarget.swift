import AppKit

// The key window's controller as AppDelegate's key routing sees it, so a test can stand in for it without a window.
@MainActor
protocol KeyTarget: AnyObject {
    var isModalOverlayOpen: Bool { get }
    var isConfirmOpen: Bool { get }
    var sessionCWD: URL? { get }
    func handle(_ chord: KeyInterceptor.ReservedChord)
    func passesThrough(_ chord: Chord, as action: KeyInterceptor.ReservedChord, firstResponder: NSResponder?) -> Bool
    func keyReachedFocus(_ event: NSEvent)
    func markUsed()
    func showToast(_ content: ToastContent)
    func showFontSize(_ text: String)
}
