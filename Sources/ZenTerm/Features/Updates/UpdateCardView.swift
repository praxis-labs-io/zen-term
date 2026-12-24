import AppKit
import AppLog
import TerminalKit

// The update offer above the sidebar footer, in every window.
final class UpdateCardView: ShadowCardView, ThemeReapplying {
    enum State: Equatable {
        case offer(AppUpdate.Release)
        case downloading(AppUpdate.Release?, fraction: Double?)
        case preparing(AppUpdate.Release?, fraction: Double?)
        case ready(AppUpdate.Release?)
        case failed(AppUpdate.Release?)
        case retrying(AppUpdate.Release?)

        init?(_ flow: UpdateFlow) {
            switch flow.offer {
            case .available(let release): self = .offer(release)
            case .downloading(let release, let fraction): self = .downloading(release, fraction: fraction)
            case .preparing(let release, let fraction): self = .preparing(release, fraction: fraction)
            case .ready(let release): self = .ready(release)
            case .failed(let release): self = .failed(release)
            case .retrying(let release): self = .retrying(release)
            case .upToDate, .couldNotCheck, nil: return nil
            }
        }

        var release: AppUpdate.Release? {
            switch self {
            case .offer(let release): return release
            case .downloading(let release, _), .preparing(let release, _): return release
            case .ready(let release), .failed(let release), .retrying(let release): return release
            }
        }

        var title: String {
            switch self {
            case .offer(let release): return "ZenTerm \(release.version)"
            case .downloading(let release, _): return release.map { "ZenTerm \($0.version)" } ?? "Downloading Update"
            case .preparing(let release, _): return release.map { "ZenTerm \($0.version)" } ?? "Preparing Update"
            case .ready(let release): return release.map { "\($0.version) Is Ready" } ?? "Update Is Ready"
            case .failed: return "Couldn't Download Update"
            case .retrying(let release): return release.map { "ZenTerm \($0.version)" } ?? "ZenTerm Update"
            }
        }

        var role: KeyPath<ChromeTheme, TerminalColor> {
            if case .ready = self { return \.accent }
            return release?.isCritical == true ? \.warning : \.accent
        }

        // The new fraction when only the progress moved, so a view can move its bar without a rebuild.
        func progressTick(from old: State) -> Double?? {
            switch (old, self) {
            case (.downloading(let before, _), .downloading(let after, let fraction)) where before == after,
                (.preparing(let before, _), .preparing(let after, let fraction)) where before == after:
                return .some(fraction)
            default: return nil
            }
        }
    }

    struct Actions {
        var install: () -> Void = {}
        var retry: () -> Void = {}
        var openNotes: () -> Void = {}
    }

    private static let inset = ChromeMetrics.Spacing.s12
    private static let markSize = ChromeMetrics.Icon.md
    private static let markGap = ChromeMetrics.Spacing.s8

    private(set) var state: State
    private let actions: Actions
    private(set) var showsNotes = false

    private let glyph = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let column = NSStackView()
    private let progressBar = UpdateProgressBar()
    private let progressLabel = NSTextField(labelWithString: "")
    private let percentLabel = NSTextField(labelWithString: "")

