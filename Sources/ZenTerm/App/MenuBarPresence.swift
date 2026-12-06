import AppKit

// While no window is open, ZenTerm leaves the Dock and shows a menu bar item; a window brings the Dock icon back.
@MainActor
final class MenuBarPresence: NSObject {
    private var item: NSStatusItem?
    private let openWindow: () -> Void

    init(openWindow: @escaping () -> Void) {
        self.openWindow = openWindow
    }

    var isShown: Bool { item != nil }

    func windowsChanged(anyOpen: Bool) {
        if anyOpen { hide() } else { show() }
    }

    private func show() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let glyph = BrandMark.image("menu-bar")
        glyph?.accessibilityDescription = "ZenTerm"
        item.button?.image = glyph
        item.menu = menu()
        self.item = item
        NSApp.setActivationPolicy(.accessory)
    }

    private func hide() {
        guard let item else { return }
        NSStatusBar.system.removeStatusItem(item)
        self.item = nil
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func menu() -> NSMenu {
        let menu = NSMenu()
        let open = menu.addItem(withTitle: "Open ZenTerm", action: #selector(open(_:)), keyEquivalent: "")
        open.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit ZenTerm", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return menu
    }

    @objc private func open(_ sender: Any?) {
        openWindow()
    }
}
