#if DEBUG
    import AppKit

    final class PagePair: NSView {
        private static let conversationShare: CGFloat = 0.43
        private let conversation: NSView
        private let result: NSView
        private var placement: [NSLayoutConstraint] = []
        private var stacked = false

        init(_ conversation: NSView, _ result: NSView) {
            self.conversation = conversation
            self.result = result
            super.init(frame: .zero)
            for pane in [conversation, result] {
                pane.translatesAutoresizingMaskIntoConstraints = false
                addSubview(pane)
            }
            NSLayoutConstraint.activate([
                conversation.leadingAnchor.constraint(equalTo: leadingAnchor),
                conversation.topAnchor.constraint(equalTo: topAnchor),
                result.trailingAnchor.constraint(equalTo: trailingAnchor),
                result.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
            place(stacked: false)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        private var stacks: Bool {
            let minimum = SampleText.cellSize.width * 46 + ChromeMetrics.Spacing.s24
            return bounds.width > 0 && bounds.width * Self.conversationShare < minimum
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            if stacks != stacked { needsUpdateConstraints = true }
        }

        override func updateConstraints() {
            if stacks != stacked { place(stacked: stacks) }
            super.updateConstraints()
        }

        private func place(stacked: Bool) {
            self.stacked = stacked
            NSLayoutConstraint.deactivate(placement)
            let gap = ChromeMetrics.panelGap
            let height = ChromeMetrics.Sample.minHeight
            placement =
                stacked
                ? [
                    conversation.trailingAnchor.constraint(equalTo: trailingAnchor),
                    conversation.heightAnchor.constraint(equalToConstant: height * 0.8),
                    result.leadingAnchor.constraint(equalTo: leadingAnchor),
                    result.topAnchor.constraint(equalTo: conversation.bottomAnchor, constant: gap),
                    result.heightAnchor.constraint(greaterThanOrEqualToConstant: height),
                ]
                : [
                    conversation.bottomAnchor.constraint(equalTo: bottomAnchor),
                    conversation.widthAnchor.constraint(equalTo: widthAnchor, multiplier: Self.conversationShare),
                    result.topAnchor.constraint(equalTo: topAnchor),
                    result.leadingAnchor.constraint(equalTo: conversation.trailingAnchor, constant: gap),
                    heightAnchor.constraint(greaterThanOrEqualToConstant: height),
                ]
            NSLayoutConstraint.activate(placement)
        }
    }
#endif
