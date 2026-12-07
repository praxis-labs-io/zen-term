import AppKit

// While no window is open, ZenTerm leaves the Dock and shows a menu bar item; a window brings the Dock icon back.
@MainActor
final class MenuBarPresence: NSObject {
    private var item: NSStatusItem?
    private let load: () async -> MenuBarContents?
    private var isReading = false
    private var readsAgain = false
    private(set) lazy var menu = MenuBarMenu(choose: choose, refresh: { [weak self] in self?.refresh() })
    private let choose: (MenuBarTarget) -> Void

    init(load: @escaping () async -> MenuBarContents?, choose: @escaping (MenuBarTarget) -> Void) {
        self.load = load
        self.choose = choose
    }

    var isShown: Bool { item != nil }

    func windowsChanged(anyOpen: Bool) {
        if anyOpen { hide() } else { show() }
    }

    private func show() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Self.restingGlyph()
        item.menu = menu.menu
        self.item = item
        NSApp.setActivationPolicy(.accessory)
        refresh()
    }

    // One read at a time: a change during a read asks for one more after it, never one per change.
    func refresh() {
        guard isShown else { return }
        guard !isReading else {
            readsAgain = true
            return
        }
        isReading = true
        Task { [weak self, load] in
            let contents = await load()
            guard let self else { return }
            self.isReading = false
            if let contents, self.isShown { self.menu.show(contents) }
            if self.readsAgain {
                self.readsAgain = false
                self.refresh()
            }
        }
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
}
