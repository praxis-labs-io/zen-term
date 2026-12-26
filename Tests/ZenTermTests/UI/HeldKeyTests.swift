import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .fakeRunner)
@MainActor
final class HeldKeyTests {
    private final class Parent: NSResponder {
        var keys = 0
        override func keyDown(with event: NSEvent) { keys += 1 }
    }

    private final class Anchor: PickerAnchor {
        var onOpen: () -> Void = {}
        override func openList() { onOpen() }
    }

    private var activations = 0

    private func expectOnePerPress(
        _ view: NSView, _ key: TypedKey, sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        activations = 0
        let parent = Parent()
        view.nextResponder = parent
        for press in 1...2 {
            view.keyDown(with: try key.event())
            for _ in 0..<3 { view.keyDown(with: try key.event(isARepeat: true)) }
            #expect(activations == press, sourceLocation: sourceLocation)
        }
        #expect(parent.keys == 0, "the parent saw a repeat", sourceLocation: sourceLocation)
    }

    private let commandReturn = TypedKey.chord("\r", .command, keyCode: 36)

    @Test func aButton() throws {
        let button = AppButton(
            title: "Save", variant: .primary, keyEquivalent: "\r", keyEquivalentModifierMask: .command
        ) { [unowned self] in activations += 1 }
        button.isKeyboardFocusable = true
        try expectOnePerPress(button, .space)
        try expectOnePerPress(button, .returnKey)

        activations = 0
        for press in 1...2 {
            for isARepeat in [false, true, true] {
                #expect(button.performKeyEquivalent(with: try commandReturn.event(isARepeat: isARepeat)))
            }
            #expect(activations == press)
        }
    }

    @Test func rows() throws {
        let act: () -> Void = { [unowned self] in activations += 1 }
        let row = ListRow(ListRow.Content(title: "Row")) {}
        row.onSpace = act
        try expectOnePerPress(row, .space)

        let nav = NavRow(title: "Row") {}
        nav.onReturn = act
        try expectOnePerPress(nav, .returnKey)

        try expectOnePerPress(SidebarJumpRow(tooltip: "Row", onActivate: act), .returnKey)

        let settings = SettingsFocusRow(ListRow.Content(title: "Row"))
        settings.onChoose = act
        try expectOnePerPress(settings, .space)
    }

    @Test func fieldsAndChips() throws {
        let act: () -> Void = { [unowned self] in activations += 1 }
        let shortcut = KeybindChip()
        shortcut.onActivate = act
        try expectOnePerPress(shortcut, .space)

        let address = PaneAddressField(text: NSTextField(labelWithString: ""), font: ChromeType.font(.body))
        address.isField = true
        address.onOpenPicker = act
        try expectOnePerPress(address, .returnKey)

        let anchor = Anchor(style: .field)
        anchor.onOpen = act
        try expectOnePerPress(anchor, .space)

        let rail = DrawerRail(region: .bottom)
        rail.onOpen = act
        try expectOnePerPress(rail, .returnKey)

        let form = PopoverForm(
            header: PopoverForm.Header(symbol: "star", title: "Form", control: NSView()), status: nil, sections: [],
            checklistCaption: "", rows: [PopoverForm.ChecklistRow(title: "Row")]
        ) { [unowned self] _ in activations += 1 }
        form.highlightedRow = 0
        try expectOnePerPress(form, .space)
    }

    @Test func onboardingSamples() throws {
        let sidebar = SampleSidebar(
            [SampleSidebar.Section(title: "", rows: .plain([.workspace(id: 0, name: "alpha")]))],
            selection: 0)
        sidebar.onSelect = { [unowned self] _ in activations += 1 }
        _ = sidebar.becomeFirstResponder()
        try expectOnePerPress(sidebar, .returnKey)

        let page = SamplePageResult(file: "")
        page.onInteraction = { [unowned self] in activations += 1 }
        try expectOnePerPress(page, .space)
        page.end()
    }

    @Test func theKeyThatStartsAShortcutRecording_isNotRecorded() throws {
        for key in [TypedKey.returnKey, .space] {
            #expect(ShortcutCapture.judge(try key.event(isARepeat: true), ownAction: nil, keymap: [:]) == nil)
        }
    }
}
