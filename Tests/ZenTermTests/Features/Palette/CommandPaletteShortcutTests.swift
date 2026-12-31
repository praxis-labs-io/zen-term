import AppKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked, .reducedMotion, .scopedAppConfig)
struct CommandPaletteShortcutTests {
    private nonisolated static let chord = KeyChord(command: true, shift: true, option: true, control: true, key: "y")
    private static let chordKey = TypedKey.chord("y", [.command, .shift, .option, .control], keyCode: 16)

    private final class Palette {
        let capturer = FakeKeybindCapturer()
        var commands: [PaletteCommand]
        private(set) var saved: [ShortcutWriter.Edit] = []
        private(set) var dismissals = 0
        private(set) var toasts: [ToastContent] = []
        private var answers: [ShortcutWriter.Completion] = []
        private(set) lazy var overlay = CommandPaletteOverlay(
            commands: { [weak self] in self?.commands ?? [] }, capturer: capturer,
            saveShortcut: { [weak self] edit, _, completion in
                self?.saved.append(edit)
                self?.answers.append(completion)
            },
            onRun: { _ in }, onShortcutFailed: { [weak self] in self?.toasts.append($0) },
            onDismiss: { [weak self] in self?.dismissals += 1 })

        init(
            _ chords: [KeyAction] = [
                .command(.newTab), .command(.renameTab), .command(.closeTab), .command(.closePane),
            ]
        ) {
            commands = chords.map { CommandCatalog.spec(for: $0) }
            overlay.translatesAutoresizingMaskIntoConstraints = true
            overlay.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        }

        var field: NSTextField? { Palette.field(in: overlay, for: overlay) }
        var selectedTitle: String? {
            guard overlay.rowViews.indices.contains(overlay.selected) else { return nil }
            return (overlay.rowViews[overlay.selected] as? SelectableRowView)?.title
        }
        var bubble: KeybindHintBubble? { overlay.subviews.compactMap { $0 as? KeybindHintBubble }.first }

        func select(_ title: String) {
            let index = overlay.rowViews.firstIndex { ($0 as? SelectableRowView)?.title == title }
            overlay.reselect(byIdentity: index.flatMap { overlay.rowIdentity(at: $0) }, near: 0)
        }

        func type(_ query: String) {
            field?.stringValue = query
            overlay.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        }

        func record(_ title: String) throws {
            select(title)
            let items = overlay.menuGroups(at: overlay.selected).joined()
            try #require(items.first { $0.title == "Change Shortcut…" }).run()
        }

        func answer(_ result: Result<ShortcutWriter.Displacement?, ShortcutWriter.Failure>) {
            answers.removeFirst()(result)
        }

        func rebind(_ chord: KeyAction, to shortcut: String) {
            commands = commands.map { command in
                guard command.chord == chord else { return command }
                return PaletteCommand(
                    title: command.title, shortcut: shortcut, category: command.category, chord: chord)
            }
        }

        private static func field(in view: NSView, for delegate: PaletteOverlay) -> NSTextField? {
            for subview in view.subviews {
                if let field = subview as? NSTextField, field.delegate === delegate { return field }
                if let field = field(in: subview, for: delegate) { return field }
            }
            return nil
        }
    }

    private let probe = ToolFloat(
        id: "probe", order: 1, title: "Probe", icon: "hammer", command: "true", dir: nil,
        widthFraction: 0.6, heightFraction: 0.6, requiresGitRepo: false, persist: .window,
        toggle: KeyChord(command: true, control: true, key: "p"))

    private func items(_ command: PaletteCommand, capturer: KeybindCapturing?) -> [String] {
        let overlay = CommandPaletteOverlay(
            commands: { [command] }, capturer: capturer, onRun: { _ in }, onDismiss: {})
        return overlay.menuGroups(at: overlay.selected).joined().map(\.title)
    }

    @Test func everyCommandWithAnAction_offersChangeShortcut_andNothingElseDoes() {
        var config = GeneralConfig.builtIn
        config.floats = [probe]
        GeneralConfig.setCurrentForTesting(config)
        let capturer = FakeKeybindCapturer()
        let editable: [KeyAction] = [
            .command(.renameTab), .command(.reloadConfig), .command(.increaseFontSize), .command(.decreaseFontSize),
            .command(.resetFontSize), .command(.checkForUpdates),
            .command(.reportIssue), .command(.clearPageHistory), .toggleFloat(ToolFloat.scratch.id),
        ]
        for chord in editable {
            let command = CommandCatalog.spec(for: chord)
            #expect(items(command, capturer: capturer) == ["Run", "Favorite", "Change Shortcut…"], "\(command.title)")
            #expect(items(command, capturer: nil) == ["Run", "Favorite"], "\(command.title)")
        }
        #expect(
            items(CommandCatalog.spec(for: .toggleFloat("probe")), capturer: capturer)
                == ["Run", "Favorite", "Change Shortcut…", "Edit Tool Float…"])
        let runOnly = [
            PaletteCommand(title: "Add Machine…", shortcut: "", category: .app, action: .addMachine),
            PaletteCommand(
                title: "Open linear.app", shortcut: "", category: .panes,
                action: .openPage(address: "linear.app", placement: .newTab)),
        ]
        for command in runOnly { #expect(items(command, capturer: capturer) == ["Run"], "\(command.title)") }
    }

