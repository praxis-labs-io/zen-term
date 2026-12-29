import AppKit
import TerminalKit

// What a window shows for a program's link that did not open on its own: a confirm naming what opens it, or a toast
// saying why it never opens.
enum HeldLinkPrompt {
    static func present(_ link: HeldLink, in window: WindowController, remoteFiles: RemoteFileOpener?) {
        switch link {
        case .needsConfirmation(let url):
            DispatchQueue.global(qos: .userInitiated).async { [weak window] in
                let app = NSWorkspace.shared.urlForApplication(toOpen: url)
                DispatchQueue.main.async {
                    guard let window else { return }
                    confirm(url, with: app, in: window)
                }
            }
        case .remoteFileNeedsConfirmation(let file):
            guard canConfirm(in: window) else { return }
            window.forms.presentConfirm(confirmation(for: file)) { [weak window, weak remoteFiles] in
                remoteFiles?.open(file) { window?.showToast($0) }
            }
        case .refused(let target, let reason):
            window.showToast(refusal(of: target, because: reason))
        }
    }

    private static func confirm(_ url: URL, with app: URL?, in window: WindowController) {
        guard let app else { return window.showToast(noApp(for: url)) }
        guard canConfirm(in: window) else { return }
        window.forms.presentConfirm(confirmation(for: url, appName: appName(app))) {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    static func confirmPage(
        at path: String, on machine: String?, in window: WindowController, open: @escaping () -> Void
    ) {
        guard canConfirm(in: window) else { return }
        window.forms.presentConfirm(confirmation(forPageAt: path, on: machine), onConfirm: open)
    }

    private static func canConfirm(in window: WindowController) -> Bool {
        !window.didTearDown && window.modal == nil && !window.isConfirmOpen
    }

    static func confirmation(for url: URL, appName: String) -> ConfirmPrompt {
        ConfirmPrompt(
            title: "Open Link",
            body: .message("Opening this link hands \(shown(url)) to \(appName)."),
            confirmLabel: "Open in \(appName)", confirmVariant: .primary)
    }

    static func confirmation(for file: RemoteFileLink) -> ConfirmPrompt {
        let path = TerminalLinkText.revealed(file.path)
        return ConfirmPrompt(
            title: "Open Link",
            body: .message("Opening this link copies \(path) from \(file.machine) and opens the copy."),
            confirmLabel: "Open Copy", confirmVariant: .primary)
    }

    static func confirmation(forPageAt path: String, on machine: String?) -> ConfirmPrompt {
        let place = TerminalLinkText.revealed(path) + (machine.map { " from \($0)" } ?? "")
        return ConfirmPrompt(
            title: "Open in ZenTerm",
            body: .message("Opening this link runs the scripts in \(place)."),
            confirmLabel: "Open Page", confirmVariant: .primary)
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
        TerminalLinkText.revealed(url.isFileURL ? url.path : url.absoluteString)
    }

    private static func appName(_ app: URL) -> String {
        app.deletingPathExtension().lastPathComponent
    }
}
