import AppKit

final class SettingsToolsSection: SettingsSection, SettingsCountReporting {
    var landing: SettingsLanding { .tools }
    private(set) var footer: ModalActionBar?
    var onExitToNav: (() -> Void)? { didSet { list.onExitToNav = onExitToNav } }
    var onCountChange: (() -> Void)?
    var count: Int { GeneralConfig.current.floats.count }
    var countedNavTitle: String { "Tools (\(count))" }
    var onEditFloat: ((ToolFloat?) -> Void)?
    var onReorder: ((_ moved: String, _ delta: Int, _ completion: @escaping (Bool) -> Void) -> Void)? {
        didSet {
            list.onReorder = { [weak self] row, delta, done in
                guard let self, let row = row as? ToolFloatRow else { return done(false) }
                let movedID = row.float.id
                let hadFocus = KeyboardFocus.isFocused(row, in: self.list.rowsStack.window)
                self.onReorder?(movedID, delta) { saved in
                    if saved {
                        let shouldRestore = hadFocus && KeyboardFocus.isFocused(row, in: self.list.rowsStack.window)
                        self.populateRows()
                        if shouldRestore,
                            let moved = self.list.rows.compactMap({ $0 as? ToolFloatRow }).first(where: {
                                $0.float.id == movedID
                            })
                        {
                            moved.window?.makeFirstResponder(moved)
                            KeyboardFocus.reveal(moved, among: self.list.detailStops())
                        }
                    }
                    done(saved)
                }
            }
        }
    }

    private let list = SettingsListController()
    private var configObserver: NSObjectProtocol?
    private weak var reorderHint: NSTextField?
    private weak var openHint: NSView?
    private weak var emptyHint: NSTextField?

    init() {
        configObserver = NotificationCenter.default.addObserver(
            forName: .configDidChange, object: nil, queue: .main
        ) { [weak self] note in
            guard ConfigChange.from(note).contains(.keymap) else { return }
            MainActor.assumeIsolated { self?.reapplyRows() }
        }
    }

    isolated deinit {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
    }

    func makeDetailView() -> NSView {
        let button = AppButton(title: "Add Tool Float", variant: .primary, symbol: "plus")
        button.isKeyboardFocusable = true
        button.onTap = { [weak self] in self?.onEditFloat?(nil) }
        list.addButton = button
        let hint = SettingsDetail.reorderHint()
        reorderHint = hint
        let open = SettingsDetail.openHint()
        openHint = open
        let empty = SettingsDetail.emptyHint("Tools add buttons and shortcuts")
        emptyHint = empty
        footer = ModalActionBar(leading: [open, empty, hint], trailing: [button])
        empty.isHidden = true
        populateRows()
        return list.makeDetailView()
    }

    func detailStops() -> [NSView] { list.detailStops() }
    func reapplyTheme() {
        reorderHint?.textColor = Theme.current.chrome.ink(.faint)
        emptyHint?.textColor = Theme.current.chrome.ink(.muted)
    }

    private func droppedFloatMessages() -> [String] {
        GeneralConfig.current.configDiagnostics.compactMap {
            if case .toolFloat = $0.scope { return $0.message }
            return nil
        }
    }

    private func fieldDiagnosticMessages(for id: String) -> String? {
        let messages = GeneralConfig.current.configDiagnostics.compactMap { diagnostic -> String? in
            if case .toolFloatField(let fieldID, _) = diagnostic.scope, fieldID == id { return diagnostic.message }
            return nil
        }
        return messages.isEmpty ? nil : messages.joined(separator: "\n")
    }

    private func populateRows() {
        let floats = GeneralConfig.current.floats
        onCountChange?()
        openHint?.isHidden = floats.isEmpty
        emptyHint?.isHidden = !floats.isEmpty
        reorderHint?.isHidden = floats.count < 2
        let dropped = droppedFloatMessages()
        var extras: [NSView] = []
        if !dropped.isEmpty {
            let notice = FormErrorLabel()
            notice.show(dropped.joined(separator: "\n"), tone: .warning)
            extras.append(notice)
        }
        if floats.isEmpty {
            extras.append(
                SettingsEmptyState(
                    symbol: "square.on.square",
                    title: "Add your first tool",
                    message: "Add a toolbar button and shortcut for a command you use."))
        }
        let rows = floats.map { float -> ToolFloatRow in
            let row = ToolFloatRow(float: float)
            row.showMessage(fieldDiagnosticMessages(for: float.id))
            row.onChoose = { [weak self, weak row] in row.map { self?.onEditFloat?($0.float) } }
            return row
        }
        list.replaceRows(rows, extras: extras)
    }

    private func reapplyRows() {
        for row in list.rows.compactMap({ $0 as? ToolFloatRow }) { row.reapplyKeymap() }
    }
}

final class ToolFloatRow: SettingsFocusRow {
    let float: ToolFloat
    private let messageLabel = FormErrorLabel()

    init(float: ToolFloat) {
        self.float = float
        super.init(Self.content(for: float), accessories: Self.accessories(for: float))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func reapplyKeymap() { render(Self.content(for: float), accessories: Self.accessories(for: float)) }

    private static func content(for float: ToolFloat) -> Content {
        let shortcut = CommandCatalog.spec(for: .toggleToolFloat(float.id)).shortcut
        return Content(
            title: float.title, subtitle: float.command, note: shortcut.isEmpty ? "Not Set" : nil,
            leading: .symbol(float.icon), trailing: .chevron)
    }

    private static func accessories(for float: ToolFloat) -> [NSView] {
        let shortcut = CommandCatalog.spec(for: .toggleToolFloat(float.id)).shortcut
        return shortcut.isEmpty ? [] : [KeycapView(shortcut: shortcut)]
    }

    func showMessage(_ text: String?) {
        guard let text else {
            messageLabel.clear()
            footnote = nil
            return
        }
        messageLabel.show(text, tone: .warning)
        footnote = messageLabel
    }
}
