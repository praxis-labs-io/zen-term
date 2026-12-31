import ControlProtocol
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
struct ControlShortcutTests {
    @Test func readsTheCurrentKeymapOnEveryRequestWithoutRunningTheAction() throws {
        var keymap = KeymapDefaults.map
        let responder = ControlResponder(
            windows: {
                Issue.record("lookup asked for windows")
                return []
            },
            keyWindow: {
                Issue.record("lookup asked for the key window")
                return nil
            },
            runAction: { _ in Issue.record("lookup ran the action") },
            shortcutKeymap: { keymap })
        let request = ControlRequest(id: 1, cmd: .shortcut, args: ControlArgs(name: "toggle_repo_picker"))
        #expect(
            try result(from: responder, request)?.get() as? ShortcutResult
                == ShortcutResult(name: "toggle_workspace_picker", shortcut: "⌘P"))

        keymap = assembled([.bind(Chord(command: true, key: "g"), .command(.toggleWorkspacePicker))])
        #expect(
            try result(from: responder, request)?.get() as? ShortcutResult
                == ShortcutResult(name: "toggle_workspace_picker", shortcut: "⌘G"))

        keymap = assembled([.unbind(.command(.toggleWorkspacePicker))])
        #expect(
            try result(from: responder, request)?.get() as? ShortcutResult
                == ShortcutResult(name: "toggle_workspace_picker", shortcut: nil))
    }

    @Test func unknownAndMissingNamesAreNotUnboundShortcuts() {
        let responder = ControlResponder(windows: { [] }, keyWindow: { nil })
        let invalid: [(String?, ControlErrorCode)] = [
            (nil, .badRequest), ("Open Workspace Picker", .notFound), ("select_tab:99", .notFound),
        ]
        for (name, code) in invalid {
            let request = ControlRequest(id: 1, cmd: .shortcut, args: ControlArgs(name: name))
            guard case .failure(let error)? = result(from: responder, request) else {
                Issue.record("expected an error for \(name ?? "no action")")
                continue
            }
            #expect(error.code == code)
        }
    }

    private func result(from responder: ControlResponder, _ request: ControlRequest) -> ControlReply? {
        var result: ControlReply?
        responder.respond(to: request) { result = $0 }
        return result
    }

    private func assembled(_ bindings: [KeybindParser.Line]) -> [Chord: KeyAction] {
        KeymapAssembler.assemble(
            floats: [], keybinds: bindings, canType: { _ in true }, protected: { [] }, menuOwner: { _ in nil }
        ).map
    }
}
