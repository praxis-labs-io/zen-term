import AppKit
import TerminalKit

// What a window shows for a program's link that did not open on its own: a confirm naming the app it opens in, or a
// toast saying why it never opens.
@MainActor
enum HeldLinkPrompt {
    static func present(_ link: HeldLink, in window: WindowController) {
        switch link {
        case .needsConfirmation(let url):
            guard let app = NSWorkspace.shared.urlForApplication(toOpen: url) else {
                return window.showToast(noApp(for: url))
            }
            guard !window.didTearDown, window.modal == nil, !window.isConfirmOpen else { return }
            window.forms.presentConfirm(confirmation(for: url, appName: appName(app))) {
                NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            }
        case .refused(let target, let reason):
            window.showToast(refusal(of: target, because: reason))
        }
    }

    static func confirmation(for url: URL, appName: String) -> ConfirmPrompt {
        ConfirmPrompt(
            title: "Open Link",
            body: .message("Opening this link hands \(shown(url)) to \(appName)."),
            confirmLabel: "Open in \(appName)", confirmVariant: .primary)
    }

    static func noApp(for url: URL) -> ToastContent {
        ToastContent(variant: .warning, title: "Link Not Opened", message: "No app on this Mac opens \(shown(url)).")
    }

    static func refusal(of target: String, because reason: HeldLink.Refusal) -> ToastContent {
        switch reason {
        case .runsCode:
            ToastContent(
                variant: .warning, title: "Link Not Opened",
                message: "\(target) could run code, so ZenTerm did not open it.")
        case .hiddenCharacters:
            ToastContent(
                variant: .warning, title: "Link Not Opened",
                message: "\(target) holds hidden characters, so ZenTerm did not open it.")
        case .missing:
            ToastContent(variant: .warning, title: "File Not Found", message: "\(target) is not on this Mac.")
        case .malformed:
            ToastContent(variant: .warning, title: "Link Not Opened", message: "ZenTerm cannot open \(target).")
        }
    }

    private static func shown(_ url: URL) -> String {
        TerminalLinkText.revealed(url.absoluteString)
    }

    private static func appName(_ app: URL) -> String {
        app.deletingPathExtension().lastPathComponent
    }
}
