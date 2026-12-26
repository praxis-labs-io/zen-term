import AppKit
import PageKit

final class SamplePageResult: NSView, ThemeReapplying {
    private var load: Task<Void, Never>?
    private(set) var surface: PageSurface?
    private var ready = false
    private var requested = false
    private var paint: Task<Void, Never>?
    private var firstFrame: NSImageView?
    private(set) var revealed = false
    var onInteraction: (() -> Void)?
    var onReveal: (() -> Void)?
    var selected = false {
        didSet {
            if !selected { endTransition() }
        }
    }
    var onFocusChange: ((Bool) -> Void)?
    var onResize: ((NSSize) -> Void)?

    init(file: String) {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityLabel(file)
        load = Task { [weak self] in
            guard let (data, markdown) = await Self.read(file), !Task.isCancelled else { return }
            guard let self else { return }
            let page = PageSurface(
                example: data, theme: Self.variables, markdown: markdown,
                onReady: { [weak self] in
                    self?.ready = true
                    self?.reveal()
                }, onInteraction: { [weak self] in self?.onInteraction?() },
                onFocusChange: { [weak self] in self?.focusChanged($0) })
            display(page)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @concurrent nonisolated static func read(_ file: String) async -> (Data, PageMarkdown?)? {
        if file == "folio.html" || file == "artboards.html" {
            let mode: FolioDocument = file == "folio.html" ? .app : .design
            guard let data = await mode.data() else { return nil }
            return (data, nil)
        }
        let url = URL(filePath: "/\(file)", directoryHint: .notDirectory)
        let name = url.deletingPathExtension().lastPathComponent
        guard let body = PageTheme.resource(name, url.pathExtension, in: "page-examples") else { return nil }
        if url.pathExtension == "md" {
            guard let renderer = MarkdownPage.renderer, let mermaid = await renderer.mermaid() else { return nil }
            // The isolated example has no message handler to fetch Mermaid. Supply it in the renderer's own world.
            let local = PageMarkdown(
                parser: renderer.parser, highlighter: renderer.highlighter,
                renderer: mermaid + "\n" + renderer.renderer, stylesheet: renderer.stylesheet,
                mermaid: { nil })
            return (Data(body.utf8), local)
        }
        guard let css = PageTheme.resource("example", "css", in: "page-examples") else { return nil }
        let document = "<!doctype html><meta charset=utf-8><style>\(css)</style>\(body)"
        return (Data(document.utf8), nil)
    }

    private static var variables: [String: String] {
        var values = PageTheme.variables()
        values["--allow-motion"] = Motion.isReduceMotionEnabled() ? "0" : "1"
        return values
    }

    private func display(_ page: PageSurface) {
        surface = page
        reapplyTheme()
        page.view.frame = bounds
        page.view.autoresizingMask = [.width, .height]
        page.view.setAccessibilityHidden(true)
        addSubview(page.view)
        reveal()
    }

    func progress(_ session: SampleSession) {
        guard !revealed else { return }
        requested = session.isExpanded
        reveal()
    }

    private func reveal() {
        guard ready, requested, selected, !revealed, paint == nil, !bounds.isEmpty, window != nil, let surface else {
            return
        }
        // A remote WebKit layer may not composite until its first visible frame.
        paint = Task { [weak self] in
            let shot = Motion.isReduceMotionEnabled() ? nil : await surface.drawnImage()
            guard let self, !Task.isCancelled else { return }
            paint = nil
            guard selected, !bounds.isEmpty, window != nil else { return }
            if let shot, !Motion.isReduceMotionEnabled() {
                let still = NSImageView(frame: bounds)
                still.image = NSImage(cgImage: shot.image, size: bounds.size)
                still.setAccessibilityHidden(true)
                addSubview(still)
                firstFrame = still
            }
            revealed = true
            surface.view.setAccessibilityHidden(false)
            onReveal?()
        }
    }

    func endTransition() {
        paint?.cancel()
        paint = nil
        firstFrame?.removeFromSuperview()
        firstFrame = nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        reveal()
    }

    override func layout() {
        super.layout()
        reveal()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if selected, newSize.width > 0, newSize.height > 0 {
            onResize?(newSize)
            reveal()
        }
    }

    func end() {
        load?.cancel()
        endTransition()
        onReveal = nil
        onInteraction = nil
        surface?.end()
        onFocusChange = nil
        surface = nil
    }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        appearance = NSAppearance(named: chrome.background.isDark ? .darkAqua : .aqua)
        surface?.setExampleBackground(chrome.background.nsColor)
        surface?.theme = Self.variables
    }

    override var acceptsFirstResponder: Bool { selected && revealed }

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
        case .activate: if !event.isARepeat { command("activate") }
        default: super.keyDown(with: event)
        }
    }

    private func focusChanged(_ focused: Bool) {
        onFocusChange?(focused)
        if !focused { command("blur") }
    }

    private func command(_ action: String) {
        if action != "focus" && action != "blur" { onInteraction?() }
        Task { [weak self] in
            guard let self, let surface else { return }
            if action == "blur", let responder = window?.firstResponder as? NSView, responder.isDescendant(of: self) {
                return
            }
            _ = try? await surface.evaluate("window.exampleKey?.('\(action)')", within: 1)
        }
    }
}
