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

    static func detail(label: String?, machine: String? = nil, workspace: String) -> String {
        [label, machine, workspace].compactMap { $0 }.joined(separator: " · ")
    }

    var showsState: Bool {
        if case .process = role { return false }
        return true
    }

    // The generic chip cannot say which agent it is, so its name stays in words unless the title already is it.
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
        rendersForTesting += 1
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
        item.process == .unknownAgent || item.process.name == item.summary ? nil : item.process.name
    }

    private static func hint(for role: SidebarAgentItem.Role) -> String {
        if case .process = role { return processJumpHint }
        return jumpHint
    }

    var canClose: Bool { item?.canClose == true }

    var itemForTesting: SidebarAgentItem? { item }

    private(set) var rendersForTesting = 0

    var dotForTesting: StateDot { stateGlyph.dot }

    var isSpinningForTesting: Bool { stateGlyph.isSpinning }

    var summaryTextForTesting: String { content.title }

    var nestingLevelForTesting: Int {
        guard case .underTitle(let levels) = content.nesting else { return 0 }
        return levels
    }

    var leadingProcessForTesting: ProcessIcon? {
        guard case .process(let process, _) = content.leading else { return nil }
        return process
    }

    var showsStateForTesting: Bool { !stateGlyph.isHidden }

    var tooltipForTesting: String? { tooltip?.label }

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
