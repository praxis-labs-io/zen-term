internal import ZenTermCore

/// How a tab's, workspace's, pane's or page's name reads wherever ZenTerm stores or shows it.
public enum DisplayName {
    /// `text` with each run of line breaks and other control characters as one space, and every other character kept.
    public static func singleLine(_ text: String) -> String {
        displayNameSingleLine(text: text)
    }

    /// `singleLine`, nil when nothing but whitespace is left.
    public static func shown(_ text: String?) -> String? {
        displayNameShown(text: text)
    }
}
