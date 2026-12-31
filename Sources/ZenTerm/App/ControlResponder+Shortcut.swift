import ControlProtocol
import ZenTermCore

extension ControlResponder {
    func lookupShortcut(_ request: ControlRequest) -> ControlReply {
        guard let name = request.args.name, !name.isEmpty else {
            return .failure(ControlError(.badRequest, "shortcut needs the name of a keymap action."))
        }
        guard let action = commandAction(token: name),
            commandActions(floatIds: ToolFloatCatalog.all.map(\.id)).contains(action)
        else {
            return .failure(ControlError(.notFound, "There is no action named \(name)."))
        }
        let chord = Chord.displayed(action, in: shortcutKeymap())
        return .success(ShortcutResult(name: action.token(), shortcut: chord?.displayGlyph))
    }
}
