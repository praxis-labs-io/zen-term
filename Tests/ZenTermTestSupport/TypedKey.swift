import AppKit
import XCTest

// A key a person types, with the flags AppKit sets on its `keyDown`.
public enum TypedKey {
    case character(String)
    case returnKey, space, escape, tab, arrowUp, arrowDown, arrowLeft, arrowRight, controlU, controlS, backspace,
        optionBackspace, commandDown, commandUp
    case chord(String, NSEvent.ModifierFlags, keyCode: UInt16)

    public func event(in window: NSWindow) throws -> NSEvent { try event(windowNumber: window.windowNumber) }

    public func event(windowNumber: Int = 0) throws -> NSEvent {
        if let (flags, keyCode) = modifierChange {
            return try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0,
                    windowNumber: windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                    isARepeat: false, keyCode: keyCode))
        }
        let (characters, bare, flags, keyCode): (String, String, NSEvent.ModifierFlags, UInt16) =
            switch self {
            case .character(let typed): (typed, typed, [], 12)
            case .returnKey: ("\r", "\r", [], 36)
            case .space: (" ", " ", [], 49)
            case .escape: ("\u{1b}", "\u{1b}", [], 53)
            case .tab: ("\t", "\t", [], 48)
            case .arrowUp: ("\u{F700}", "\u{F700}", [.function, .numericPad], 126)
            case .arrowDown: ("\u{F701}", "\u{F701}", [.function, .numericPad], 125)
            case .arrowLeft: ("\u{F702}", "\u{F702}", [.function, .numericPad], 123)
            case .arrowRight: ("\u{F703}", "\u{F703}", [.function, .numericPad], 124)
            case .controlU: ("\u{15}", "u", .control, 32)
            case .controlS: ("\u{13}", "s", .control, 1)
            case .backspace: ("\u{7f}", "\u{7f}", [], 51)
            case .optionBackspace: ("\u{7f}", "\u{7f}", .option, 51)
            case .chord(let characters, let flags, let keyCode): (characters, characters, flags, keyCode)
            case .commandDown, .commandUp: preconditionFailure("a modifier key is a flagsChanged event")
            }
        return try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: bare, isARepeat: false, keyCode: keyCode))
    }

    // AppKit sends a modifier key as `flagsChanged`, and a press carries the side's device bit.
    private var modifierChange: (NSEvent.ModifierFlags, keyCode: UInt16)? {
        switch self {
        case .commandDown:
            (NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.command.rawValue | UInt(NX_DEVICELCMDKEYMASK)), 0x37)
        case .commandUp: ([], 0x37)
        default: nil
        }
    }
}
