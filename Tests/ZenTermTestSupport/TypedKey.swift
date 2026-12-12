import AppKit
import XCTest

// A key a person types, with the flags AppKit sets on its `keyDown` or `flagsChanged`.
public enum TypedKey {
    case character(String)
    case returnKey, space, escape, tab, arrowUp, arrowDown, arrowLeft, arrowRight, controlU, controlS, controlV,
        backspace,
        optionBackspace, commandDown, commandUp
    case chord(String, NSEvent.ModifierFlags, keyCode: UInt16)

    public func event(in window: NSWindow) throws -> NSEvent { try event(windowNumber: window.windowNumber) }

    // AppKit sends a modifier key as `flagsChanged`, and a press carries the side's device bit.
    private static let leftCommandDown = NSEvent.ModifierFlags(
        rawValue: NSEvent.ModifierFlags.command.rawValue | UInt(NX_DEVICELCMDKEYMASK))

    // The `keyUp` that ends a press of this key.
    public func release(in window: NSWindow) throws -> NSEvent {
        try event(windowNumber: window.windowNumber, releasing: true)
    }

    public func event(windowNumber: Int = 0, isARepeat: Bool = false, releasing: Bool = false) throws -> NSEvent {
        let (pressType, characters, bare, flags, keyCode):
            (NSEvent.EventType, String, String, NSEvent.ModifierFlags, UInt16) =
                switch self {
                case .character(let typed): (.keyDown, typed, typed, [], 12)
                case .returnKey: (.keyDown, "\r", "\r", [], 36)
                case .space: (.keyDown, " ", " ", [], 49)
                case .escape: (.keyDown, "\u{1b}", "\u{1b}", [], 53)
                case .tab: (.keyDown, "\t", "\t", [], 48)
                case .arrowUp: (.keyDown, "\u{F700}", "\u{F700}", [.function, .numericPad], 126)
                case .arrowDown: (.keyDown, "\u{F701}", "\u{F701}", [.function, .numericPad], 125)
                case .arrowLeft: (.keyDown, "\u{F702}", "\u{F702}", [.function, .numericPad], 123)
                case .arrowRight: (.keyDown, "\u{F703}", "\u{F703}", [.function, .numericPad], 124)
                case .controlU: (.keyDown, "\u{15}", "u", .control, 32)
                case .controlS: (.keyDown, "\u{13}", "s", .control, 1)
                case .controlV: (.keyDown, "\u{16}", "v", .control, 9)
                case .backspace: (.keyDown, "\u{7f}", "\u{7f}", [], 51)
                case .optionBackspace: (.keyDown, "\u{7f}", "\u{7f}", .option, 51)
                case .chord(let characters, let flags, let keyCode): (.keyDown, characters, characters, flags, keyCode)
                case .commandDown: (.flagsChanged, "", "", Self.leftCommandDown, 0x37)
                case .commandUp: (.flagsChanged, "", "", [], 0x37)
                }
        let type: NSEvent.EventType = releasing && pressType == .keyDown ? .keyUp : pressType
        return try XCTUnwrap(
            NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: bare, isARepeat: isARepeat, keyCode: keyCode))
    }
}
