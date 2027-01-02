import ServerKit

struct AwakeAnswer: Encodable, Equatable {
    struct Hold: Encodable, Equatable {
        let pane: String
        let name: String?
        let remaining: Int?
    }

    let on: Bool
    let pane: Hold?
    let panes: [Hold]
    let batteryStop: Int?

    init(_ awake: ServerAwake, caller: String?) {
        panes = awake.holds.map { Hold(pane: $0.terminal, name: $0.name, remaining: $0.remaining) }
        on = !panes.isEmpty
        pane = panes.first { $0.pane == caller }
        batteryStop = awake.batteryStop
    }
}
