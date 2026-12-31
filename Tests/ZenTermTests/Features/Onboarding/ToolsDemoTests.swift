import AppKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked, ReducedMotion(enabled: false))
struct ToolsDemoTests {
    private struct Mounted {
        let screen: ToolsScreen
        let clock: ManualClock
        let lifetime: ShowcaseLifetime
        let lazygit: LazygitView
        let scratchButton: IconButton
        let lazygitButton: IconButton
        let selector: SegmentedControl

        init(_ screen: ToolsScreen = ToolsScreen(), clock: ManualClock = ManualClock()) throws {
            self.screen = screen
            self.clock = clock
            lifetime = ShowcaseLifetime(clock: clock)
            let stops = screen.mount(
                OnboardingScreenContext(lifetime: lifetime, direction: .forward, advance: {})
            ).focusStops
            lazygit = try #require(stops[0] as? LazygitView)
            scratchButton = try #require(stops[1] as? IconButton)
            lazygitButton = try #require(stops[2] as? IconButton)
            selector = try #require(stops[3] as? SegmentedControl)
        }

        func choose(_ choice: ToolsDemo.Choice) throws {
            selector.select(try #require(ToolsDemo.Choice.allCases.firstIndex(of: choice)))
        }

        var chosen: ToolsDemo.Choice { ToolsDemo.Choice.allCases[selector.selectedIndex] }
    }

    @Test func automaticTourReadsScratchThenCyclesWithoutRestartingEitherSession() throws {
        let mounted = try Mounted()
        mounted.clock.advance(by: Motion.Sample.arrival + Motion.Sample.interval)
        #expect(mounted.chosen == .scratch)
        while let delay = mounted.screen.demo.scratch.nextDelay {
            #expect(mounted.chosen == .scratch)
            mounted.clock.advance(by: delay + 0.001)
        }
        mounted.clock.advance(by: Motion.Sample.readingBeat + Motion.Sample.cue - 0.05)
        #expect(mounted.chosen == .scratch)
        mounted.clock.advance(by: 0.1)
        #expect(mounted.chosen == .dock)
        mounted.clock.advance(by: Motion.Sample.interval - 0.2)
        #expect(mounted.chosen == .dock)
        mounted.clock.advance(by: 0.2)
        for cycle in 0..<2 {
            if cycle > 0 {
                for choice in [ToolsDemo.Choice.scratch, .dock, .scratch] {
                    mounted.clock.advance(by: Motion.Sample.interval)
                    #expect(mounted.chosen == choice)
                    #expect(mounted.screen.demo.scratch.nextDelay == nil)
                }
            }
            #expect(mounted.screen.demo.place == .init(float: .scratch))
            mounted.clock.advance(by: Motion.Sample.interval)
            #expect(mounted.screen.demo.place == .init(float: .lazygit))
            #expect(mounted.screen.demo.conversation.nextDelay == nil)
            #expect(mounted.screen.demo.scratch.nextDelay == nil)
        }
        mounted.lifetime.cancel()
        #expect(!mounted.clock.hasPendingWork)
    }

    @Test func aManualDockDoesNotWaitForScratch() throws {
        let mounted = try Mounted()
        mounted.clock.advance(by: Motion.Sample.arrival + Motion.Sample.interval)
        try mounted.choose(.dock)
        #expect(mounted.chosen == .dock)
        #expect(mounted.screen.demo.scratch.nextDelay != nil)
        mounted.clock.advance(by: Motion.Sample.interval)
        #expect(mounted.chosen == .dock)
        mounted.clock.advance(by: Motion.Sample.readingBeat + 0.01)
        #expect(mounted.chosen == .scratch)
        mounted.lifetime.cancel()
    }

    @Test func lazygitOpensOnceTheConversationHasArrived() throws {
        let mounted = try Mounted()
        #expect(mounted.screen.demo.running.isEmpty)
        #expect(!mounted.lazygitButton.isActive)
        mounted.clock.advance(by: Motion.Sample.arrival)
        #expect(mounted.screen.demo.running == [.lazygit])
        #expect(mounted.lazygitButton.isActive)
        #expect(mounted.lazygit.superview != nil)
        mounted.lifetime.cancel()
    }

    @Test func aChoiceBeforeTheEntranceEndsReplacesTheOpening() throws {
        let mounted = try Mounted()
        mounted.scratchButton.onClick()
        #expect(mounted.screen.demo.place == .init(float: .scratch))
        #expect(mounted.chosen == .scratch)
        mounted.clock.advance(by: Motion.Sample.arrival)
        #expect(mounted.screen.demo.place == .init(float: .scratch))
        #expect(mounted.screen.demo.running == [.scratch])
        mounted.lifetime.cancel()
    }

