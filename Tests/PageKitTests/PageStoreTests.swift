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
