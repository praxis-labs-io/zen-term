import AppKit
import TerminalKit

struct SidebarAgentItem: Equatable {
    enum Role: Equatable {
        case agent
        case helper
        case process
    }

    struct Place: Hashable {
        let name: String
        let order: Int
        // Nil is this Mac.
        var machine: String?
        var workspace: WorkspaceID?
    }

    let id: SurfaceID
    let state: AttentionTone
    let summary: String
    var detail: String
    let message: String?
    var role = Role.agent
    var level = 0
    // Spoken only: the indent already shows the starter to the eye.
    var startedBy: String?
    var process = ProcessIcon.unknownAgent
    var canClose = false
    var place = Place(name: "", order: Int.max)
    var agentLabel: String?
    // Set while its pane's machine is offline: the row keeps its last state in faint ink until the machine reconnects.
    var offlineState: TerminalKit.Machine.State?
}

// The Agents list's own ordering, and the state a row speaks since its title never names it.
extension AttentionTone {
    // Blocked and done share a rank, so waiting agents queue by age alone.
    var rank: Int {
        switch self {
        case .blocked, .done: return 0
        case .working: return 1
        case .idle: return 2
        }
    }

    var accessibilityName: String {
        switch self {
        case .blocked: return "Waiting"
        case .done: return "Done"
        case .working: return "Working"
        case .idle: return "Idle"
        }
    }
}

extension SidebarAgentItem {
    static let unnamedProcess = "process"

    var showsState: Bool {
        if case .process = role { return false }
        return true
    }

    // An offline machine's agent keeps its last state, and cannot be answered until the machine reconnects.
    var isWaiting: Bool { state.isWaiting && offlineState == nil }

    static func nextWaiting(in items: [SidebarAgentItem], after focused: SurfaceID?) -> SidebarAgentItem? {
        let waiting = items.filter(\.isWaiting)
        guard !waiting.isEmpty else { return nil }
        let current = waiting.firstIndex { $0.id == focused }
        return waiting[((current ?? -1) + 1) % waiting.count]
    }

    static func waitingStates(in items: [SidebarAgentItem]) -> [WorkspaceID: AttentionTone] {
        items.filter(\.isWaiting).reduce(into: [:]) { states, item in
            guard let workspace = item.place.workspace, states[workspace] != .blocked else { return }
            states[workspace] = item.state
        }
    }

    // The generic chip cannot say which agent it is, so the picker and VoiceOver name it unless the title already is it.
    static func agentLabel(name: String?, title: String, process: ProcessIcon) -> String? {
        guard let name, process == .unknownAgent, name != title else { return nil }
        return name
    }
}

final class SidebarAgentRow: SidebarJumpRow {
    private let stateGlyph: AgentStateGlyph
    private var item: SidebarAgentItem?
    var isShown = false {
        didSet {
            guard isShown != oldValue, let item else { return }
            renderContent(item)
            announce(item)
        }
    }
    private lazy var heightPin = heightAnchor.constraint(equalToConstant: Self.height)

    static let height: CGFloat = ChromeMetrics.Height.xl
    private static let jumpHint = "Jump to agent"
    private static let processJumpHint = "Jump to process"

    init(onActivate: @escaping () -> Void) {
        let glyph = AgentStateGlyph()
        stateGlyph = glyph
        super.init(accessories: [glyph], tooltip: Self.jumpHint, onActivate: onActivate)

        heightPin.isActive = true
        centerOnTitleLine(stateGlyph.marks)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func render(_ item: SidebarAgentItem) {
        guard item != self.item else { return }
        self.item = item
        renderContent(item)
        tooltip?.label = item.message ?? Self.hint(for: item.role)
        tooltip?.style = item.message == nil ? .line : .paragraph
        tooltip?.relabel(from: self)
        announce(item)
        let speaks = [
            Self.spokenProgram(item), item.showsState ? item.state.accessibilityName : nil, item.detail,
            item.offlineState?.word, item.startedBy.map { "started by \($0)" },
        ]
        setAccessibilityValue(speaks.compactMap { $0 }.joined(separator: ", "))
        stateGlyph.show(item.state)
    }

    private func renderContent(_ item: SidebarAgentItem) {
        stateGlyph.isHidden = !item.showsState
        let ink: ChromeTheme.InkLevel = item.offlineState != nil ? .faint : isShown ? .normal : .subtle
        let process = ink == .faint ? item.process.faded : item.process
        switch item.role {
        case .agent:
            render(
                Content(
                    title: item.summary, subtitle: item.detail, leading: .process(process), ink: ink,
                    leadingOnTitleLine: true, trimsSubtitleDescent: true))
        case .helper, .process:
            render(
                Content(
                    title: item.summary, leading: .process(process), ink: ink,
                    nesting: .underTitle(levels: item.level)))
        }
        pinHeight()
    }

    private func pinHeight() {
        heightPin.constant = item?.role == .agent ? Self.height - trimmedSubtitleDescent : ChromeMetrics.Height.control
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        pinHeight()
    }

    // The chip names the program only to the eye, since the row is the one accessibility element.
    private static func spokenProgram(_ item: SidebarAgentItem) -> String? {
        if item.process == .unknownAgent { return item.agentLabel }
        return item.process.name == item.summary ? nil : item.process.name
    }

    private static func hint(for role: SidebarAgentItem.Role) -> String {
        if case .process = role { return processJumpHint }
        return jumpHint
    }

    var canClose: Bool { item?.canClose == true }

    var itemForTesting: SidebarAgentItem? { item }

    override func reapplyTheme() {
        if let item {
            renderContent(item)
            announce(item)
        }
        super.reapplyTheme()
    }

    // `render` labels the row with its title, the summary, which cuts a multi-sentence message short.
    private func announce(_ item: SidebarAgentItem) {
        setAccessibilityLabel(item.message.map { "\(item.summary), \($0)" } ?? item.summary)
        setAccessibilitySelected(isShown)
    }
}
