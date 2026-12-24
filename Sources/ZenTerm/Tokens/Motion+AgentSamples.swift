import Foundation

extension Motion {
    // The agents example's own moves: to the waiting agent, and its notice coming and coming back.
    enum AgentSample {
        static let attentionMove: TimeInterval = 3.8
        static let noticeReplay: TimeInterval = 4.2
        static let delegate: TimeInterval = 6.5
        static let inspect: TimeInterval = 1
        static let report: TimeInterval = 4
        static let finishSpec: TimeInterval = 1.5
        static let block: TimeInterval = 1.25
        static var noticeEntrance: TimeInterval { delegate + inspect + report + finishSpec + block }
    }
}
