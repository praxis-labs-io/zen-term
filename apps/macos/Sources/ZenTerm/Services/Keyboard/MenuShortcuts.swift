import AppKit
import ZenTermCore

// `KeyInterceptor` resolves a chord before any menu key equivalent, so a keymap entry on a menu chord kills the item.
enum MenuShortcuts {
    @MainActor
    static func protected() -> Set<KeyChord> {
        guard let menu = mainMenu else { return [] }
        var chords: Set<KeyChord> = []
        collect(from: menu, into: &chords)
        return chords
    }

    @MainActor
    static func owner(of chord: KeyChord) -> String? {
        guard let menu = mainMenu else { return nil }
        var owners: [KeyChord: String] = [:]
        collectOwners(from: menu, into: &owners)
        return owners[chord]
    }

    @MainActor
    static func chord(running action: Selector) -> KeyChord? {
        mainMenu.flatMap { item(running: action, in: $0) }.flatMap(chord(for:))
    }

    private static func item(running action: Selector, in menu: NSMenu) -> NSMenuItem? {
        for item in menu.items {
            if item.action == action { return item }
            if let found = item.submenu.flatMap({ self.item(running: action, in: $0) }) { return found }
        }
        return nil
    }

    // `NSApp` is nil in a test process that never made an application, and unwrapping it crashes the suite.
    private static var mainMenu: NSMenu? {
        guard let app = NSApp else { return nil }
        return app.mainMenu
    }

    private static func collect(from menu: NSMenu, into chords: inout Set<KeyChord>) {
        for item in menu.items {
            if let chord = self.chord(for: item) { chords.insert(chord) }
            if let submenu = item.submenu { collect(from: submenu, into: &chords) }
        }
    }

    private static func collectOwners(from menu: NSMenu, into owners: inout [KeyChord: String]) {
        for item in menu.items {
            if let chord = self.chord(for: item), owners[chord] == nil { owners[chord] = item.title }
            if let submenu = item.submenu { collectOwners(from: submenu, into: &owners) }
        }
    }

    // An uppercase key equivalent carries Shift on its own, the way AppKit draws and matches it.
    static func chord(for item: NSMenuItem) -> KeyChord? {
        let key = item.keyEquivalent
        guard key.count == 1 else { return nil }
        let mask = item.keyEquivalentModifierMask
        let shift = mask.contains(.shift) || key != key.lowercased()
        guard mask.contains(.command) || shift || mask.contains(.option) || mask.contains(.control)
        else { return nil }
        return KeyChord(
            command: mask.contains(.command), shift: shift,
            option: mask.contains(.option), control: mask.contains(.control), key: key)
    }
}