    @Test func aMinimizedToolRestoresItsPlaceAndFileThroughEitherControl() throws {
        let mounted = try Mounted()
        mounted.clock.advance(by: Motion.Sample.arrival)
        mounted.lazygit.onSelect?(1)
        mounted.lazygitButton.onClick()
        #expect(mounted.screen.demo.isMinimized)
        #expect(mounted.lazygitButton.activity == .live)
        #expect(mounted.screen.demo.file == 1)
        mounted.lazygitButton.onClick()
        #expect(mounted.screen.demo.place == .init(float: .lazygit))
        mounted.lazygitButton.onClick()
        #expect(mounted.screen.demo.isMinimized)
        try mounted.choose(.lazygit)
        #expect(mounted.screen.demo.place == .init(float: .lazygit))
        try mounted.choose(.scratch)
        try mounted.choose(.dock)
        try mounted.choose(.lazygit)
        #expect(mounted.screen.demo.file == 1)
        mounted.lifetime.cancel()
    }

    @Test func aMinimizedScratchWaitsWhereItWasAndGoesOn() throws {
        let mounted = try Mounted()
        mounted.clock.advance(by: Motion.Sample.arrival)
        mounted.scratchButton.onClick()
        mounted.clock.advance(by: 0.9)
        let typed = mounted.screen.demo.scratch.terminals[0].input
        #expect(typed?.isEmpty == false)
        let remaining = mounted.screen.demo.scratch.remaining
        mounted.scratchButton.onClick()
        mounted.clock.advance(by: Motion.Sample.interval)
        #expect(mounted.screen.demo.scratch.remaining == remaining)
        mounted.clock.advance(by: Motion.Sample.readingBeat + 0.01)
        #expect(mounted.screen.demo.place == .init(float: .scratch))
        try mounted.choose(.dock)
        #expect(mounted.screen.demo.scratch.terminals[0].input == typed)
        mounted.clock.advance(by: 20)
        #expect(mounted.screen.demo.scratch.remaining == 0)
        mounted.lifetime.cancel()
    }

    @Test func dockedScratchStaysBesideTheConversationUnderAnotherTool() throws {
        let mounted = try Mounted()
        try mounted.choose(.dock)
        #expect(mounted.screen.demo.place == .init(isDocked: true))
        #expect(!mounted.scratchButton.isActive)
        #expect(mounted.scratchButton.activity == nil)
        try mounted.choose(.lazygit)
        #expect(mounted.screen.demo.place == .init(float: .lazygit, isDocked: true))
        mounted.lazygitButton.onClick()
        #expect(mounted.screen.demo.place == .init(isDocked: true))
        #expect(mounted.chosen == .dock)
        mounted.scratchButton.onClick()
        #expect(mounted.screen.demo.place == .init(float: .scratch))
        mounted.lifetime.cancel()
    }

    @Test func aClosedToolStartsOver() {
        var demo = ToolsDemo()
        demo.conversation.finish()
        demo.selectFile(2)
        demo.end(.lazygit)
        #expect(demo.isMinimized)
        #expect(demo.file == 0)
        #expect(!demo.running.contains(.lazygit))
        demo.choose(.dock)
        let whole = demo.scratch.remaining
        demo.scratch.finish()
        demo.end(.scratch)
        #expect(demo.isMinimized)
        #expect(demo.choice == .scratch)
        #expect(demo.scratch.remaining == whole)
        #expect(demo.closed.contains(.scratch))
        demo.choose(.lazygit)
        #expect(demo.closed.contains(.scratch))
        demo.choose(.scratch)
        #expect(!demo.closed.contains(.scratch))
    }

    @Test func onlyScratchOffersToDock() {
        #expect(ToolsDemo.Tool.scratch.spec.headerControls.contains(.moveToLayout))
        #expect(!ToolsDemo.lazygit.headerControls.contains { $0 == .moveToLayout || $0 == .dock })
    }

