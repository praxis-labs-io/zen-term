import AppKit

// While no window is open, ZenTerm leaves the Dock and shows a menu bar item; a window brings the Dock icon back.
@MainActor
final class MenuBarPresence: NSObject {
    private var item: NSStatusItem?
    private var isAgentWaiting = false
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

    func agentsChanged(anyWaiting: Bool) {
        guard anyWaiting != isAgentWaiting else { return }
        isAgentWaiting = anyWaiting
        item?.button?.image = glyph()
    }

    func glyph() -> NSImage? { isAgentWaiting ? Self.waitingGlyph() : Self.restingGlyph() }

    private func show() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = glyph()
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

    // The mark with a dot in its top-left corner, its strokes cleared in a ring around the dot so the two read apart.
    static func waitingGlyph() -> NSImage? {
        guard let resting = restingGlyph() else { return nil }
        let image = NSImage(size: resting.size, flipped: true) { rect in
            resting.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            let unit = rect.width / markGrid
            func circle(radius: CGFloat) -> NSBezierPath {
                let center = NSPoint(x: waitingDot.x * unit, y: waitingDot.y * unit)
                return NSBezierPath(
                    ovalIn: NSRect(
                        x: center.x - radius * unit, y: center.y - radius * unit, width: 2 * radius * unit,
                        height: 2 * radius * unit))
            }
            NSGraphicsContext.current?.compositingOperation = .clear
            circle(radius: waitingClearance).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            circle(radius: waitingDotRadius).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "ZenTerm, an agent is waiting"
        return image
    }

    // The height Apple's guidelines give a menu bar glyph.
    private static let glyphSide: CGFloat = 18
    // In the mark's own 24-unit grid.
    private nonisolated static let markGrid: CGFloat = 24
    private nonisolated static let waitingDot = NSPoint(x: 3.2, y: 2.2)
    // swiftlint:disable:next untokened_radius - a point in the mark's own grid, not a chrome corner
    private nonisolated static let waitingDotRadius: CGFloat = 2.25
    private nonisolated static let waitingClearance: CGFloat = 3.75
}
