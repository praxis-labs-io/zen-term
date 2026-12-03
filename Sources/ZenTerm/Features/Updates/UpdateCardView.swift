import AppKit
import AppLog
import TerminalKit

// The update offer above the sidebar footer, in every window.
final class UpdateCardView: ShadowCardView, ThemeReapplying {
    enum State: Equatable {
        case offer(AppUpdate.Release)
        case checking(AppUpdate.Release)
        case downloading(AppUpdate.Release?, fraction: Double?)
        case ready(AppUpdate.Release)

        @MainActor init?(_ flow: UpdateFlow) {
            switch flow.offer {
            case .available(let release) where flow.isChecking: self = .checking(release)
            case .available(let release): self = .offer(release)
            case .downloading(let release, let fraction): self = .downloading(release, fraction: fraction)
            case .ready(let release) where flow.isChecking: self = .checking(release)
            case .ready(let release): self = .ready(release)
            case .upToDate, .couldNotCheck, nil: return nil
            }
        }

        var release: AppUpdate.Release? {
            switch self {
            case .offer(let release), .checking(let release), .ready(let release): return release
            case .downloading(let release, _): return release
            }
        }
    }

    struct Actions {
        var install: () -> Void = {}
        var later: () -> Void = {}
        var relaunch: () -> Void = {}
        var openNotes: () -> Void = {}
    }

    private static let inset = ChromeMetrics.Spacing.s12
    private static let markSize = ChromeMetrics.Icon.md
    private static let markGap = ChromeMetrics.Spacing.s8

    private(set) var state: State
    private let actions: Actions
    private(set) var showsNotes = false

    private let glyph = NSImageView()
    private let spinner = Spinner()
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
        if case .downloading(let old, _) = state, case .downloading(let new, let fraction) = newState, old == new {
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
        column.arrangedSubviews.forEach { $0.removeFromSuperview() }
        progressBar.removeFromSuperview()
        let chrome = Theme.current.chrome
        titleLabel.textColor = chrome.ink(.normal)
        spinner.isSpinning = false

        switch state {
        case .offer(let release):
            addHeader(title: "ZenTerm \(release.version)", mark: Self.mark(release), role: Self.role(release))
            if showsNotes { addNotes(release) } else { addOfferLine(release) }
            addButtons(primary: "Update") { [weak self] in self?.actions.install() }
        case .checking(let release):
            spinner.isSpinning = true
            addHeader(title: "ZenTerm \(release.version)", leading: spinner)
            addLine("Checking\u{2026}")
        case .downloading(let release, let fraction):
            addHeader(
                title: release.map { "ZenTerm \($0.version)" } ?? "Downloading Update", mark: Self.mark(release),
                role: release.map(Self.role) ?? \.accent)
            addProgress(fraction)
        case .ready(let release):
            addHeader(title: "\(release.version) Is Ready", mark: Self.symbol("checkmark.circle"), role: \.accent)
            addLine("Relaunch ZenTerm to finish.")
            addButtons(primary: "Relaunch") { [weak self] in self?.actions.relaunch() }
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

    private static func role(_ release: AppUpdate.Release) -> KeyPath<ChromeTheme, TerminalColor> {
        release.isCritical ? \.warning : \.accent
    }

    private func addHeader(title: String, mark: NSImage?, role: KeyPath<ChromeTheme, TerminalColor>) {
        glyph.image = mark
        glyph.contentTintColor = Theme.current.chrome[keyPath: role].nsColor
        addHeader(title: title, leading: glyph)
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
                BulletLabel(note, font: ChromeType.font(.small), color: Theme.current.chrome.ink(.subtle)),
                after: index == 0 ? ChromeMetrics.Spacing.s12 : ChromeMetrics.Spacing.s6, fills: true)
        }
        place(fullNotesLink(), after: ChromeMetrics.Spacing.s12)
    }

    private func addProgress(_ fraction: Double?) {
        progressBar.fraction = fraction
        place(progressBar, after: ChromeMetrics.Spacing.s12, fills: true)
        progressBar.reapplyThemeTree()
        progressLabel.stringValue = "Downloading"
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

    private func addButtons(primary title: String, onPrimary: @escaping () -> Void) {
        let primary = AppButton(title: title, variant: .primary) {
            Log.info("update card tap: \(title)", category: .update)
            onPrimary()
        }
        let later = AppButton(title: "Later", variant: .muted) { [weak self] in
            Log.info("update card tap: Later", category: .update)
            self?.actions.later()
        }
        primary.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [primary, later])
        row.orientation = .horizontal
        row.spacing = ChromeMetrics.Spacing.s6
        row.distribution = .fill
        place(row, after: ChromeMetrics.Spacing.s16, fills: true)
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
    var glyphTintForTesting: NSColor? { glyph.contentTintColor }
}
