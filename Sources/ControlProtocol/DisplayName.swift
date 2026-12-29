#if canImport(ZenTermCore)
    internal import ZenTermCore
#endif

/// How a tab's, workspace's, pane's or page's name reads wherever ZenTerm stores or shows it.
public enum DisplayName {
    /// `text` with each run of line breaks and other control characters as one space, and every other character kept.
    public static func singleLine(_ text: String) -> String {
        #if canImport(ZenTermCore)
            displayNameSingleLine(text: text)
        #else
            var shown = String.UnicodeScalarView()
            var endsInBreak = false
            for scalar in text.unicodeScalars {
                let isBreak = breaks.contains(scalar.properties.generalCategory)
                if !isBreak { shown.append(scalar) } else if !endsInBreak { shown.append(" ") }
                endsInBreak = isBreak
            }
            return String(shown)
        #endif
    }

    #if !canImport(ZenTermCore)
        // `CharacterSet.controlCharacters` also holds the joiner inside an emoji such as 👩‍💻, which a name keeps.
        private static let breaks: Set<Unicode.GeneralCategory> = [.control, .lineSeparator, .paragraphSeparator]
    #endif

    /// `singleLine`, nil when nothing but whitespace is left.
    public static func shown(_ text: String?) -> String? {
        #if canImport(ZenTermCore)
            displayNameShown(text: text)
        #else
            text.map(singleLine).flatMap { $0.allSatisfy(\.isWhitespace) ? nil : $0 }
        #endif
    }
}