    @Test func theAgentsNewFileJoinsTheListWithoutChangingTheSelection() throws {
        let mounted = try Mounted()
        mounted.clock.advance(by: Motion.Sample.arrival)
        #expect(mounted.screen.demo.files.count == 2)
        mounted.lazygit.keyDown(with: try TypedKey.arrowDown.event())
        #expect(mounted.screen.demo.file == 1)
        mounted.lazygit.keyDown(with: try TypedKey.arrowUp.event())
        #expect(mounted.screen.demo.file == 0)
        mounted.lazygit.onSelect?(2)
        #expect(mounted.screen.demo.file == 0)
        mounted.lazygit.onSelect?(1)
        mounted.clock.advance(by: 10)
        #expect(mounted.screen.demo.files.count == 3)
        #expect(mounted.screen.demo.file == 1)
        mounted.lifetime.cancel()
    }

    @Test func leavingStopsEverythingAndComingBackGoesOn() throws {
        let mounted = try Mounted()
        mounted.lifetime.cancel()
        #expect(!mounted.clock.hasPendingWork)
        let second = try Mounted(mounted.screen, clock: mounted.clock)
        second.clock.advance(by: Motion.Sample.arrival)
        second.lazygit.onSelect?(1)
        second.scratchButton.onClick()
        second.clock.advance(by: 1)
        let remaining = second.screen.demo.scratch.remaining
        second.lifetime.cancel()
        #expect(!second.clock.hasPendingWork)
        let third = try Mounted(second.screen, clock: second.clock)
        #expect(third.chosen == .scratch)
        third.clock.advance(by: Motion.Sample.arrival)
        #expect(third.screen.demo.file == 1)
        #expect(third.screen.demo.scratch.remaining == remaining)
        third.clock.advance(by: 20)
        #expect(third.screen.demo.scratch.remaining == 0)
        third.lifetime.cancel()
        #expect(!third.clock.hasPendingWork)
    }

    @Test(.scopedAppConfig) func theToolsKeycapNamesOnlyTheActionOnScreen() {
        let settings = KeyChord(command: true, option: true, key: "s")
        let scratch = KeyChord(command: true, shift: true, key: "j")
        var config = GeneralConfig.builtIn
        config.keymap = [settings: .command(.openSettings), scratch: .toggleFloat(ToolFloat.scratch.id)]
        AppConfig.state.general = config
        #expect(ToolsDemo.Choice.lazygit.shortcut == settings.displayGlyph)
        #expect(ToolsDemo.Choice.scratch.shortcut == scratch.displayGlyph)
        #expect(ToolsDemo.Choice.dock.shortcut.isEmpty)
        config.keymap[settings] = nil
        AppConfig.state.general = config
        #expect(ToolsDemo.Choice.lazygit.shortcut.isEmpty)
        #expect(ToolsDemo.Choice.scratch.shortcut == scratch.displayGlyph)
        config.keymap = [settings: .command(.openSettings)]
        AppConfig.state.general = config
        #expect(ToolsDemo.Choice.scratch.shortcut.isEmpty)
        #expect(ToolsDemo.Choice.dock.shortcut.isEmpty)
        #expect(ToolsDemo.Choice.lazygit.shortcut == settings.displayGlyph)
    }

    @Test(.scopedAppConfig) func theScratchKeycapFollowsTheKeymapAndFallsBackToTheToolbar() {
        let chord = KeyChord(command: true, shift: true, key: "j")
        var config = GeneralConfig.builtIn
        config.keymap = [chord: .toggleFloat(ToolFloat.scratch.id)]
        AppConfig.state.general = config
        #expect(ToolsDemo.Choice.scratch.shortcut == chord.displayGlyph)
        #expect(!ToolsDemo.Choice.scratch.explanation.contains(chord.displayGlyph))
        #expect(ToolsDemo.Choice.dock.shortcut.isEmpty)
        config.keymap = [:]
        AppConfig.state.general = config
        #expect(ToolsDemo.Choice.scratch.shortcut.isEmpty)
        #expect(ToolsDemo.Choice.scratch.explanation.contains("toolbar"))
    }

    @Test func aToolOpenOverDockedScratchIsThereOnTheNextVisit() throws {
        let first = try Mounted()
        try first.choose(.dock)
        try first.choose(.lazygit)
        first.lifetime.cancel()
        let second = try Mounted(first.screen, clock: first.clock)
        second.clock.advance(by: Motion.Sample.arrival)
        #expect(second.lazygit.superview != nil)
        #expect(second.lazygitButton.accessibilityValue() as? String == "Open")
        #expect(second.scratchButton.accessibilityValue() as? String == "Docked")
        second.lifetime.cancel()
    }

