import Foundation

/// How a link reads where the person checks it before opening it.
public enum TerminalLinkText {
    /// `link` with each control, zero-width and direction-changing character written as `\u{XXXX}`, so the text
    /// shows on one line, in its real order, with nothing hidden.
    public static func revealed(_ link: String) -> String {
        var shown = ""
        for scalar in link.unicodeScalars {
            if isHidden(scalar) {
                shown += "\\u{\(String(scalar.value, radix: 16, uppercase: true))}"
            } else {
                shown.unicodeScalars.append(scalar)
            }
        }
        return shown
    }

    static func hasHiddenCharacters(_ link: String) -> Bool {
        link.unicodeScalars.contains(where: isHidden)
    }

    // C0 and C1 controls, bidi marks, overrides and isolates, zero-width characters, line separators, BOM.
    private static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x00...0x1F, 0x7F...0x9F, 0x061C, 0x200B...0x200F, 0x2028...0x202E, 0x2060...0x2069, 0xFEFF: true
        default: false
        }
    }
}
