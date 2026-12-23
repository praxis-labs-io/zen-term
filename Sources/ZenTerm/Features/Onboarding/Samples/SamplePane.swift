import AppKit

// A real pane around content an example supplies: a transcript, or a page.
enum SamplePane {
    static func make(
        _ header: PaneHeader.Content, content: NSView, controls: [PaneHeader.Control] = [], isFocused: Bool = false,
        onControl: @escaping (PaneHeader.Control) -> Void = { _ in }
    ) -> PanelHostView {
        let pane = PanelHostView(
            content: content, header: PaneHeader(content: header, controls: controls, onControl: onControl),
            fillsContent: true, onFocusRequest: {})
        pane.isFocused = isFocused
        return pane
    }
}
