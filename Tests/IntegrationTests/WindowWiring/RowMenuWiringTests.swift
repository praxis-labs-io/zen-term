import AppKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct RowMenuWiringTests {
    private final class TypingView: NSView {
        private(set) var typed: [String] = []
        override var acceptsFirstResponder: Bool { true }
        override func keyDown(with event: NSEvent) { typed.append(event.charactersIgnoringModifiers ?? "") }
    }

    private final class Chosen {
        var titles: [String] = []
    }

    private func items(into chosen: Chosen = Chosen()) -> [[RowMenu.Item]] {
        let shown: [(String, RowMenu.Item.Shortcut?)] = [
            ("Copy", nil), ("Paste", nil), ("Close Workspace", .command(.command(.closeWorkspace))),
        ]
        return [shown.map { item in RowMenu.Item(title: item.0, shortcut: item.1) { chosen.titles.append(item.0) } }]
    }

    @Test func anOpenMenu_keepsEveryKeyFromTheViewBehindIt_andGivesThemBackOnceClosed() async throws {
        try await withBareWindow { window in
            let view = TypingView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
            window.contentView?.addSubview(view)
            window.makeFirstResponder(view)
            let keys = KeyInterceptor()
            var ran: [KeyAction] = []
            keys.onKeyAction = { ran.append($0) }
            let newTab = KeyChord(command: true, key: "t")
            keys.setKeymap([
                newTab: .command(.newTab), KeyChord(command: true, control: true, key: "w"): .command(.closeWorkspace),
            ])
            let typedClose = TypedKey.chord("w", [.command, .control], keyCode: 13)
            let typedNewTab = TypedKey.chord("t", .command, keyCode: 17)
            @MainActor func type(_ key: TypedKey, isARepeat: Bool = false) throws {
                let event = try key.event(windowNumber: window.windowNumber, isARepeat: isARepeat)
                if let kept = keys.route(event) { window.firstResponder?.keyDown(with: kept) }
            }
            let chosen = Chosen()
            let menu = RowMenu()
            menu.open(items(into: chosen), from: view, placement: .atPointer(NSPoint(x: 90, y: 90)))

            for key in [TypedKey.character("x"), .space, .returnKey, typedNewTab] { try type(key) }
            #expect(menu.isOpen, "Return with nothing highlighted chooses nothing")
            try type(.arrowDown)
            #expect(menu.highlightedTitle == "Copy")
            for key in [TypedKey.arrowDown, .arrowUp, .arrowDown] { try type(key) }
            try type(.returnKey, isARepeat: true)
            #expect(chosen.titles.isEmpty, "a held Return chooses nothing")
            try type(.returnKey)
            #expect(chosen.titles == ["Paste"])
            #expect(!menu.isOpen)

            menu.open(items(into: chosen), from: view, highlightingFirst: true)
            try type(typedClose, isARepeat: true)
            #expect(chosen.titles == ["Paste"], "a held shortcut chooses nothing")
            try type(typedClose)
            #expect(chosen.titles == ["Paste", "Close Workspace"], "a shown shortcut runs its item, not the highlight")
            #expect(!menu.isOpen)

            menu.open(items(into: chosen), from: view)
            let elsewhere = try TypedKey.character("x").event(windowNumber: 0)
            #expect(keys.route(elsewhere) != nil, "a key in another window is not the menu's")
            try type(.escape)
            #expect(!menu.isOpen)
            #expect(view.typed.isEmpty)
            #expect(ran.isEmpty)

            try type(.character("x"))
            try type(typedNewTab)
            #expect(view.typed == ["x"])
            #expect(ran == [.command(.newTab)])
        }
    }

    @Test func aMenu_closesWhenItsAnchorLeavesTheWindow_orAModalCoversIt() async {
        await withBareWindow { window in
            let pane = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
            let anchor = NSView(frame: pane.bounds)
            pane.addSubview(anchor)
            window.contentView?.addSubview(pane)
            let menu = RowMenu()
            var covers: [Bool] = []
            menu.onOpenChanged = { covers.append($0) }
            menu.open(items(), from: anchor)
            #expect(menu.isOpen)

            pane.removeFromSuperview()

            #expect(!menu.isOpen)
            #expect(covers == [true, false])
        }

        let window = HostWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600))
        defer { window.close() }
        let anchor = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        window.contentView?.addSubview(anchor)
        let menu = RowMenu()
        menu.open(items(), from: anchor)
        #expect(menu.isOpen)
        window.hoverCover = NSView()
        #expect(!menu.isOpen, "a confirm or a palette over the menu gets its own keys")
    }
}
