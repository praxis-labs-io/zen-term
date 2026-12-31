import AppKit
import ZenTermCore

final class CommandPaletteOverlay: PaletteOverlay {
    private enum Row {
        case header(String)
        case command(PaletteCommand)
    }

    private static let runTitle = "Run"

    private let onRun: (PaletteCommand.Action) -> Void

    /// Re-resolved rather than snapshotted: a `PaletteCommand` bakes in its shortcut glyph when built.
    private let resolveCommands: () -> [PaletteCommand]
    private var commands: [PaletteCommand]
    private var rows: [Row]
    // Filtered rows lose their header, so they name their category instead.
    private var namesCategories = false

    // A relative path typed as an address resolves against it.
    private let folder: URL?
    private let local: Bool
    private let opensPages: () -> Bool
    private(set) var pageLookup: Task<Void, Never>?
    private var filteredQuery = ""
    // Kept for its query, so a config reload brings the open rows back with the rest.
    private var foundPages: [PaletteCommand]?

    private let recorder: ShortcutRecorder
    private let onShortcutFailed: (ToastContent) -> Void

    init(
        commands: @escaping () -> [PaletteCommand], folder: URL? = nil, local: Bool = true,
        opensPages: @escaping () -> Bool = { true },
        capturer: KeybindCapturing? = nil,
        saveShortcut: @escaping ShortcutRecorder.Save = { ShortcutWriter.save($0, to: $1, completion: $2) },
        onRun: @escaping (PaletteCommand.Action) -> Void,
        onShortcutFailed: @escaping (ToastContent) -> Void = { _ in }, presentsSample: Bool = false,
        fillsInOn: MainClock? = nil, onDismiss: @escaping () -> Void
    ) {
        recorder = ShortcutRecorder(capturer: capturer, write: saveShortcut)
        self.onShortcutFailed = onShortcutFailed
        self.resolveCommands = commands
        self.folder = folder
        self.local = local
        self.opensPages = opensPages
        let resolved = commands()
        self.commands = resolved
        self.rows = Self.grouped(resolved, favorites: presentsSample ? [] : GeneralConfig.current.favoriteCommands)
        self.onRun = onRun
        super.init(
            placeholder: "Search commands",
            emptyText: "No matching commands",
            presentsSample: presentsSample, fillsInOn: fillsInOn, onDismiss: onDismiss)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var readsConfig: ConfigChange { super.readsConfig.union(.favorites) }

    override func reapplyKeymap() {
        holdingSelection {
            commands = resolveCommands()
            super.reapplyKeymap()
        }
    }

    func refreshCommands() {
        let next = resolveCommands()
        guard next.map({ Self.identity(of: $0) }) != commands.map({ Self.identity(of: $0) }) else { return }
        holdingSelection {
            commands = next
            applyFilter(query: currentQuery)
            refreshRows()
        }
    }

    /// Finds the row again by its action, because its identity holds the shortcut a reload may change.
    private func holdingSelection(_ reload: () -> Void) {
        let held = action(at: selected)
        let heldIdentity = held == nil ? nil : rowIdentity(at: selected)
        let heldIndex = selected
        let wasFavorite = favoriteRows.contains(heldIndex)
        reload()
        let moved = rows.indices.first { held != nil && action(at: $0) == held }
        let leftFavorites = wasFavorite && moved.map(favoriteRows.contains) == false
        let index = leftFavorites ? rowReplacingFavorite(at: heldIndex) : moved
        reselect(byIdentity: index.flatMap { rowIdentity(at: $0) } ?? heldIdentity, near: index ?? heldIndex)
        if index == nil || leftFavorites { recorder.end() }
    }

    private var favoriteRows: Range<Int> {
        guard case .header(Self.favoritesHeading)? = rows.first else { return 0..<0 }
        let next = rows.dropFirst().firstIndex { if case .header = $0 { true } else { false } }
        return 1..<(next ?? rows.count)
    }

    private func rowReplacingFavorite(at index: Int) -> Int {
        let favorites = favoriteRows
        return favorites.contains(index) ? index : favorites.last ?? defaultSelectionIndex()
    }

    private func action(at index: Int) -> PaletteCommand.Action? {
        guard rows.indices.contains(index), case .command(let command) = rows[index] else { return nil }
        return command.action
    }

    override func numberOfRows() -> Int { rows.count }

    override func makeRow(at index: Int) -> PaletteRowView {
        switch rows[index] {
        case .header(let title):
            return PaletteSectionHeader(title: title)
        case .command(let command):
            let row = CommandRowView(command)
            row.namesCategory = namesCategories
            return row
        }
    }

    // Includes shortcut, category and icon: a user float's title can collide with a built-in command's.
    override func rowIdentity(at index: Int) -> AnyHashable? {
        switch rows[index] {
        case .header(let title): return ["header", title]
        case .command(let command): return Self.identity(of: command)
        }
    }

    private static func identity(of command: PaletteCommand) -> [String] {
        ["command", command.title, command.shortcut, command.category.title, command.icon.mark]
    }

    override func isSelectable(at index: Int) -> Bool {
        if case .command = rows[index] { return true }
        return false
    }

    /// A query that names a page leads with its open rows. A category-only hit ranks below every title hit, so it never
    /// preselects a command the query did not name.
    override func applyFilter(query: String) {
        pageLookup?.cancel()
        if query != filteredQuery {
            recorder.end()
            foundPages = nil
        }
        filteredQuery = query
        let q = query.trimmingCharacters(in: .whitespaces)
        namesCategories = !q.isEmpty
        for case let row as CommandRowView in rowViews { row.namesCategory = namesCategories }
        if q.isEmpty {
            // A sample lists its own commands alone: no favorites of the user's and no lookup on disk.
            rows = Self.grouped(commands, favorites: presentsSample ? [] : GeneralConfig.current.favoriteCommands)
        } else {
            rows =
                commands
                .compactMap { command -> (command: PaletteCommand, isTitleMatch: Bool, score: Int)? in
                    if let titleScore = FuzzyMatch.score(q, command.title) {
                        return (command, true, titleScore)
                    }
                    if let categoryScore = FuzzyMatch.score(q, command.category.title) {
                        return (command, false, categoryScore)
                    }
                    return nil
                }
                .sorted { a, b in
                    if a.isTitleMatch != b.isTitleMatch { return a.isTitleMatch }
                    if a.score != b.score { return a.score > b.score }
                    return a.command.title.localizedCaseInsensitiveCompare(b.command.title) == .orderedAscending
                }
                .map { .command($0.command) }
            guard opensPages() else { return }
            if let foundPages {
                rows.insert(contentsOf: foundPages.map { .command($0) }, at: 0)
                return
            }
            guard !presentsSample else { return }
            pageLookup = Task { [weak self, folder, local] in
                let pages = await CommandCatalog.pageCommands(for: q, folder: folder, local: local)
                guard let self, !Task.isCancelled else { return }
                self.foundPages = pages
                guard !pages.isEmpty, self.opensPages() else { return }
                let insert = {
                    self.rows.insert(contentsOf: pages.map { .command($0) }, at: 0)
                    self.refreshRows()
                }
                if self.isActionsMenuOpen || self.recorder.isOpen { self.holdingSelection(insert) } else { insert() }
            }
        }
    }

    override func returnAction(at index: Int) -> String? { Self.runTitle }

    override var offersActions: Bool { true }

    override func menuTitle(at index: Int) -> String? {
        guard case .command(let command) = rows[index] else { return nil }
        return command.title
    }

    override func menuGroups(at index: Int) -> [[RowMenu.Item]] {
        guard case .command(let command) = rows[index] else { return [] }
        let run = RowMenu.Item(title: Self.runTitle, shortcut: .returnKey) { [onRun] in onRun(command.action) }
        var items = [run]
        if let chord = command.chord {
            let isFavorite = GeneralConfig.current.favoriteCommands.contains(chord)
            items.append(
                RowMenu.Item(title: isFavorite ? "Unfavorite" : "Favorite", shortcut: nil) { [onRun] in
                    onRun(.setFavorite(chord, !isFavorite))
                })
        }
        if recorder.isAvailable, let chord = command.chord {
            items.append(
                RowMenu.Item(title: "Change Shortcut…", shortcut: nil) { [weak self] in self?.changeShortcut(of: chord)
                })
        }
        if case .toggleFloat(let id) = command.chord,
            let float = ToolFloatCatalog.userDefined.first(where: { $0.id == id })
        {
            items.append(
                RowMenu.Item(title: ToolFloatMenu.Action.edit.title, shortcut: nil) { [onRun] in
                    onRun(.editToolFloat(float))
                })
        }
        return [items]
    }

    private func changeShortcut(of chord: KeyAction) {
        guard !isDismissing, action(at: selected) == .chord(chord) else { return }
        recorder.begin(
            over: self, near: footer, placement: Self.actionsPlacement, action: chord, namesDisplaced: true,
            onSaved: { _, _ in },
            onFailedAfterClose: { [onShortcutFailed] failure in
                onShortcutFailed(
                    ToastContent(variant: .warning, title: "Couldn't Save the Shortcut", message: failure.message))
            },
            onClose: {})
    }

    override var ignoresRowPointing: Bool { super.ignoresRowPointing || recorder.isOpen }

    override func cancel() {
        if recorder.isOpen { recorder.end() } else { super.cancel() }
    }

    override func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        let closesRecorder = sel == #selector(NSResponder.cancelOperation(_:)) && recorder.isOpen
        recorder.end()
        return closesRecorder || super.control(control, textView: textView, doCommandBy: sel)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if !event.isARepeat, let chord = KeyChord(event: event), owns(chord) { recorder.end() }
        return super.performKeyEquivalent(with: event)
    }

