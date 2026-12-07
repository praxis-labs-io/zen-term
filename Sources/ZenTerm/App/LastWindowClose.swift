import Foundation

// Only the last window's close keeps its server terminals running. Any other close ends them as before.
enum LastWindowClose {
    // Without a recorded layout a reopen could not bring the panes back, so the close ends them.
    static func keepsWork<Window: AnyObject>(
        closing window: Window, open: [Window], isQuitting: Bool, ownsServerTerminals: Bool, isRecordingLayout: Bool
    ) -> Bool {
        open.count == 1 && open.first === window && !isQuitting && ownsServerTerminals && isRecordingLayout
    }
}
