import AppKit
import TerminalKit

// The strip atop a terminal pane, drawer or float: its process chip, name and path, then its controls.
final class PaneHeader: ControlView, ThemeReapplying {
    struct Content: Equatable {
        var process: ProcessIcon
        var name: String
        var path: String?
        var address: HeaderAddress?
    }

    enum Control {
        // A float's `end` stops its program, where ⌘W only hides it: that is `minimize`'s shortcut.
        case splitHorizontal, splitVertical, focusMode, minimize, close, end
        case hideBottomDrawer, hideRightDrawer, hideScratch
        case back, reload

        var symbol: String {
            switch self {
            case .splitHorizontal: return "rectangle.split.1x2"
            case .splitVertical: return "rectangle.split.2x1"
            case .focusMode: return "arrow.up.left.and.arrow.down.right"
            case .minimize: return "minus"
            case .close, .end: return "xmark"
            case .hideBottomDrawer: return DrawerEdge.bottom.symbol
            case .hideRightDrawer: return DrawerEdge.right.symbol
            case .hideScratch: return ToolFloat.scratch.icon
            case .back: return "chevron.left"
            case .reload: return "arrow.clockwise"
            }
        }

        var chord: KeyInterceptor.ReservedChord? {
            switch self {
            case .splitHorizontal: return .splitHorizontal
            case .splitVertical: return .splitVertical
            case .focusMode: return .toggleZoom
            case .close: return .closePane
            case .hideBottomDrawer: return DrawerEdge.bottom.toggleChord
            case .hideRightDrawer: return DrawerEdge.right.toggleChord
            case .hideScratch: return .toggleToolFloat(ToolFloat.scratch.id)
            case .minimize, .end, .back, .reload: return nil
            }
        }

        var label: String {
            switch self {
            case .minimize: return "Minimize"
            case .end: return "Close"
            case .hideBottomDrawer, .hideRightDrawer: return "Hide Drawer"
            case .hideScratch: return "Hide \(ToolFloat.scratch.title)"
            case .back: return "Back"
            case .reload: return "Reload"
            default: return chord.map { CommandCatalog.title(for: $0) } ?? ""
            }
        }

        var shortcut: String? {
            switch self {
            case .minimize: return CommandCatalog.spec(for: .closePane).shortcut
            case .end, .back, .reload: return nil
            default: return chord.map { CommandCatalog.spec(for: $0).shortcut }
            }
        }
    }

    var content: Content {
        didSet {
            guard content != oldValue else { return }
            chip.show(shownProcess)
            applyText()
        }
    }

    // Find takes the row: the chip turns to find's, and the name, path and controls step aside for the field.
    var isFinding = false {
        didSet {
            guard isFinding != oldValue else { return }
            chip.show(shownProcess)
            controlStack.isHidden = isFinding || !showsControls
            applyText()
        }
    }

    var isScrolling = false {
        didSet {
            guard isScrolling != oldValue else { return }
            chip.show(shownProcess)
            applyText()
        }
    }

    var scrollReadout: String? {
        didSet {
            guard scrollReadout != oldValue else { return }
            applyText()
        }
    }

    // A pane that will not survive a relaunch, or whose terminal is out of reach, says so in place of its program.
    var linkState: TerminalLinkState = .connected {
        didSet { if linkState != oldValue { noticeChanged() } }
    }

    // A pane drawn at a size another Mac set names that Mac in place of its program, after any link notice.
    var sizeOwner: TerminalSizeOwner? {
        didSet { if sizeOwner != oldValue { noticeChanged() } }
    }

    private func noticeChanged() {
        chip.show(shownProcess)
        if window != nil, let layer = nameField.layer { Motion.crossfade(layer) }
        noticeTip.label = notice?.tooltip ?? ""
        applyText()
        if !showsNotice { noticeTip.hide(from: self) }
        onNoticeChanged?()
    }

    var showsNotice: Bool { notice != nil }

    func showNotices(of surface: TerminalSurface) {
        linkState = surface.linkState
        sizeOwner = surface.sizeOwner
    }

    var onNoticeChanged: (() -> Void)?

