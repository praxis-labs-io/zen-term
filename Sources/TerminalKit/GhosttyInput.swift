internal import GhosttyKit

// The libghostty calls that can write a person's input to a surface's program. Each marks the surface first.
enum GhosttyInput {
    private static let actionsThatWriteNothing = [
        "set_font_size:", "search:", "navigate_search:", "end_search", "scroll_", "jump_to_prompt:", "select_all",
        "write_screen_file:copy", "write_screen_file:open",
    ]

    @discardableResult
    static func key(_ surface: ghostty_surface_t, _ key: ghostty_input_key_s) -> Bool {
        mark(surface)
        return ghostty_surface_key(surface, key)
    }

    // A modifier alone types nothing, and every surface is told when one moves anywhere in the app.
    @discardableResult
    static func modifierKey(_ surface: ghostty_surface_t, _ key: ghostty_input_key_s) -> Bool {
        ghostty_surface_key(surface, key)
    }

    static func text(_ surface: ghostty_surface_t, _ text: UnsafePointer<CChar>, _ byteCount: UInt) {
        mark(surface)
        ghostty_surface_text(surface, text, byteCount)
    }

    @discardableResult
    static func mouseButton(
        _ surface: ghostty_surface_t, _ state: ghostty_input_mouse_state_e, _ button: ghostty_input_mouse_button_e,
        _ mods: ghostty_input_mods_e
    ) -> Bool {
        mark(surface)
        return ghostty_surface_mouse_button(surface, state, button, mods)
    }

    static func completeClipboardRequest(
        _ surface: ghostty_surface_t, _ complete: UnsafePointer<ghostty_clipboard_complete_s>,
        _ state: UnsafeMutableRawPointer?
    ) {
        mark(surface)
        ghostty_surface_complete_clipboard_request(surface, complete, state)
    }

    static func bindingAction(_ surface: ghostty_surface_t, _ action: String) -> Bool {
        if !actionsThatWriteNothing.contains(where: action.hasPrefix) { mark(surface) }
        return action.withCString { ghostty_surface_binding_action(surface, $0, UInt(action.utf8.count)) }
    }

    private static func mark(_ surface: ghostty_surface_t) {
        guard let userdata = ghostty_surface_userdata(surface) else { return }
        Unmanaged<GhosttySurface>.fromOpaque(userdata).takeUnretainedValue().tookInput = true
    }
}
