import AppKit
import WebKit

// WebKit gives no URL for the link under the pointer, so each item runs WebKit's new-window item and takes its request.
@MainActor
final class PageContextMenu {
    private final class Item: NSMenuItem {
        private let run: () -> Void

        init(title: String, symbol: String, run: @escaping () -> Void) {
            self.run = run
            super.init(title: title, action: #selector(choose), keyEquivalent: "")
            target = self
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }

        required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

        @objc private func choose() { run() }
    }

    weak var page: PageSurface?
    private static let answerLimit = Duration.seconds(5)
    private var pending: (choice: PageLinkChoice, chosen: ContinuousClock.Instant)?

    func edit(_ menu: NSMenu) {
        pending = nil
        guard let page else { return }
        let items = menu.items
        let described = items.map {
            PageMenuLayout.Item(
                identifier: $0.identifier?.rawValue, title: $0.title, isSeparator: $0.isSeparatorItem,
                isEnabled: $0.isEnabled)
        }
        guard let entries = PageMenuLayout.entries(for: described, state: page.menuState) else { return }
        menu.removeAllItems()
        for entry in entries { menu.addItem(item(for: entry, from: items)) }
    }

    // A choice WebKit never answered would otherwise go to a script's later window.
    func forgetChoice() { pending = nil }

    func take(_ action: WKNavigationAction, in webView: WKWebView) -> Bool {
        guard let (choice, chosen) = pending, let page, action.navigationType == .other, let url = action.request.url
        else { return false }
        pending = nil
        guard chosen.duration(to: .now) < Self.answerLimit else { return false }
        switch page.menuState.outcome(of: choice, link: page.address(ofLink: url)) {
        case .open(let link, let destination): page.delegate?.page(page, open: link, in: destination)
        case .browser(let link): PageBrowser.open(link)
        case .download: page.downloadSaver.save(action.request, in: webView)
        case .refused: NSSound.beep()
        }
        return true
    }

    private func item(for entry: PageMenuLayout.Entry, from items: [NSMenuItem]) -> NSMenuItem {
        switch entry {
        case .kept(let index): return items[index]
        case .separator: return .separator()
        case .page(let action):
            return Item(title: action.title, symbol: action.symbol) { [weak page] in page?.perform(action) }
        case .link(let choice, let title, let carrier):
            let carrier = items[carrier]
            return Item(title: title, symbol: choice.symbol) { [weak self] in
                guard let self, let action = carrier.action else { return }
                self.pending = (choice, .now)
                if !NSApp.sendAction(action, to: carrier.target, from: carrier) { self.pending = nil }
            }
        }
    }
}