    // A web pane's path slot is its address field: at rest it shows the short address, a click edits the full one,
    // Return loads what it holds and Esc puts it back.
    // Answers whether the address loaded; a refused one keeps the field open with what was typed.
    var onAddressSubmit: ((String) -> Bool)? {
        didSet {
            let editable = onAddressSubmit != nil
            pathField.isEditable = editable
            pathField.isSelectable = editable
            pathField.focusRingType = .none
            pathField.delegate = editable ? self : nil
            pathField.lineBreakMode = .byTruncatingTail
            pathField.selectsAllOnFocusClick = editable
            pathField.onFocus = editable ? { [weak self] in self?.beginAddressEdit() } : nil
            pathField.onEditorDetached = editable ? { [weak self] in self?.endAddressEdit() } : nil
            addressFill.isActive = editable
            titleCap.isActive = editable
            titleRoom.isActive = editable
            needsUpdateConstraints = true
            addressWant.isActive = editable
            addressBox.isField = editable
        }
    }

    var onAddressBegin: (() -> Void)?
    var onAddressEnd: (() -> Void)?

    // The list under the address: it opens as editing begins, typing filters it, and Return takes its highlighted row.
    var addressList: (() -> PageAddressList)? {
        didSet { addressSuggestions.source = addressList }
    }
    var onAddressPick: ((PageAddressList.Pick) -> Void)?

    private lazy var addressSuggestions: AddressSuggestions = {
        let suggestions = AddressSuggestions(anchor: addressBox)
        suggestions.onPick = { [weak self] in self?.pickAddress($0) }
        addressBox.onListRequest = { [weak suggestions] in suggestions?.reopen() }
        return suggestions
    }()

    private func pickAddress(_ pick: PageAddressList.Pick) {
        onAddressEnd?()
        onAddressPick?(pick)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, addressList != nil { addressSuggestions.close() }
    }

    func editAddress() {
        guard holdsAddress else { return }
        pathField.window?.makeFirstResponder(pathField)
    }

    private func beginAddressEdit() {
        pathField.applyThemedEditor()
        pathField.font = Self.pathFont
        pathField.stringValue = content.address?.full ?? content.path ?? ""
        pathField.currentEditor()?.selectAll(nil)
        addressBox.isEditing = true
        needsUpdateConstraints = true
        onAddressBegin?()
        addressSuggestions.open()
    }

    private func endAddressEdit() {
        addressSuggestions.close()
        addressBox.isEditing = false
        applyText()
    }

    // A web pane needs its address and its history controls, so its header shows with headers off.
    var holdsAddress: Bool { onAddressSubmit != nil }

    private var isEditingAddress: Bool { onAddressSubmit != nil && pathField.currentEditor() != nil }

    private var notice: (process: ProcessIcon, tooltip: String)? {
        Self.linkNotice(for: linkState) ?? sizeOwner.map { (.sizedBy($0), "Type here to fit this pane.") }
    }

    // A header shown only for its link notice, while pane headers are off, has no controls.
    var showsControls = true {
        didSet {
            guard showsControls != oldValue else { return }
            controlStack.isHidden = isFinding || !showsControls
        }
    }

    private static func linkNotice(for state: TerminalLinkState) -> (process: ProcessIcon, tooltip: String)? {
        switch state {
        case .connected:
            return nil
        case .direct:
            return (
                .disconnected,
                "Quitting ZenTerm ends this pane. It could not start in the ZenTerm server, so it runs directly."
            )
        case .reconnecting:
            return (
                .reconnecting,
                "The ZenTerm server stopped answering. What you type is held and sent when it reconnects."
            )
        case .waiting:
            return (
                .waiting,
                "The ZenTerm server has not answered for 2 minutes. What you type now is not sent. "
                    + "This pane reconnects when the server answers."
            )
        case .unreachable(let machine):
            return (
                .notConnected,
                "\(machine) is not connected. What you type is held for 5 seconds and sent if \(machine) reconnects by then. "
                    + "This pane comes back when \(machine) reconnects."
            )
        }
    }

    private var shownReadout: String? { isScrolling && !isFinding ? scrollReadout : nil }

    private var shownProcess: ProcessIcon {
        if isFinding { return ProcessIcon.find.active }
        if isScrolling { return ProcessIcon.scrollMode.active }
        return notice?.process ?? content.process
    }

    private var shownName: String {
        if isScrolling && !isFinding { return "Scroll mode" }
        return notice?.process.name ?? content.name
    }

    var chipTrailingAnchor: NSLayoutXAxisAnchor { chip.trailingAnchor }