    @Test(arguments: ["", "tab"])
    func aReloadThatChangesAShortcut_keepsItsCommandSelected(_ query: String) {
        let palette = Palette()
        palette.type(query)
        palette.select("Rename Tab")

        palette.rebind(.command(.renameTab), to: "⌘Y")
        palette.overlay.reapplyKeymap()

        #expect(palette.selectedTitle == "Rename Tab")
        #expect(palette.field?.stringValue == query)
    }

    @Test func aReload_keepsATypedAddresssRows_andTheSelectedOne() async {
        let palette = Palette()
        palette.type("linear.app")
        await palette.overlay.pageLookup?.value
        #expect(palette.selectedTitle == "Open linear.app in New Tab")
        palette.select("Open linear.app in New Pane Right")

        palette.overlay.reapplyKeymap()

        #expect(palette.selectedTitle == "Open linear.app in New Pane Right")
    }

    @Test func aSavedShortcut_staysOnItsRow_throughTheReload() throws {
        let palette = Palette()
        palette.type("tab")
        try palette.record("Rename Tab")
        palette.capturer.feed(try Self.chordKey.event())
        #expect(palette.saved == [.bind(Self.chord)])

        palette.rebind(.command(.renameTab), to: Self.chord.displayGlyph)
        palette.overlay.reapplyKeymap()
        palette.answer(.success(nil))

        #expect(palette.selectedTitle == "Rename Tab")
        #expect(palette.bubble != nil)
        #expect(!palette.capturer.isArmed)
        palette.type("tabs")
        #expect(palette.bubble == nil, "typing closes the note and filters")
    }

    @Test func aReload_whileRecording_keepsACommandThatLooksLikeAnother() throws {
        let palette = Palette()
        palette.commands = [KeyAction.command(.renameTab), .command(.closeTab)].map {
            PaletteCommand(title: "Twin", shortcut: "", category: .tabs, chord: $0)
        }
        palette.overlay.refreshCommands()
        let field = try #require(palette.field)
        let down = #selector(NSResponder.moveDown(_:))
        #expect(palette.overlay.control(field, textView: NSTextView(), doCommandBy: down))
        let second = palette.overlay.selected
        let items = palette.overlay.menuGroups(at: second).joined()
        try #require(items.first { $0.title == "Change Shortcut…" }).run()

        palette.overlay.reapplyKeymap()

        #expect(second == 2)
        #expect(palette.overlay.selected == second)
        #expect(palette.capturer.isArmed)
    }

    @Test func aCommandThatLeavesTheList_endsItsRecording() throws {
        let palette = Palette()
        try palette.record("Rename Tab")
        palette.commands.removeAll { $0.chord == .command(.renameTab) }

        palette.overlay.refreshCommands()

        #expect(!palette.capturer.isArmed)
        #expect(palette.bubble == nil)
    }

    @Test func pointingAtARow_whileRecording_keepsTheSelection() throws {
        let palette = Palette()
        try palette.record("Rename Tab")
        (palette.overlay.rowViews.last as? SelectableRowView)?.onPointerEnter?()
        #expect(palette.selectedTitle == "Rename Tab")

        palette.capturer.feed(try TypedKey.escape.event())
        (palette.overlay.rowViews.last as? SelectableRowView)?.onPointerEnter?()
        #expect(palette.selectedTitle == "Close Pane")
    }

    @Test func escape_closesTheRecorder_thenThePalette() throws {
        let palette = Palette()
        try palette.record("Rename Tab")
        palette.capturer.feed(try TypedKey.escape.event())
        #expect(palette.bubble == nil)
        #expect(palette.dismissals == 0)

        palette.overlay.cancel()
        #expect(palette.dismissals == 1)
    }

    @Test func escape_duringTheSavedNote_closesOnlyTheNote() throws {
        let palette = Palette()
        try palette.record("Rename Tab")
        palette.capturer.feed(try Self.chordKey.event())
        palette.answer(.success(nil))

        let field = try #require(palette.field)
        let escape = #selector(NSResponder.cancelOperation(_:))
        let claimed = palette.overlay.control(field, textView: NSTextView(), doCommandBy: escape)

        #expect(claimed, "an unclaimed Escape reaches the palette, which closes")
        #expect(palette.bubble == nil)
        #expect(palette.dismissals == 0)
        #expect(!palette.overlay.control(field, textView: NSTextView(), doCommandBy: escape))
    }

    @Test func aFailureAfterTheRecorderClosed_isAToast() throws {
        let palette = Palette()
        try palette.record("Rename Tab")
        palette.capturer.feed(try Self.chordKey.event())
        palette.overlay.cancel()
        palette.answer(.failure(.init(message: "Couldn't write config: disk full")))

        #expect(palette.toasts.map(\.message) == ["Couldn't write config: disk full"])
        #expect(!palette.capturer.isArmed)
    }

    private enum Departure: CaseIterable { case animateOut, removal, teardown }

    @Test(arguments: Departure.allCases)
    private func aPaletteThatGoesAway_givesTheKeyboardBack(_ departure: Departure) throws {
        let palette = Palette()
        let host = NSView(frame: palette.overlay.frame)
        host.addSubview(palette.overlay)
        try palette.record("Rename Tab")
        #expect(palette.capturer.isArmed)

        switch departure {
        case .animateOut: palette.overlay.animateOut {}
        case .removal: palette.overlay.removeFromSuperview()
        case .teardown: palette.overlay.windowWillTearDown()
        }

        #expect(!palette.capturer.isArmed, "an armed capturer swallows every key in every window")
    }
}