    init(state: State, actions: Actions) {
        self.state = state
        self.actions = actions
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        CardChrome.apply(to: self, tier: .float)

        titleLabel.font = ChromeType.font(.body, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        glyph.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: ChromeMetrics.Icon.md, weight: .semibold)
        progressLabel.font = ChromeType.font(.small)
        percentLabel.font = ChromeType.font(.small, face: .digits)

        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 0
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.inset),
            column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.inset),
            column.topAnchor.constraint(equalTo: topAnchor, constant: Self.inset),
            column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.inset),
        ])
        render()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // A download tick only moves the bar: rebuilding per chunk would churn Auto Layout.
    func update(to newState: State) {
        guard newState != state else { return }
        if let fraction = newState.progressTick(from: state) {
            state = newState
            progressBar.fraction = fraction
            percentLabel.stringValue = Self.percent(fraction)
            return
        }
        if newState.release != state.release { showsNotes = false }
        state = newState
        render()
    }

    private func render() {
        for arrangedSubview in column.arrangedSubviews { arrangedSubview.removeFromSuperview() }
        progressBar.removeFromSuperview()
        let chrome = Theme.current.chrome
        titleLabel.textColor = chrome.ink(.normal)

        switch state {
        case .offer(let release):
            addHeader(mark: Self.mark(release))
            if showsNotes { addNotes(release) } else { addOfferLine(release) }
            addButton("Update") { [weak self] in self?.actions.install() }
        case .downloading(let release, let fraction):
            addHeader(mark: Self.mark(release))
            addProgress("Downloading", fraction)
        case .preparing(let release, let fraction):
            addHeader(mark: Self.mark(release))
            addProgress("Preparing", fraction)
        case .retrying(let release):
            addHeader(mark: Self.mark(release))
            addProgress("Checking", nil)
        case .failed(let release):
            addHeader(mark: Self.mark(release))
            addButton("Try Again") { [weak self] in self?.actions.retry() }
        case .ready:
            addHeader(mark: Self.symbol("checkmark.circle"))
            addLine("Relaunch ZenTerm to finish.")
            addButton("Relaunch") { [weak self] in self?.actions.install() }
        }
        needsLayout = true
    }

    private static func mark(_ release: AppUpdate.Release?) -> NSImage? {
        if release?.isCritical == true { return symbol("exclamationmark.triangle") }
        let origami = BrandMark.image("origami")
        origami?.size = NSSize(width: ChromeMetrics.Icon.md, height: ChromeMetrics.Icon.md)
        return origami
    }

    private static func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)
    }

    private func addHeader(mark: NSImage?) {
        glyph.image = mark
        glyph.contentTintColor = Theme.current.chrome[keyPath: state.role].nsColor
        addHeader(title: state.title, leading: glyph)
    }

    private func addHeader(title: String, leading: NSView) {
        titleLabel.stringValue = title
        let header = NSStackView(views: [markSlot(leading), titleLabel])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = Self.markGap
        addFullWidth(header)
    }

    private func markSlot(_ mark: NSView) -> NSView {
        let slot = NSView()
        slot.translatesAutoresizingMaskIntoConstraints = false
        mark.removeFromSuperview()
        mark.translatesAutoresizingMaskIntoConstraints = false
        slot.addSubview(mark)
        NSLayoutConstraint.activate([
            slot.widthAnchor.constraint(equalToConstant: Self.markSize),
            slot.heightAnchor.constraint(equalToConstant: Self.markSize),
            mark.centerXAnchor.constraint(equalTo: slot.centerXAnchor),
            mark.centerYAnchor.constraint(equalTo: slot.centerYAnchor),
        ])
        return slot
    }

    private func addOfferLine(_ release: AppUpdate.Release) {
        let count = release.notes.count
        var views: [NSView] = release.isCritical ? [label("Security update \u{00B7}", ink: .muted)] : []
        if count > 0 {
            views.append(
                link(count == 1 ? "1 Change" : "\(count) Changes", arrow: nil) { [weak self] in self?.expandNotes() })
        } else {
            views.append(fullNotesLink())
        }
        let line = NSStackView(views: views)
        line.orientation = .horizontal
        line.alignment = .firstBaseline
        line.spacing = ChromeMetrics.Spacing.s4
        place(line, after: ChromeMetrics.Spacing.s4)
    }

    private func link(_ title: String, arrow: AppButton.Arrow?, onTap: @escaping () -> Void) -> AppButton {
        let link = AppButton(title: title, variant: .quietLink, arrow: arrow, onTap: onTap)
        link.alignsByTitle = true
        return link
    }

    private func fullNotesLink() -> AppButton {
        link("Full Notes", arrow: .within) { [weak self] in self?.actions.openNotes() }
    }

    private func addNotes(_ release: AppUpdate.Release) {
        for (index, note) in release.notes.enumerated() {
            place(
                BulletLabel(note.text, font: ChromeType.font(.small), color: Theme.current.chrome.ink(.subtle)),
                after: index == 0 ? ChromeMetrics.Spacing.s12 : ChromeMetrics.Spacing.s6, fills: true)
        }
        place(fullNotesLink(), after: ChromeMetrics.Spacing.s12)
    }

    private func addProgress(_ phase: String, _ fraction: Double?) {
        progressBar.fraction = fraction
        place(progressBar, after: ChromeMetrics.Spacing.s12, fills: true)
        progressBar.reapplyThemeTree()
        progressLabel.stringValue = phase
        progressLabel.textColor = Theme.current.chrome.ink(.muted)
        percentLabel.stringValue = Self.percent(fraction)
        percentLabel.textColor = Theme.current.chrome.ink(.muted)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(rawValue: 1), for: .horizontal)
        let row = NSStackView(views: [progressLabel, spacer, percentLabel])
        row.orientation = .horizontal
        place(row, after: ChromeMetrics.Spacing.s8, fills: true)
    }

    private static func percent(_ fraction: Double?) -> String {
        fraction.map { "\(Int(($0 * 100).rounded()))%" } ?? ""
    }

    private func addLine(_ text: String) {
        place(label(text, ink: .muted), after: ChromeMetrics.Spacing.s4)
    }

    private func label(_ text: String, ink: ChromeTheme.InkLevel) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = ChromeType.font(.small)
        label.textColor = Theme.current.chrome.ink(ink)
        return label
    }

    private func addButton(_ title: String, onTap: @escaping () -> Void) {
        let button = AppButton(title: title, variant: .primary) {
            Log.info("update card tap: \(title)", category: .update)
            onTap()
        }
        place(button, after: ChromeMetrics.Spacing.s16, fills: true)
    }

    private func place(_ view: NSView, after gap: CGFloat, fills: Bool = false) {
        if let last = column.arrangedSubviews.last { column.setCustomSpacing(gap, after: last) }
        if fills { addFullWidth(view) } else { column.addArrangedSubview(view) }
    }

    private func addFullWidth(_ view: NSView) {
        column.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
    }

    private func expandNotes() {
        showsNotes = true
        render()
    }

    func reapplyTheme() {
        CardChrome.reapplyTheme(to: self, tier: .float)
        render()
    }

    override var acceptsFirstResponder: Bool { false }

    var titleForTesting: String { titleLabel.stringValue }
    var progressBarForTesting: UpdateProgressBar { progressBar }
}
