import ControlProtocol

import enum ZenTermCore.PageContainer
import struct ZenTermCore.PageOwner
import enum ZenTermCore.PagePlaceRefusal
import struct ZenTermCore.PageReach
import struct ZenTermCore.PageReplacementFacts
import func ZenTermCore.pageReplacementRefusal

// Whether a page may take the place of the pane a drawer or Scratch holds. Both follow one rule, the core's.
struct PageReplacement {
    let held: Int
    // Who opened the page held there, nil when it holds a terminal.
    let owner: PageOwner?
    let container: SinglePaneContainer
    let request: ControlRequest

    func refusal(reach: PageReach?, inCallersTab: Bool, stakes: () -> CloseStakes?) -> ControlError? {
        let caller = request.caller
        let closing = stakes()
        let facts = PageReplacementFacts(
            container: container.place, held: Int64(held), holdsPage: owner != nil,
            opener: owner?.opener, caller: caller?.pane.map(Int64.init),
            callerIsRemote: caller?.terminal != nil, namesPane: request.args.pane != nil,
            reachRefuses: owner.map { reach?.refuses(.paneClose, pageOf: $0) == true } ?? false,
            inCallersTab: inCallersTab,
            force: request.args.force == true, needsForce: closing?.needsForce == true)
        switch pageReplacementRefusal(facts: facts) {
        case nil:
            return nil
        case .programRuns:
            return closing?.refusal(closing: container.name)
        case .refused(let code, let message):
            return ControlError(ControlErrorCode(rawValue: code) ?? .refused, message)
        }
    }
}

extension SinglePaneContainer {
    fileprivate var place: PageContainer {
        switch drawer {
        case .bottom?: .bottomDrawer
        case .right?: .rightDrawer
        case nil: .scratch
        }
    }
}
