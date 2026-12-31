import AppKit

// What the sidebar's agent marks mean, each after the mark itself.
final class AgentStateKey: NSStackView, ThemeReapplying {
    private var words: [NSTextField] = []

    init() {
        super.init(frame: .zero)
        let states: [(AttentionTone, String)] = [(.working, "Working"), (.done, "Done"), (.blocked, "Needs you")]
        let marks = states.map { state, meaning in
            let glyph = AgentStateGlyph(centersMarks: true)
            glyph.show(state)
            let word = NSTextField(labelWithString: meaning)
            word.font = ChromeType.font(.small)
            words.append(word)
            let mark = NSStackView(views: [glyph, word])
            mark.spacing = ChromeMetrics.Spacing.s6
            mark.setHuggingPriority(.required, for: .horizontal)
            return mark
        }
        setViews([SectionCaption("In the sidebar")] + marks, in: .leading)
        spacing = ChromeMetrics.Spacing.s20
        let inset = ChromeMetrics.Spacing.controlInset
        edgeInsets = NSEdgeInsets(top: 0, left: inset, bottom: 0, right: inset)
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func reapplyTheme() {
        for word in words { word.textColor = Theme.current.chrome.ink(.subtle) }
    }
}
