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

    /// Whether `link` holds a character that `revealed` writes out.
    public static func hasHiddenCharacters(_ link: String) -> Bool {
        link.unicodeScalars.contains(where: isHidden)
    }

    // Controls, format characters (bidi marks, zero-width joiners, soft hyphen), line and paragraph separators, and
    // what Unicode says a renderer may draw as nothing: variation selectors, tag characters, Hangul fillers.
    private static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator: true
        default: scalar.properties.isDefaultIgnorableCodePoint
        }
    }
}
