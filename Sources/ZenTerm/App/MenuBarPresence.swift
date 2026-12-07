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
        item.button?.image = Self.restingGlyph()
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

    // The menu bar strokes the app icon's mark at 1.5 of its 24 units, where the bundled mark uses 2.
    static func restingGlyph() -> NSImage? {
        let bundled = #"stroke-width="2""#
        guard
            let url = ZenTermResources.bundle.url(
                forResource: "origami", withExtension: "svg", subdirectory: "Resources"),
            let svg = try? String(contentsOf: url, encoding: .utf8), svg.contains(bundled),
            let image = NSImage(data: Data(svg.replacingOccurrences(of: bundled, with: #"stroke-width="1.5""#).utf8))
        else { return nil }
        image.isTemplate = true
        image.size = NSSize(width: glyphSide, height: glyphSide)
        image.accessibilityDescription = "ZenTerm"
        return image
    }

    // The height Apple's guidelines give a menu bar glyph.
    private static let glyphSide: CGFloat = 18

    func menu() -> NSMenu {
        let menu = NSMenu()
        let open = menu.addItem(withTitle: "Open ZenTerm", action: #selector(open(_:)), keyEquivalent: "")
        open.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit ZenTerm", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(
            withTitle: "Quit and End Programs", action: #selector(AppDelegate.quitAndEndPrograms(_:)), keyEquivalent: ""
        )
        return menu
    }

    @objc private func open(_ sender: Any?) {
        openWindow()
    }
}
