import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct LayoutCopiesTests {
    private let defaults: UserDefaults

    init() throws {
        let suite = "LayoutCopiesTests-\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    private func copy(_ id: String, _ name: String, version: UInt64) -> LayoutCopies.Copy {
        LayoutCopies.Copy(machineID: id, machine: name, version: version, json: Data("{}".utf8))
    }

    @Test func eachMachineKeepsOneCopy_byItsIdAcrossARename_inTheOrderFirstKept() {
        let copies = LayoutCopies(defaults: defaults)

        copies.keep(copy("1", "air", version: 1))
        copies.keep(copy("2", "pro", version: 4))
        copies.keep(copy("1", "air2", version: 2))

        #expect(LayoutCopies(defaults: defaults).all == [copy("1", "air2", version: 2), copy("2", "pro", version: 4)])
    }

    @Test func aRemovedMachinesCopyGoes_andARenamedOneTakesItsCurrentName() {
        let copies = LayoutCopies(defaults: defaults)
        copies.keep(copy("1", "air", version: 1))
        copies.keep(copy("2", "pro", version: 4))

        copies.reconcile(names: ["1": "laptop"])

        #expect(copies.all == [copy("1", "laptop", version: 1)])
    }
}
