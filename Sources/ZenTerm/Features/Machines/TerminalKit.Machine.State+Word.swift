import AppKit
import TerminalKit
import ZenTermCore

extension TerminalKit.Machine.State {
    var word: String {
        switch self {
        case .connected: "Connected"
        case .connecting: "Connecting"
        case .needsLogin: "Needs Login"
        case .needsUpdate: "Needs Update"
        case .unreachable: "Not Connected"
        }
    }
    func ink(in chrome: ChromeTheme) -> NSColor {
        switch self {
        case .connected: chrome.positive.nsColor
        case .needsLogin, .needsUpdate: chrome.warning.nsColor
        case .connecting, .unreachable: chrome.ink(.muted)
        }
    }
}
