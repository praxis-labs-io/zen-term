import AppKit
import TabKit
import XCTest

@testable import ZenTerm

final class TabBarViewTests: WindowTestCase {
    private func mount(_ tabBar: TabBarView) {
        tabBar.translatesAutoresizingMaskIntoConstraints = true
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 60),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView?.addSubview(tabBar)
        tabBar.frame = NSRect(x: 0, y: 0, width: 400, height: 30)
    }

    private func item(_ id: Int, _ title: String, index: Int, active: Bool = false) -> TabBarItem {
        TabBarItem(id: TabID(id), index: index, title: title, isActive: active, indicator: nil)
    }

    func test_aTabRunningAProgram_leadsWithItsChip() throws {
        let tabBar = TabBarView(onSelect: { _ in }, onClose: { _ in }, onRename: { _ in })
        mount(tabBar)
        var nvim = item(1, "zen-term", index: 1, active: true)
        nvim.process = ProcessIcon.forProgram("nvim")
        let plain = item(2, "notes", index: 2)

        tabBar.render([nvim, plain])
        tabBar.layoutSubtreeIfNeeded()

        let chips = tabBar.chipsForTesting
        let badge = try XCTUnwrap(chips[0].processBadgeForTesting, "a tab running nvim shows a chip")
        XCTAssertEqual(badge.process?.name, "Neovim")
        XCTAssertNil(chips[1].processBadgeForTesting, "a tab with no process shows no chip")
    }

    func test_aKeptChip_swapsToTheNewProgramsMark() throws {
        let tabBar = TabBarView(onSelect: { _ in }, onClose: { _ in }, onRename: { _ in })
        mount(tabBar)
        var tab = item(1, "zen-term", index: 1, active: true)
        tab.process = .shell
        tabBar.render([tab])

        tab.process = ProcessIcon.forProgram("lazygit")
        tabBar.render([tab])

        XCTAssertEqual(try XCTUnwrap(tabBar.chipsForTesting.first?.processBadgeForTesting).process?.name, "Git")
    }

    func test_hoveringAChip_layingOutItsCloseButton_conflictsWithNoConstraint() {
        let tabBar = TabBarView(onSelect: { _ in }, onClose: { _ in }, onRename: { _ in })
        mount(tabBar)

        let conflicts = constraintConflicts {
            tabBar.render([item(1, "one", index: 1, active: true), item(2, "two", index: 2)])
            tabBar.layoutSubtreeIfNeeded()
            for chip in tabBar.chipsForTesting {
                chip.setHovered(true)
                chip.layoutSubtreeIfNeeded()
            }
        }

        XCTAssertEqual(conflicts, [])
    }

    func test_render_keepsEachTabsChipAcrossARerender() throws {
        let tabBar = TabBarView(onSelect: { _ in }, onClose: { _ in }, onRename: { _ in })
        mount(tabBar)
        tabBar.render([item(1, "one", index: 1, active: true), item(2, "two", index: 2)])
        let before = tabBar.chipsForTesting

        tabBar.render([item(1, "renamed", index: 1, active: true), item(2, "two", index: 2)])

        let after = tabBar.chipsForTesting
        XCTAssertEqual(after.count, 2)
        XCTAssertTrue(before[0] === after[0], "the chip for tab 1 is the same view")
        XCTAssertTrue(before[1] === after[1], "and so is tab 2's")
        XCTAssertEqual(
            tabBar.chipLabelsForTesting.first?.string, "renamed", "the kept chip shows the new title")
    }

    func test_render_dropsTheChipOfAClosedTab() {
        let tabBar = TabBarView(onSelect: { _ in }, onClose: { _ in }, onRename: { _ in })
        mount(tabBar)
        tabBar.render([item(1, "one", index: 1, active: true), item(2, "two", index: 2)])
        let closing = tabBar.chipsForTesting[1]

        tabBar.render([item(1, "one", index: 1, active: true)])

        XCTAssertEqual(tabBar.chipsForTesting.count, 1)
        XCTAssertNil(closing.superview, "the closed tab's chip leaves the bar")
    }

    func test_render_renumbersAKeptChipsShortcut() {
        let tabBar = TabBarView(onSelect: { _ in }, onClose: { _ in }, onRename: { _ in })
        mount(tabBar)
        tabBar.render([item(1, "one", index: 1, active: true), item(2, "two", index: 2)])
        XCTAssertEqual(tabBar.chipTooltipsForTesting[1].shortcut, CommandCatalog.spec(for: .selectTab(2)).shortcut)

        tabBar.render([item(2, "two", index: 1, active: true)])

        XCTAssertEqual(
            tabBar.chipTooltipsForTesting[0].shortcut, CommandCatalog.spec(for: .selectTab(1)).shortcut,
            "the kept chip's tooltip names its new number")
    }

    func test_reapplyTheme_beforeAnyRender_doesNotCrash() {
        let tabBar = TabBarView(onSelect: { _ in }, onClose: { _ in }, onRename: { _ in })
        tabBar.reapplyThemeTree()
        XCTAssertTrue(tabBar.chipsForTesting.isEmpty)
    }

    func test_chipLabel_isTheTitleAlone() {
        let tabBar = TabBarView(onSelect: { _ in }, onClose: { _ in }, onRename: { _ in })
        mount(tabBar)
        tabBar.render([item(1, "one", index: 1, active: true), item(10, "ten", index: 10)])

        XCTAssertEqual(tabBar.chipLabelsForTesting.map(\.string), ["one", "ten"], "no number, no command glyph")
    }

    func test_chipTooltip_namesThatTabsDirectoryWithCommandShortcut() {
        let home = PathDisplay.homePath
        let dirs = [TabID(1): URL(fileURLWithPath: home + "/Dev/one"), TabID(10): URL(fileURLWithPath: "/tmp/ten")]
        let tabBar = TabBarView(onSelect: { _ in }, onClose: { _ in }, onRename: { _ in }, directory: { dirs[$0] })
        tabBar.render([
            TabBarItem(id: TabID(1), index: 1, title: "one", isActive: true, indicator: nil),
            TabBarItem(id: TabID(10), index: 10, title: "ten", isActive: false, indicator: nil),
        ])
        let tooltips = tabBar.chipTooltipsForTesting
        XCTAssertEqual(tooltips.count, 2)
        XCTAssertEqual(tooltips[0].label, "~/Dev/one")
        XCTAssertEqual(tooltips[0].shortcut, CommandCatalog.spec(for: .selectTab(1)).shortcut)
        XCTAssertEqual(tooltips[1].label, "/tmp/ten")
        XCTAssertNil(tooltips[1].shortcut)
    }

    private func mouseEvent() throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    private func hover(_ chip: NSView) throws {
        TooltipPresenter.shared.dismiss()
        chip.mouseEntered(with: try mouseEvent())
    }

    private func mountKeyed(_ tabBar: TabBarView) -> NSWindow {
        tabBar.translatesAutoresizingMaskIntoConstraints = true
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 60),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView?.addSubview(tabBar)
        tabBar.frame = NSRect(x: 0, y: 0, width: 400, height: 30)
        window.makeKeyAndOrderFront(nil)
        tabBar.layoutSubtreeIfNeeded()
        return window
    }

    private func click(_ view: NSView, count: Int) throws {
        let event = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0,
                clickCount: count, pressure: 1))
        view.mouseDown(with: event)
    }

    func test_doubleClickingAChip_asksToRenameThatTab() throws {
        var renamed: [TabID] = []
        let tabBar = TabBarView(onSelect: { _ in }, onClose: { _ in }, onRename: { renamed.append($0) })
        _ = mountKeyed(tabBar)
        tabBar.render([item(1, "zen-term", index: 1, active: true), item(2, "api", index: 2)])

        try click(tabBar.chipsForTesting[1], count: 1)
        try click(tabBar.chipsForTesting[1], count: 2)

        XCTAssertEqual(renamed, [TabID(2)], "the chip that was double-clicked, not the active tab")
    }

    func test_singleClickingAChip_selectsAndAsksForNoRename() throws {
        var selected: [TabID] = []
        var renamed: [TabID] = []
        let tabBar = TabBarView(
            onSelect: { selected.append($0) }, onClose: { _ in }, onRename: { renamed.append($0) })
        _ = mountKeyed(tabBar)
        tabBar.render([item(1, "zen-term", index: 1, active: true), item(2, "api", index: 2)])

        try click(tabBar.chipsForTesting[1], count: 1)

        XCTAssertEqual(selected, [TabID(2)])
        XCTAssertTrue(renamed.isEmpty)
    }

    private func windowEvent(
        _ type: NSEvent.EventType, in window: NSWindow, at point: CGPoint, clicks: Int = 1, at time: TimeInterval = 0
    ) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: time,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks,
                pressure: 1))
    }

    private func windowPoint(_ view: NSView) -> CGPoint {
        view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
    }

    private var pressed: NSView?

    private func down(_ window: NSWindow, at point: CGPoint, clicks: Int = 1, time: TimeInterval = 0) throws {
        let target = window.contentView?.superview?.hitTest(point)
        pressed = target
        target?.mouseDown(with: try windowEvent(.leftMouseDown, in: window, at: point, clicks: clicks, at: time))
    }

    private func up(_ window: NSWindow, at point: CGPoint, clicks: Int = 1, time: TimeInterval = 0) throws {
        pressed?.mouseUp(with: try windowEvent(.leftMouseUp, in: window, at: point, clicks: clicks, at: time))
        pressed = nil
    }

    private func press(
        _ window: NSWindow, at point: CGPoint, release releasePoint: CGPoint? = nil, clicks: Int = 1,
        time: TimeInterval = 0
    ) throws {
        try down(window, at: point, clicks: clicks, time: time)
        try up(window, at: releasePoint ?? point, clicks: clicks, time: time)
    }

    private func settledBar(
        _ items: [TabBarItem], onSelect: @escaping (TabID) -> Void = { _ in },
        onClose: @escaping (TabID) -> Void = { _ in }, onRename: @escaping (TabID) -> Void = { _ in }
    ) -> (bar: TabBarView, window: NSWindow) {
        let bar = TabBarView(onSelect: onSelect, onClose: onClose, onRename: onRename)
        let window = mountKeyed(bar)
        bar.render(items)
        bar.layoutSubtreeIfNeeded()
        return (bar, window)
    }

    func test_theCloseButton_closesOnMouseUp_andNotOnPress() throws {
        var closed: [TabID] = []
        var selected: [TabID] = []
        let (bar, window) = settledBar(
            [item(1, "one", index: 1, active: true), item(2, "two", index: 2)],
            onSelect: { selected.append($0) }, onClose: { closed.append($0) })
        let chip = bar.chipsForTesting[1]
        try hover(chip)
        bar.layoutSubtreeIfNeeded()
        let target = windowPoint(chip.closeButtonForTesting)

        try down(window, at: target)
        XCTAssertTrue(closed.isEmpty, "a press alone closes nothing")
        try up(window, at: target)

        XCTAssertEqual(closed, [TabID(2)])
        XCTAssertTrue(selected.isEmpty, "the x never selects the tab it closes")
    }

    func test_aPressOnTheCloseButtonDraggedOut_closesNothing_andReordersNothing() throws {
        var closed: [TabID] = []
        let (bar, window) = settledBar(
            [item(1, "one", index: 1, active: true), item(2, "two", index: 2)], onClose: { closed.append($0) })
        let chip = bar.chipsForTesting[1]
        try hover(chip)
        bar.layoutSubtreeIfNeeded()
        let before = bar.chipsForTesting.map(\.frame)

        try press(window, at: windowPoint(chip.closeButtonForTesting), release: CGPoint(x: 390, y: 40))

        XCTAssertTrue(closed.isEmpty)
        XCTAssertEqual(bar.chipsForTesting.map(\.frame), before)
    }

    func test_doubleClickingTheCloseButton_closesOneTab_andRenamesNone() throws {
        var items = [
            item(1, "one", index: 1, active: true), item(2, "two", index: 2), item(3, "three", index: 3),
        ]
        var closed: [TabID] = []
        var renamed: [TabID] = []
        var barRef: TabBarView?
        let (bar, window) = settledBar(
            items,
            onClose: { id in
                closed.append(id)
                items.removeAll { $0.id == id }
                barRef?.render(items)
                barRef?.layoutSubtreeIfNeeded()
            },
            onRename: { renamed.append($0) })
        barRef = bar
        try press(window, at: windowPoint(bar.chipsForTesting[2]), clicks: 1, time: 1)
        let chip = bar.chipsForTesting[1]
        try hover(chip)
        bar.layoutSubtreeIfNeeded()
        let target = windowPoint(chip.closeButtonForTesting)

        try press(window, at: target, clicks: 1, time: 10)
        try press(window, at: target, clicks: 2, time: 10.2)

        XCTAssertEqual(closed, [TabID(2)], "one tab closes, not the one that slid under the pointer")
        XCTAssertTrue(renamed.isEmpty, "and the second click of the pair renames nothing")
    }

    func test_theCloseButton_isAbsentAtRest_soTheSlotClicksThroughToTheChip() throws {
        var closed: [TabID] = []
        var selected: [TabID] = []
        let (bar, window) = settledBar(
            [item(1, "one", index: 1, active: true), item(2, "two", index: 2)],
            onSelect: { selected.append($0) }, onClose: { closed.append($0) })
        let chip = bar.chipsForTesting[1]
        let slotCenter = CGPoint(x: chip.closeFrameForTesting.midX, y: chip.closeFrameForTesting.midY)

        XCTAssertFalse(chip.isCloseVisibleForTesting)
        XCTAssertTrue(chip.hitTest(chip.convert(slotCenter, to: chip.superview)) === chip)

        try press(window, at: chip.convert(slotCenter, to: nil))

        XCTAssertEqual(selected, [TabID(2)])
        XCTAssertTrue(closed.isEmpty)
    }

    func test_aMiddleClick_closesTheTab_includingOverItsCloseButton() throws {
        var closed: [TabID] = []
        let (bar, window) = settledBar(
            [item(1, "one", index: 1, active: true), item(2, "two", index: 2)], onClose: { closed.append($0) })
        let chip = bar.chipsForTesting[1]
        try hover(chip)
        bar.layoutSubtreeIfNeeded()
        let middle = try middleMouseDown(in: window)

        let overLabel = try XCTUnwrap(
            window.contentView?.superview?.hitTest(
                chip.convert(CGPoint(x: chip.labelFrameForTesting.midX, y: chip.labelFrameForTesting.midY), to: nil)))
        overLabel.otherMouseDown(with: middle)
        let overClose = try XCTUnwrap(
            window.contentView?.superview?.hitTest(windowPoint(chip.closeButtonForTesting)))
        XCTAssertTrue(overClose.isDescendant(of: chip.closeButtonForTesting), "the x is what the pointer is over")
        overClose.otherMouseDown(with: middle)

        XCTAssertEqual(closed, [TabID(2), TabID(2)])
    }

    func test_onlyTheMiddleButtonCloses() {
        XCTAssertTrue(TerminalTabChip.closesOn(mouseButton: 2))
        XCTAssertFalse(TerminalTabChip.closesOn(mouseButton: 0))
        XCTAssertFalse(TerminalTabChip.closesOn(mouseButton: 1))
        XCTAssertFalse(TerminalTabChip.closesOn(mouseButton: 3))
    }

    private func middleMouseDown(in window: NSWindow) throws -> NSEvent {
        let cg = try XCTUnwrap(
            CGEvent(
                mouseEventSource: nil, mouseType: .otherMouseDown, mouseCursorPosition: .zero,
                mouseButton: .center))
        let event = try XCTUnwrap(NSEvent(cgEvent: cg))
        XCTAssertEqual(event.buttonNumber, 2, "the event is a real middle press")
        return event
    }
}
