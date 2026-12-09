import ControlProtocol
import Foundation
import LayoutKit
import ServerKit

// A tab or workspace rename while no app answers: a write of the one name to the layout document that holds it.
enum ServerRename {
    static func tab(_ address: String?, to title: String, through server: MachineServer) async throws(ZenFailure) {
        try await server.call { connection in
            let place = try await ServerLayout.read(connection, caller: server.caller).tab(address)
            try await LayoutStore.on(place.machine, connection).change(gone: "That tab is gone.") {
                $0.renamingTab(place.tab.key, to: title)
            }
        }
    }

    static func workspace(_ address: String?, to title: String, through server: MachineServer) async throws(ZenFailure)
    {
        try await server.call { connection in
            let place = try await ServerLayout.read(connection, caller: server.caller).workspace(address)
            try await LayoutStore.on(place.machine, connection).change(gone: "That workspace is gone.") {
                $0.renamingWorkspace(place.workspace.key, to: title)
            }
        }
    }
}