    var isZoomed = false {
        didSet { buttons[.focusMode]?.isActive = isZoomed }
    }

    func setEnabled(_ enabled: Bool, _ control: Control) {
        guard let button = buttons[control] else { return }
        button.isEnabled = enabled
        let changed =
            enabled ? unavailableControls.remove(control) != nil : unavailableControls.insert(control).inserted
        guard changed else { return }
        button.isHidden = isControlHidden(control)
        needsUpdateConstraints = true
    }

    // The header reads mostly in lowercase (`claude`, a path), so the name's x-height centers on the chip, not its line box.
    private static var nameFont: NSFont { ChromeType.font(.small, weight: .medium) }
    private static var pathFont: NSFont { ChromeType.font(.small) }
    private static var readoutFont: NSFont { ChromeType.font(.small, face: .digits) }

    private let controls: [Control]
    private let onControl: (Control) -> Void
    private let chip: IconBadge
    private let nameField = NSTextField(labelWithString: "")
    private let pathField = FocusReportingField(labelWithString: "")
    private lazy var addressBox = PaneAddressField(text: pathField, font: Self.pathFont)
    private lazy var pathAfterName = Self.yieldingGap(after: nameField, before: addressBox)
    private lazy var pathLeadsRow = addressBox.leadingAnchor.constraint(
        equalTo: chip.trailingAnchor, constant: ChromeMetrics.Spacing.s8)
    // An editable field has no intrinsic width, so without this a web pane's address can settle at any width.
    private lazy var addressFill: NSLayoutConstraint = {
        let fill = addressBox.trailingAnchor.constraint(
            equalTo: controlStack.leadingAnchor, constant: -ChromeMetrics.Spacing.s8)
        fill.priority = .defaultLow
        return fill
    }()
    // It outranks the title's compression resistance, so a narrowing header truncates the title before the address.
    private lazy var addressWant: NSLayoutConstraint = {
        let want = addressBox.widthAnchor.constraint(greaterThanOrEqualToConstant: 0)
        want.priority = .defaultLow + 1
        return want
    }()
    // It outranks the address's want and fill, so the title holds exactly the width `PaneHeaderRow` gives it.
    private lazy var titleRoom: NSLayoutConstraint = {
        let room = nameField.widthAnchor.constraint(equalToConstant: 0)
        room.priority = .defaultLow + 2
        return room
    }()
    private lazy var titleCap = nameField.widthAnchor.constraint(
        lessThanOrEqualToConstant: ChromeMetrics.ControlWidth.paneTitleMax)
    private let controlStack = NSStackView()
    private var buttons: [Control: IconButton] = [:]
    private var unavailableControls: Set<Control> = []
    private let noticeTip = TooltipHost(label: "")
    private var isCollapsed = false
    private var titleFits = true

    init(
        content: Content, controls: [Control], onControl: @escaping (Control) -> Void
    ) {
        self.content = content
        self.controls = controls
        self.onControl = onControl
        chip = IconBadge(process: content.process, size: .small)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(frameDidChange), name: NSView.frameDidChangeNotification, object: self)

        for field in [nameField, pathField] {
            field.makeSingleLine()
            field.maximumNumberOfLines = 1
            field.translatesAutoresizingMaskIntoConstraints = false
            field.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        }
        nameField.lineBreakMode = .byTruncatingTail
        pathField.lineBreakMode = .byTruncatingHead
        nameField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pathField.setContentCompressionResistancePriority(.defaultLow - 1, for: .horizontal)

        controlStack.orientation = .horizontal
        controlStack.spacing = ChromeMetrics.Spacing.s2
        controlStack.translatesAutoresizingMaskIntoConstraints = false
        controlStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        for control in controls {
            let button = IconButton(
                symbol: control.symbol,
                size: NSSize(width: ChromeMetrics.Height.xs, height: ChromeMetrics.Height.xs),
                pointSize: ChromeMetrics.Icon.xs, accessibilityLabel: control.label,
                shortcut: control.shortcut.map { _ in { control.shortcut } }, restInk: .muted,
                onClick: { [weak self] in self?.onControl(control) })
            button.firesOnRelease = true
            buttons[control] = button
            controlStack.addArrangedSubview(button)
        }