    override func animateOut(completion: @escaping () -> Void) {
        recorder.end()
        super.animateOut(completion: completion)
    }

    // A palette replaced by another panel is removed without animating out.
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if superview == nil { recorder.end() }
    }

    override func windowWillTearDown() {
        recorder.end()
        super.windowWillTearDown()
    }

    override func activate(index: Int, modifiers: NSEvent.ModifierFlags) {
        guard rows.indices.contains(index), case .command(let command) = rows[index] else { return }
        onRun(command.action)
    }

    private static let favoritesHeading = "Favorites"

    private static func grouped(
        _ commands: [PaletteCommand], favorites: [KeyAction]
    ) -> [Row] {
        let leading = favorites.compactMap { favorite in commands.first { $0.chord == favorite } }
        var rows: [Row] = leading.isEmpty ? [] : [.header(favoritesHeading)] + leading.map { .command($0) }
        var current: CommandCategory?
        for command in commands where command.chord.map(favorites.contains) != true {
            if command.category != current {
                rows.append(.header(command.category.title))
                current = command.category
            }
            rows.append(.command(command))
        }
        return rows
    }

    final class CommandRowView: SelectableRowView {
        private let category: CommandCategory

        var namesCategory = false {
            didSet { detail = namesCategory ? category.title : "" }
        }

        init(_ command: PaletteCommand) {
            category = command.category
            super.init(
                Content(
                    title: command.title, leading: .process(command.icon),
                    trailing: command.shortcut.isEmpty ? nil : .keycap(command.shortcut)))
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    }
}
