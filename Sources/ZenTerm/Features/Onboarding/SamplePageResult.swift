import AppKit
import PageKit

final class SamplePageResult: NSView, ThemeReapplying {
    private var load: Task<Void, Never>?
    private(set) var surface: PageSurface?
    var selected = false
    var onFocusChange: ((Bool) -> Void)?
    var onResize: ((NSSize) -> Void)?

    init(file: String) {
        super.init(frame: .zero)
        setAccessibilityLabel(file)
        load = Task { [weak self] in
            guard let (data, markdown) = await Self.read(file), !Task.isCancelled else { return }
            guard let self else { return }
            let page = PageSurface(example: data, theme: PageTheme.variables(), markdown: markdown) { [weak self] in
                self?.focusChanged($0)
            }
            display(page)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @concurrent nonisolated static func read(_ file: String) async -> (Data, PageMarkdown?)? {
        let url = URL(filePath: "/\(file)", directoryHint: .notDirectory)
        let name = url.deletingPathExtension().lastPathComponent
        guard let body = PageTheme.resource(name, url.pathExtension, in: "page-examples") else { return nil }
        if url.pathExtension == "md" {
            guard let renderer = MarkdownPage.renderer else { return nil }
            return (Data(body.utf8), renderer)
        }
        guard let css = PageTheme.resource("example", "css", in: "page-examples") else { return nil }
        let document = "<!doctype html><meta charset=utf-8><style>\(css)</style>\(body)"
        return (Data(document.utf8), nil)
    }

    private func display(_ page: PageSurface) {
        surface = page
        reapplyTheme()
        page.view.frame = bounds
        page.view.autoresizingMask = [.width, .height]
        addSubview(page.view)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if selected, newSize.width > 0, newSize.height > 0 { onResize?(newSize) }
    }

    func end() {
        load?.cancel()
        surface?.end()
        onFocusChange = nil
        surface = nil
    }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        appearance = NSAppearance(named: chrome.background.isDark ? .darkAqua : .aqua)
        surface?.setExampleBackground(chrome.background.nsColor)
        surface?.theme = PageTheme.variables()
    }

    override var acceptsFirstResponder: Bool { selected }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        focusChanged(true)
        command("focus")
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        focusChanged(false)
        return true
    }

    override func keyDown(with event: NSEvent) {
        switch KeyboardFocus.key(for: event) {
        case .up, .left: command("previous")
        case .down, .right: command("next")
        case .activate: command("activate")
        default: super.keyDown(with: event)
        }
    }

    private func focusChanged(_ focused: Bool) {
        onFocusChange?(focused)
        if !focused { command("blur") }
    }

    private func command(_ action: String) {
        Task { [weak self] in
            guard let self, let surface else { return }
            if action == "blur", let responder = window?.firstResponder as? NSView, responder.isDescendant(of: self) {
                return
            }
            _ = try? await surface.evaluate("window.exampleKey?.('\(action)')", within: 1)
        }
    }
}
