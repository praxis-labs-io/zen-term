import AppKit
import ZenTermCore

// The sidebar's Agents list as a palette panel, grouped under each row's place.
final class AgentPickerOverlay: PaletteOverlay {
    private enum Row {
        case header(SidebarAgentItem.Place)
        case agent(SidebarAgentItem)
    }

    static let returnAction = "Focus"
    static let closeAction = "Close"
    static let noAgentsText = "No agents running"

    private let onFocus: (SurfaceID) -> Void
    private let onClose: (SurfaceID) -> Void
    private var onScreen: SurfaceID?
    // Opening the picker puts a shown float away, so the agent you were on may no longer be the one on screen.
    private let leaving: SurfaceID?
    private var items: [SidebarAgentItem]
    private var rows: [Row] = []
    private var closing: SurfaceID?

    init(
        items: [SidebarAgentItem], machines: [(id: String?, name: String)] = [], onScreen: SurfaceID? = nil,
        leaving: SurfaceID? = nil, onFocus: @escaping (SurfaceID) -> Void, onClose: @escaping (SurfaceID) -> Void,
        presentsSample: Bool = false, onDismiss: @escaping () -> Void
    ) {
        self.items = Self.shown(items, machines: machines)
        self.onScreen = onScreen
        self.leaving = leaving
        self.onFocus = onFocus
        self.onClose = onClose
        super.init(
            placeholder: "Search agents", emptyText: "No matching agents",
            presentsSample: presentsSample, onDismiss: onDismiss)
        applyFilter(query: "")
        refreshRows()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ next: [SidebarAgentItem], machines: [(id: String?, name: String)], onScreen: SurfaceID?) {
        let next = Self.shown(next, machines: machines)
        guard next != items || onScreen != self.onScreen else { return }
        self.onScreen = onScreen
        let held = rows.indices.contains(selected) ? rowIdentity(at: selected) : nil
        let heldIndex = selected
        items = next
        applyFilter(query: currentQuery)
        refreshRows()
        let byID = Dictionary(next.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for view in rowViews {
            guard let row = view as? AgentRowView, let item = byID[row.surface] else { continue }
            row.render(item, isOnScreen: item.id == onScreen)
        }
        reselect(byIdentity: held, near: heldIndex)
        if let closing, byID[closing] == nil { dismissConfirm() }
    }

    override func reapplyKeymap() {
        let held = rows.indices.contains(selected) ? rowIdentity(at: selected) : nil
        let heldIndex = selected
        super.reapplyKeymap()
        reselect(byIdentity: held, near: heldIndex)
    }

    // Each place takes its machine's name, as the sidebar's ungrouped Agents rows do, so headers, search and
    // VoiceOver all read it.
    private static func shown(
        _ items: [SidebarAgentItem], machines: [(id: String?, name: String)]
    ) -> [SidebarAgentItem] {
        #if DEBUG
            let items = items + SidebarFakeMachines.agents
        #endif
        guard machines.count > 1 else { return items }
        let names = Dictionary(machines.map { ($0.id, $0.name) }) { first, _ in first }
        return items.map { item in
            var named = item
            named.place = SidebarAgentItem.Place(
                name: AgentGroups.placeTitle(item.place, names: names), order: item.place.order,
                machine: item.place.machine)
            return named
        }
    }

    override func numberOfRows() -> Int { rows.count }

    override func makeRow(at index: Int) -> PaletteRowView {
        switch rows[index] {
        case .header(let place): return PaletteSectionHeader(title: place.name)
        case .agent(let item): return AgentRowView(item, isOnScreen: item.id == onScreen)
        }
    }

    override func rowIdentity(at index: Int) -> AnyHashable? {
        switch rows[index] {
        case .header(let place): return ["header", place.name, String(place.order)]
        case .agent(let item): return item.id
        }
    }

    override func isSelectable(at index: Int) -> Bool {
        if case .agent = rows[index] { return true }
        return false
    }

    override func returnAction(at index: Int) -> String? { Self.returnAction }

    override func shortcutHints(at index: Int) -> [HintFooter.Hint] {
        guard closableAgent(at: index) != nil,
            let chord = Chord.displayed(.command(.closePane), in: GeneralConfig.current.keymap)
        else { return [] }
        return [HintFooter.Hint(keys: chord.displayGlyph, label: Self.closeAction)]
    }

    override func handle(_ chord: KeyAction) -> Bool {
        guard chord == .command(.closePane), let agent = closableAgent(at: selected) else { return false }
        closing = agent
        onClose(agent)
        return true
    }

    private func closableAgent(at index: Int) -> SurfaceID? {
        guard rows.indices.contains(index), case .agent(let item) = rows[index] else { return nil }
        return item.id
    }

    override func defaultSelectionIndex() -> Int {
        let selectable = rows.indices.filter { isSelectable(at: $0) }
        let query = currentQuery.trimmingCharacters(in: .whitespaces)
        guard query.isEmpty else { return selectable.first { matches(query, at: $0) } ?? selectable.first ?? 0 }
        let elsewhere = selectable.filter { !isLeaving(at: $0) }
        return elsewhere.first { isWaiting(at: $0, state: .blocked) }
            ?? elsewhere.first { isWaiting(at: $0, state: .done) }
            ?? elsewhere.first ?? selectable.first ?? 0
    }

    private func matches(_ query: String, at index: Int) -> Bool {
        guard case .agent(let item) = rows[index] else { return false }
        return Self.matches(query, item)
    }

    private func isWaiting(at index: Int, state: AttentionTone) -> Bool {
        guard case .agent(let item) = rows[index] else { return false }
        return item.isWaiting && item.state == state
    }

    private func isLeaving(at index: Int) -> Bool {
        guard case .agent(let item) = rows[index] else { return false }
        return item.id == (items.contains { $0.id == leaving } ? leaving : onScreen)
    }

    override func emptyText(for query: String) -> String {
        query.trimmingCharacters(in: .whitespaces).isEmpty ? Self.noAgentsText : super.emptyText(for: query)
    }

    override func applyFilter(query: String) {
        let q = query.trimmingCharacters(in: .whitespaces)
        let families = Self.families(of: items).compactMap { family -> [SidebarAgentItem]? in
            guard !q.isEmpty else { return family }
            let kept = Self.matchesWithAncestors(q, in: family)
            return kept.count > 1 || Self.matches(q, family[0]) ? kept : nil
        }
        rows = Self.grouped(families)
    }

    override func activate(index: Int, modifiers: NSEvent.ModifierFlags) {
        guard rows.indices.contains(index), case .agent(let item) = rows[index] else { return }
        #if DEBUG
            if SidebarFakeMachines.isFake(machine: item.place.machine) { return }
        #endif
        onFocus(item.id)
    }

    private static func matches(_ query: String, _ item: SidebarAgentItem) -> Bool {
        [item.summary, item.agentLabel ?? item.process.name, item.place.name].contains {
            FuzzyMatch.score(query, $0) != nil
        }
    }

    private static func matchesWithAncestors(_ query: String, in family: [SidebarAgentItem]) -> [SidebarAgentItem] {
        var kept: Set<Int> = [0]
        for (index, item) in family.enumerated() where Self.matches(query, item) {
            kept.insert(index)
            var level = item.level
            for ancestor in stride(from: index - 1, through: 0, by: -1) where family[ancestor].level < level {
                kept.insert(ancestor)
                level = family[ancestor].level
            }
        }
        return family.indices.filter(kept.contains).map { family[$0] }
    }

    private static func families(of items: [SidebarAgentItem]) -> [[SidebarAgentItem]] {
        var families: [[SidebarAgentItem]] = []
        for item in items {
            if item.role == .agent || families.isEmpty {
                families.append([item])
            } else {
                families[families.count - 1].append(item)
            }
        }
        return families
    }

    private static func grouped(_ families: [[SidebarAgentItem]]) -> [Row] {
        var places: [SidebarAgentItem.Place] = []
        var members: [SidebarAgentItem.Place: [SidebarAgentItem]] = [:]
        for family in families {
            let place = family[0].place
            if members[place] == nil { places.append(place) }
            members[place, default: []] += family
        }
        let ordered = places.enumerated().sorted { a, b in
            a.element.order != b.element.order ? a.element.order < b.element.order : a.offset < b.offset
        }
        return ordered.flatMap { place in
            [Row.header(place.element)] + (members[place.element] ?? []).map(Row.agent)
        }
    }

    var rowsForTesting: [String] {
        rows.map {
            switch $0 {
            case .header(let place): return "# \(place.name)"
            case .agent(let item): return String(repeating: "  ", count: item.level) + item.summary
            }
        }
    }

    final class AgentRowView: SelectableRowView {
        static let currentLabel = WorkspacePickerList.State.current.rawValue

        private let stateGlyph: AgentStateGlyph
        private(set) var item: SidebarAgentItem
        private(set) var isOnScreen: Bool
        var surface: SurfaceID { item.id }

        init(_ item: SidebarAgentItem, isOnScreen: Bool = false) {
            self.item = item
            self.isOnScreen = isOnScreen
            let glyph = AgentStateGlyph()
            stateGlyph = glyph
            super.init(Self.content(item, isOnScreen: isOnScreen), accessories: { _ in [glyph] })
            centerOnTitleLine(stateGlyph.marks)
            apply(item)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func render(_ next: SidebarAgentItem, isOnScreen: Bool) {
            guard next != item || isOnScreen != self.isOnScreen else { return }
            item = next
            self.isOnScreen = isOnScreen
            render(Self.content(next, isOnScreen: isOnScreen))
            apply(next)
        }

        private func apply(_ item: SidebarAgentItem) {
            stateGlyph.isHidden = !item.showsState
            stateGlyph.show(item.state)
            setAccessibilityLabel(item.message.map { "\(item.summary), \($0)" } ?? item.summary)
            let speaks = [
                item.showsState ? item.state.accessibilityName : nil, item.agentLabel, item.place.name,
                isOnScreen ? Self.currentLabel : nil,
            ]
            setAccessibilityValue(speaks.compactMap { $0 }.joined(separator: ", "))
        }

        private static func content(_ item: SidebarAgentItem, isOnScreen: Bool) -> Content {
            let qualifiers = [item.agentLabel, isOnScreen ? currentLabel : nil].compactMap { $0 }
            let suffix = qualifiers.isEmpty ? nil : qualifiers.joined(separator: " · ")
            switch item.role {
            case .agent:
                return Content(title: item.summary, titleSuffix: suffix, leading: .process(item.process))
            case .helper, .process:
                return Content(
                    title: item.summary, titleSuffix: suffix, leading: .process(item.process), ink: .subtle,
                    nesting: .underTitle(levels: item.level))
            }
        }

        var nestingLevelForTesting: Int {
            guard case .underTitle(let levels) = content.nesting else { return 0 }
            return levels
        }
    }
}
