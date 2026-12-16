import AppKit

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
    private var pageLookup: Task<Void, Never>?

    init(
        commands: @escaping () -> [PaletteCommand], folder: URL? = nil, local: Bool = true,
        onRun: @escaping (PaletteCommand.Action) -> Void, onDismiss: @escaping () -> Void
    ) {
        self.resolveCommands = commands
        self.folder = folder
        self.local = local
        let resolved = commands()
        self.commands = resolved
        self.rows = Self.grouped(resolved)
        self.onRun = onRun
        super.init(
            placeholder: "Search commands",
            emptyText: "No matching commands",
            onDismiss: onDismiss)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func reapplyKeymap() {
        commands = resolveCommands()
        super.reapplyKeymap()
    }

    func refreshCommands() {
        let next = resolveCommands()
        guard next.map({ Self.identity(of: $0) }) != commands.map({ Self.identity(of: $0) }) else { return }
        let held = rows.indices.contains(selected) ? rowIdentity(at: selected) : nil
        let heldIndex = selected
        commands = next
        applyFilter(query: currentQuery)
        refreshRows()
        reselect(byIdentity: held, near: heldIndex)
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
        let q = query.trimmingCharacters(in: .whitespaces)
        namesCategories = !q.isEmpty
        for case let row as CommandRowView in rowViews { row.namesCategory = namesCategories }
        if q.isEmpty {
            rows = Self.grouped(commands)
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
            pageLookup = Task { [weak self, folder, local] in
                let pages = await CommandCatalog.pageCommands(for: q, folder: folder, local: local)
                guard let self, !Task.isCancelled, !pages.isEmpty else { return }
                let held = self.isActionsMenuOpen ? self.rowIdentity(at: self.selected) : nil
                let heldIndex = self.selected + pages.count
                self.rows.insert(contentsOf: pages.map { .command($0) }, at: 0)
                self.refreshRows()
                self.reselect(byIdentity: held, near: heldIndex)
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
        guard case .toggleToolFloat(let id) = command.chord,
            let float = ToolFloatCatalog.userDefined.first(where: { $0.id == id })
        else { return [[run]] }
        let edit = RowMenu.Item(title: "Edit Tool Float…", shortcut: nil) { [onRun] in onRun(.editToolFloat(float)) }
        return [[run, edit]]
    }

    override func activate(index: Int, modifiers: NSEvent.ModifierFlags) {
        guard rows.indices.contains(index), case .command(let command) = rows[index] else { return }
        onRun(command.action)
    }

    private static func grouped(_ commands: [PaletteCommand]) -> [Row] {
        var rows: [Row] = []
        var current: CommandCategory?
        for command in commands {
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
