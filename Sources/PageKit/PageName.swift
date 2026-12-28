/// How a page's name reads wherever ZenTerm shows it.
public enum PageName {
    /// `text` with each run of line breaks and other control characters as one space, and every other character kept.
    public static func singleLine(_ text: String) -> String {
        var shown = String.UnicodeScalarView()
        var endsInBreak = false
        for scalar in text.unicodeScalars {
            let isBreak = breaks.contains(scalar.properties.generalCategory)
            if !isBreak { shown.append(scalar) } else if !endsInBreak { shown.append(" ") }
            endsInBreak = isBreak
        }
        return String(shown)
    }

    // `CharacterSet.controlCharacters` also holds the joiner inside an emoji such as 👩‍💻, which a title keeps.
    private static let breaks: Set<Unicode.GeneralCategory> = [.control, .lineSeparator, .paragraphSeparator]

    static func shown(_ text: String?) -> String? {
        text.map(singleLine).flatMap { $0.allSatisfy(\.isWhitespace) ? nil : $0 }
    }
}
