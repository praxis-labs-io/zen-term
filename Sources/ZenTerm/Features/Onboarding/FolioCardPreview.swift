import AppKit
import PageKit

// The drawer renders the same Juniper card as the Folio app and artboards.
final class FolioCardPreview: NSView {
    private var load: Task<Void, Never>?
    private var surface: PageSurface?

    init() {
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Folio Studio card: 66% of monthly budget spent")
        load = Task { [weak self] in
            guard let data = await FolioDocument.card.data(), !Task.isCancelled, let self else { return }
            let page = PageSurface(
                example: data, theme: PageTheme.variables(),
                onFocusChange: { _ in })
            surface = page
            page.setExampleBackground(.clear)
            page.view.setAccessibilityHidden(true)
            page.view.frame = bounds
            page.view.autoresizingMask = [.width, .height]
            addSubview(page.view)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func stop() {
        load?.cancel()
        surface?.end()
        surface = nil
    }
}