        chip.translatesAutoresizingMaskIntoConstraints = false
        addressBox.onResize = { [weak self] in
            guard let self, self.content.address != nil else { return }
            guard !self.isEditingAddress else { return self.addressSuggestions.refit() }
            self.applyText()
        }
        [chip, nameField, addressBox, controlStack].forEach(addSubview)
        let gap = ChromeMetrics.Spacing.s8
        NSLayoutConstraint.activate([
            pathAfterName,
            addressBox.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: ChromeMetrics.Height.xs),
            chip.leadingAnchor.constraint(equalTo: leadingAnchor),
            chip.centerYAnchor.constraint(equalTo: centerYAnchor),
            nameField.leadingAnchor.constraint(equalTo: chip.trailingAnchor, constant: gap),
            nameField.firstBaselineAnchor.constraint(
                equalTo: chip.centerYAnchor, constant: Self.nameFont.xHeight / 2),
            pathField.firstBaselineAnchor.constraint(equalTo: nameField.firstBaselineAnchor),
            nameField.trailingAnchor.constraint(lessThanOrEqualTo: controlStack.leadingAnchor, constant: -gap),
            addressBox.trailingAnchor.constraint(lessThanOrEqualTo: controlStack.leadingAnchor, constant: -gap),
            controlStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            controlStack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        applyText()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // An empty path still holds its gap, so in a header too narrow for both gaps it is the one that gives.
    private static func yieldingGap(after name: NSView, before path: NSView) -> NSLayoutConstraint {
        let gap = path.leadingAnchor.constraint(equalTo: name.trailingAnchor, constant: ChromeMetrics.Spacing.s8)
        gap.priority = .defaultHigh
        return gap
    }

    // A press on the strip reaches the pane around it, which focuses the pane.
    override var mouseDownCanMoveWindow: Bool { false }

    override func hoverDidChange() {
        if !showsHover { noticeTip.hide(from: self) }
    }

    override func pointerDidArrive() {
        if showsNotice { noticeTip.show(from: self) }
    }

    func reapplyTheme() {
        addressBox.reapplyTheme()
        addressSuggestions.reapplyTheme()
        for button in buttons.values where button.superview == nil { button.reapplyTheme() }
        applyText()
    }

    var nameForTesting: String { nameField.stringValue }
    var pathForTesting: String? { pathField.isHidden || shownReadout != nil ? nil : pathField.stringValue }
    var processForTesting: ProcessIcon { content.process }
    var controlsForTesting: [Control] { controls }
    var visibleControlsForTesting: [Control] {
        controls.filter { buttons[$0]?.isHidden == false }
    }
    func buttonForTesting(_ control: Control) -> IconButton? { buttons[control] }

    private func applyTitleShown() {
        let leadsRow = !isFinding && (shownName.isEmpty || !titleFits)
        nameField.isHidden = isFinding || leadsRow
        pathAfterName.isActive = !leadsRow
        pathLeadsRow.isActive = leadsRow
    }

    private func ink(of field: NSTextField) -> NSColor? {
        guard field.attributedStringValue.length > 0 else { return nil }
        return field.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
    }

    private func paragraphStyle(of field: NSTextField) -> NSParagraphStyle? {
        guard field.attributedStringValue.length > 0 else { return nil }
        return field.attributedStringValue.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
    }

    private func applyText() {
        let ink = Theme.current.chrome.ink(.muted)
        nameField.attributedStringValue = Self.text(
            shownName, font: Self.nameFont, ink: ink, truncation: .byTruncatingTail)
        applyTitleShown()
        addressBox.glyphSymbol = content.address?.glyph?.symbol
        addressBox.badgeWord = content.address?.badge?.rawValue
        if let readout = shownReadout {
            pathField.isHidden = false
            pathField.attributedStringValue = Self.text(
                readout, font: Self.readoutFont, ink: ink, truncation: .byTruncatingTail)
        } else {
            pathField.isHidden = isFinding || isScrolling || (content.path == nil && content.address == nil)
            if !isEditingAddress {
                pathField.attributedStringValue =
                    content.address.map(shownAddress)
                    ?? Self.text(
                        content.path ?? "", font: Self.pathFont, ink: ink,
                        truncation: onAddressSubmit == nil ? .byTruncatingHead : .byTruncatingTail)
            }
        }
        addressBox.isHidden = pathField.isHidden
        addressBox.textDidChange()
        needsUpdateConstraints = true
    }

    // The name is what the eye lands on: a site's host or a file's name, between its quieter folder and path.
    private func shownAddress(_ address: HeaderAddress) -> NSAttributedString {
        let font = Self.pathFont
        let room =
            pathField.cell?.titleRect(forBounds: NSRect(x: 0, y: 0, width: addressBox.textRoom, height: 0)).width
            ?? addressBox.textRoom
        let fitted =
            room > 0
            ? address.fitted(within: room) { NSAttributedString(string: $0, attributes: [.font: font]).size().width }
            : address
        let chrome = Theme.current.chrome
        let shown = NSMutableAttributedString()
        for (part, ink) in [
            (fitted.folder, ChromeTheme.InkLevel.faint), (fitted.name, .normal), (fitted.detail, .faint),
        ] {
            shown.append(Self.text(part, font: font, ink: chrome.ink(ink), truncation: .byTruncatingTail))
        }
        return shown
    }

    private static func text(_ string: String, font: NSFont, ink: NSColor, truncation: NSLineBreakMode)
        -> NSAttributedString
    {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = truncation
        return NSAttributedString(
            string: string, attributes: [.font: font, .foregroundColor: ink, .paragraphStyle: style])
    }

    @objc private func frameDidChange() { needsUpdateConstraints = true }

    private static func cellWidth(of address: String) -> CGFloat {
        let cell = NSTextFieldCell(textCell: address)
        cell.font = pathFont
        return ceil(cell.cellSize.width)
    }

    private static func controlsWidth(_ count: Int) -> CGFloat {
        ChromeMetrics.Height.xs * CGFloat(count) + ChromeMetrics.Spacing.s2 * CGFloat(max(count - 1, 0))
    }

    private static func staysCollapsed(_ control: Control) -> Bool { control == .close || control == .end }

    private func isControlHidden(_ control: Control) -> Bool {
        unavailableControls.contains(control) || (isCollapsed && !Self.staysCollapsed(control))
    }

    // A path truncates before the name, a web address after it, and a web title too narrow to read hides.
    override func updateConstraints() {
        let wholeAddress = isEditingAddress ? pathField.stringValue : content.address?.shown
        addressWant.constant = addressBox.width(showing: wholeAddress.map { Self.cellWidth(of: $0) } ?? 0)
        let hasTitle = !isFinding && !shownName.isEmpty
        let available = controls.filter { !unavailableControls.contains($0) }
        let row = PaneHeaderRow.fitting(
            .init(
                row: bounds.width, chip: IconBadge.Size.small.side,
                title: holdsAddress && !hasTitle ? nil : nameField.intrinsicContentSize.width,
                address: holdsAddress && !addressBox.isHidden ? addressWant.constant : nil,
                controls: Self.controlsWidth(available.count),
                collapsedControls: Self.controlsWidth(available.filter { Self.staysCollapsed($0) }.count),
                addressAhead: isEditingAddress
                    ? .infinity
                    : content.address.map { address in
                        addressBox.width(
                            showing: Self.cellWidth(of: address.fitted(within: 0) { Self.cellWidth(of: $0) }.shown))
                    }))
        if row.collapsesControls != isCollapsed {
            isCollapsed = row.collapsesControls
            for (control, button) in buttons { button.isHidden = isControlHidden(control) }
        }
        titleRoom.constant = row.titleWidth ?? 0
        if row.showsTitle != titleFits {
            titleFits = row.showsTitle
            applyTitleShown()
        }
        super.updateConstraints()
    }
}

extension PaneHeader: NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        addressSuggestions.type(pathField.stringValue)
        needsUpdateConstraints = true
    }

    // An IME composition owns Return and Esc, as in Find.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.insertNewline(_:)):
            guard !textView.hasMarkedText() else { return false }
            if let pick = addressSuggestions.pick {
                pickAddress(pick)
                return true
            }
            guard onAddressSubmit?(pathField.stringValue) == true else {
                NSSound.beep()
                return true
            }
            onAddressEnd?()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            guard !textView.hasMarkedText() else { return false }
            if addressSuggestions.isOpen {
                addressSuggestions.close()
            } else {
                onAddressEnd?()
            }
            return true
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            guard !textView.hasMarkedText() else { return false }
            return addressSuggestions.keepsArrow(sel == #selector(NSResponder.moveDown(_:)) ? 1 : -1)
        default:
            return false
        }
    }
}
