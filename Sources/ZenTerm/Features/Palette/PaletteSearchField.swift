import AppKit

// The field brings its own field editor, the one place an edit can be refused before any text changes.
final class PaletteSearchField: NSTextField {
    var ignoresSpaces: () -> Bool = { false }

    override class var cellClass: AnyClass? {
        get { Cell.self }
        set {}
    }

    private final class Cell: NSTextFieldCell {
        private lazy var editor: Editor = {
            let editor = Editor()
            editor.isFieldEditor = true
            return editor
        }()

        override func fieldEditor(for controlView: NSView) -> NSTextView? {
            editor.ignoresSpaces = (controlView as? PaletteSearchField)?.ignoresSpaces ?? { false }
            return editor
        }
    }

    private final class Editor: ChromeTextView {
        var ignoresSpaces: () -> Bool = { false }

        // Marked text belongs to the input method until it commits.
        override func shouldChangeText(inRanges ranges: [NSValue], replacementStrings: [String]?) -> Bool {
            guard !hasMarkedText(), ranges.count == 1, let replacement = replacementStrings?.first else {
                return super.shouldChangeText(inRanges: ranges, replacementStrings: replacementStrings)
            }
            let edit = SearchFieldEdit.deciding(
                replacement, over: ranges[0].rangeValue, of: string, ignoresSpaces: ignoresSpaces())
            switch edit {
            case .asProposed:
                return super.shouldChangeText(inRanges: ranges, replacementStrings: replacementStrings)
            case .ignored:
                return false
            case .replaced(let range, let text):
                insertText(text, replacementRange: range)
                return false
            }
        }
    }
}
