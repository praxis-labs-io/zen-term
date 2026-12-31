import Foundation
import Testing
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
struct PageStoreTests {
    @Test func defaultAndRemoteUserStoresKeepTheirIdentifiers() {
        #expect(PageStore.identifier(machine: nil, agentID: nil) == nil)
        #expect(
            PageStore.identifier(machine: "air", agentID: nil)
                == UUID(uuidString: "A5AFBE3E-9834-8461-A085-F3430B73DA4F"))
    }

    // A changed identifier is a new, empty store, which signs everyone out of every site.
    @Test(
        arguments: [
            ("omakase-desk", nil, "AF8CA021-FD47-8D09-AE3E-286ED552C814"),
            (nil, "server:abc/t7", "301EC7A4-B0DB-85BA-96CB-E6BC0FE73B5E"),
            ("air", "server:abc/t7", "38D33AC9-9344-835F-A712-D37B5A0EEA5F"),
            (nil, "app:1E1B2C3D-0000-4000-8000-000000000000:12", "5C705117-101D-8D02-A5FB-5C0A34A18C1B"),
            (nil, "\u{e9}", "D8E9ABEF-1760-86BB-B9AE-5991530B3487"),
        ] as [(String?, String?, String)])
    func everyStoreKeepsItsIdentifier(machine: String?, agentID: String?, identifier: String) {
        #expect(PageStore.identifier(machine: machine, agentID: agentID) == UUID(uuidString: identifier))
    }

    @Test func machineAndAgentIdentifyPersistentStores() {
        let localAgent = PageStore.identifier(machine: nil, agentID: "server/t9")
        let localOtherAgent = PageStore.identifier(machine: nil, agentID: "server/t14")
        let remoteAgent = PageStore.identifier(machine: "air", agentID: "server/t9")
        let remoteOtherAgent = PageStore.identifier(machine: "air", agentID: "server/t14")
        let otherMachineAgent = PageStore.identifier(machine: "mini", agentID: "server/t9")
        let otherServerAgent = PageStore.identifier(machine: "air", agentID: "other-server/t9")
        let remoteUser = PageStore.identifier(machine: "air", agentID: nil)
        let stores = [
            localAgent, localOtherAgent, remoteAgent, remoteOtherAgent, otherMachineAgent, otherServerAgent, remoteUser,
        ]
        #expect(stores.compactMap { $0 }.count == stores.count)
        #expect(Set(stores).count == stores.count)
        #expect(localAgent == PageStore.identifier(machine: nil, agentID: "server/t9"))
        #expect(remoteAgent == PageStore.identifier(machine: "air", agentID: "server/t9"))
    }
}
