import ControlProtocol
import TabKit
import TerminalKit
import ZenTermCore

// The open panes a zen command can name, in the order the core looks through them.
@MainActor
struct OpenPanes {
    typealias Place = (window: WindowController, tab: TabID, pane: PaneHandle)

    private let places: [Place]
    private let listed: [TargetPane]

    init(
        in windows: [WindowController], caller: ControlCaller?,
        address: (TerminalSurface) -> String? = { _ in nil }
    ) {
        places = windows.flatMap { window in
            window.terminals().map { (window, $0.tab, $0.pane) } + window.pages().map { (window, $0.tab, $0.page) }
        }
        listed = places.map { _, _, pane in
            TargetPane(
                token: Int64(pane.token), address: pane.surface.flatMap(address), name: pane.record.name,
                startedByCaller: caller?.pane.map { $0 == pane.record.parent } ?? false, page: pane.pageOwner)
        }
    }

    func terminal(_ address: ControlAddress.Pane, for cmd: ControlCommand) -> Result<Place, ControlError> {
        controlPaneTarget(address: address.target, panes: listed, onlyCallers: cmd == .paneClose).found.map {
            places[$0]
        }
    }

    func page(_ address: ControlAddress.Pane, for cmd: ControlCommand, reach: PageReach?) -> PagePlace? {
        controlPageTarget(command: cmd.rawValue, address: Self.page(address), panes: listed, reach: reach)
            .map { places[Int($0)] }.flatMap { PagePlace(window: $0.window, tab: $0.tab, pane: $0.pane) }
    }

    func pageRefusal(
        _ address: ControlAddress.Pane, for cmd: ControlCommand, reach: PageReach?, callersMachine: String?
    ) -> ControlError? {
        controlPageTargetRefusal(
            command: cmd.rawValue, address: Self.page(address), panes: listed, reach: reach,
            callersMachine: callersMachine
        ).map(ControlError.init)
    }

    // A signed number reads as a page's token.
    private static func page(_ address: ControlAddress.Pane) -> PaneAddress {
        if case .name(let name) = address, let token = Int64(name) { return .token(token) }
        return address.target
    }
}

extension PaneHandle {
    var pageOwner: PageOwner? {
        page.map { PageOwner(agent: $0.agentID, opener: record.parent.map(Int64.init)) }
    }
}
