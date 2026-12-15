import Foundation
import Testing
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
struct PageStoreTests {
    @Test func defaultAndRemoteUserStoresKeepTheirIdentifiers() {
        #expect(PageStore.identifier(machine: nil, agentPane: nil) == nil)
        #expect(
            PageStore.identifier(machine: "air", agentPane: nil)
                == UUID(uuidString: "A5AFBE3E-9834-8461-A085-F3430B73DA4F"))
    }

    @Test func machineAndAgentIdentifyPersistentStores() {
        let localAgent = PageStore.identifier(machine: nil, agentPane: 9)
        let localOtherAgent = PageStore.identifier(machine: nil, agentPane: 14)
        let remoteAgent = PageStore.identifier(machine: "air", agentPane: 9)
        let remoteOtherAgent = PageStore.identifier(machine: "air", agentPane: 14)
        let otherMachineAgent = PageStore.identifier(machine: "mini", agentPane: 9)
        let remoteUser = PageStore.identifier(machine: "air", agentPane: nil)
        let stores = [localAgent, localOtherAgent, remoteAgent, remoteOtherAgent, otherMachineAgent, remoteUser]
        #expect(stores.compactMap { $0 }.count == stores.count)
        #expect(Set(stores).count == stores.count)
        #expect(localAgent == PageStore.identifier(machine: nil, agentPane: 9))
        #expect(remoteAgent == PageStore.identifier(machine: "air", agentPane: 9))
    }
}
