import ControlProtocol
import Foundation
import ServerKit

// The line a prompt hook adds when the person types from another machine than the one its session was last told,
// read with plain socket calls that never start a server.
struct MachineSwitch {
    typealias Call = (_ method: String, _ params: [String: Any]) throws -> Data

    let call: Call
    let told: ToldMachines

    static let unnamed = "a machine zen has no name for"

    // Nil when nothing changed, when no machine is known, and when the server is too old, slow or gone. A call that
    // fails leaves the record as it was, so the next prompt names the switch.
    func line(terminal: String, session: String) -> String? {
        guard let reply = try? call("terminal.get", ["terminal": terminal]),
            let typed = Self.lastTypedMachine(in: reply)
        else { return nil }
        let before = told.machine(told: session)
        guard before != typed else { return nil }
        guard let before else {
            told.remember(typed, told: session)
            return nil
        }
        guard let layout = try? layout() else { return nil }
        told.remember(typed, told: session)
        return Self.text(
            now: layout.live.machineName(ofServer: typed, here: layout.here),
            before: layout.live.machineName(ofServer: before, here: layout.here))
    }

    static func text(now: String?, before: String?) -> String {
        let was = before.map { ", not `\(AgentContext.quotable($0))`" } ?? ""
        guard let now else {
            return
                "The person now types from \(unnamed)\(was). Ask which machine it is before you open a page or give steps."
        }
        let machine = AgentContext.quotable(now)
        return "The person now types from the machine `\(machine)`\(was). Open pages and give steps for `\(machine)`."
    }

    static func lastTypedMachine(in reply: Data) -> String? {
        let terminal = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any]
        return (terminal?["last_typed"] as? [String: Any])?["machine"] as? String
    }

    private func layout() throws -> (live: ServerLayout, here: String?) {
        let status = (try JSONSerialization.jsonObject(with: call("server.status", [:])) as? [String: Any])?["core"]
        let core = status as? [String: Any]
        let listed = try JSONSerialization.jsonObject(with: call("machine.list", [:])) as? [String: Any]
        let live = ServerLayout(
            terminals: [], machines: ServerMachine.list(listed?["machines"]), documents: [], caller: nil,
            core: core?["id"] as? String)
        return (live, core?["name"] as? String)
    }
}