    @Test func turningOnReduceMotionOpensTheToolAtOnce() throws {
        let mounted = try Mounted()
        Motion.isReduceMotionEnabled = { true }
        NotificationCenter.default.post(name: .configDidChange, object: nil)
        #expect(mounted.lazygitButton.isActive)
        #expect(mounted.screen.demo.files.count == 3)
        #expect(!mounted.clock.hasPendingWork)
        mounted.lifetime.cancel()
    }

    @Test(ReducedMotion(enabled: true)) func reducedMotionShowsEverythingFinished() throws {
        let mounted = try Mounted()
        #expect(mounted.lazygitButton.isActive)
        #expect(mounted.screen.demo.files.count == 3)
        try mounted.choose(.dock)
        #expect(mounted.screen.demo.scratch.remaining == 0)
        #expect(!mounted.clock.hasPendingWork)
        mounted.lifetime.cancel()
    }
}

@Suite(.leakChecked)
struct ToolsLayoutTests {
    @Test(arguments: [(112, 23), (76, 15), (75, 23), (44, 16), (30, 8), (200, 60)])
    func lazygitsPanelsFillTheScreenOnce(columns: Int, rows: Int) {
        let grid = LazygitGrid(columns: columns, rows: rows)
        var covered = [Int](repeating: 0, count: columns * rows)
        for (_, cells) in grid.panels {
            for row in cells.row..<cells.row + cells.rows {
                for column in cells.column..<cells.column + cells.columns { covered[row * columns + column] += 1 }
            }
        }
        if let hints = grid.hintRow { for column in 0..<columns { covered[hints * columns + column] += 1 } }
        #expect(covered.allSatisfy { $0 == 1 })
        #expect((grid.cells(.files)?.textRows ?? 0) >= 5)
        #expect(grid.cells(.diff) != nil || rows < 10)
    }

    @Test func everyHunkCountsItsLines() throws {
        for change in SampleChange.examples {
            let hunk = try #require(change.patch.first)
            let numbers = hunk.split { !$0.isNumber && $0 != "," }.prefix(2).map { $0.split(separator: ",").last }
            let body = change.patch.dropFirst()
            #expect(numbers.first.flatMap { $0 }.flatMap { Int($0) } == body.filter { !$0.hasPrefix("+") }.count)
            #expect(numbers.last.flatMap { $0 }.flatMap { Int($0) } == body.filter { !$0.hasPrefix("-") }.count)
        }
    }

    @Test func aShortPanelShowsTheChangesBeforeGitsHeader() {
        let change = SampleChange.examples[0]
        #expect(change.diff(rows: 30).count == change.header.count + change.patch.count)
        #expect(change.diff(rows: 9).first?.first?.text == change.patch[0])
        #expect(change.diff(rows: 3).count == 3)
    }

    @Test func aNarrowScreenDropsWholeKeyHints() {
        #expect(LazygitView.hintText(columns: 44) == " Stage: <space> | Commit: c | Discard: d")
        #expect(LazygitView.hintText(columns: 112).hasSuffix("Keybindings: ?"))
    }

    @Test(arguments: [NSSize(width: 1024, height: 538), NSSize(width: 417, height: 429)])
    func aPaneFromTheEdgeTravelsAsFarAsTheConversationGivesWay(size: NSSize) {
        let bounds = NSRect(origin: .zero, size: size)
        let halves = ToolsPanes.split(bounds, gap: 8)
        let entrance = ToolsPanes.entrance(of: halves.docked, in: bounds, gap: 8)
        #expect(entrance.size == halves.docked.size)
        #expect(!entrance.intersects(bounds))
        #expect(entrance.minX - halves.docked.minX == bounds.maxX - halves.main.maxX)
        #expect(entrance.minY - halves.docked.minY == bounds.maxY - halves.main.maxY)
    }

    @Test func dockedPanesStackOnceTheyWouldBeTooNarrow() {
        let wide = ToolsPanes.split(NSRect(x: 0, y: 0, width: 1024, height: 538), gap: 8)
        #expect(wide.main == NSRect(x: 0, y: 0, width: 508, height: 538))
        #expect(wide.docked == NSRect(x: 516, y: 0, width: 508, height: 538))
        let narrow = ToolsPanes.split(NSRect(x: 0, y: 0, width: 416, height: 428), gap: 8)
        #expect(narrow.main == NSRect(x: 0, y: 0, width: 416, height: 210))
        #expect(narrow.docked == NSRect(x: 0, y: 218, width: 416, height: 210))
    }
}
