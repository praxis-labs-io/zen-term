#if DEBUG
    import AppKit

    final class PagesStage: NSView {
        private let deck = SampleDeck()
        private let waiting = NSView()
        private let glass: SampleFrame
        private var arrivals: [NSView] = []
        private var assembling = false

        init() {
            glass = SampleFrame([deck])
            super.init(frame: .zero)
            deck.translatesAutoresizingMaskIntoConstraints = false
            addSubview(glass)
            let gutter = ChromeMetrics.windowGutter
            NSLayoutConstraint.activate([
                glass.leadingAnchor.constraint(equalTo: leadingAnchor),
                glass.trailingAnchor.constraint(equalTo: trailingAnchor),
                glass.topAnchor.constraint(equalTo: topAnchor),
                glass.bottomAnchor.constraint(equalTo: bottomAnchor),
                deck.leadingAnchor.constraint(equalTo: glass.leadingAnchor, constant: gutter),
                deck.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: -gutter),
                deck.topAnchor.constraint(equalTo: glass.topAnchor, constant: gutter),
                deck.bottomAnchor.constraint(equalTo: glass.bottomAnchor, constant: -gutter),
            ])
            NotificationCenter.default.addObserver(
                self, selector: #selector(motionChanged), name: .configDidChange, object: nil)
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(motionChanged),
                name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        // A detached, zero-size web view has no first paint to slide into view.
        func prepare(_ results: [SamplePageResult]) {
            waiting.alphaValue = 0
            waiting.setAccessibilityHidden(true)
            addSubview(waiting, positioned: .below, relativeTo: glass)
            for result in results {
                result.autoresizingMask = [.width, .height]
                waiting.addSubview(result)
                result.onResize = { [weak waiting] in waiting?.setFrameSize($0) }
            }
        }

        func show(conversation: NSView, result: NSView, from edge: WindowController.SlideEdge?) {
            deck.show(PagePair(conversation, result), from: edge)
            guard edge == nil else { return }
            arrivals = [conversation, result]
            assembling = true
            needsDisplay = true
        }

        override func viewWillDraw() {
            super.viewWillDraw()
            guard assembling, glass.layer?.superlayer != nil else { return }
            assembling = false
            Motion.Sample.arrive(glass, as: .frame)
            for (index, pane) in arrivals.enumerated() { Motion.Sample.arrive(pane, as: .pane(index)) }
        }

        @objc private func motionChanged() {
            if Motion.isReduceMotionEnabled() { settle() }
        }

        func settle() {
            assembling = false
            Motion.Sample.settle(glass)
            for pane in arrivals { Motion.Sample.settle(pane) }
            arrivals = []
            deck.settle()
        }
    }
#endif
