import Foundation

extension Motion {
    // A machine emblem's choreography: its rain, and the settle into its answer.
    enum MachineConnect {
        static let rainSegment: TimeInterval = 2
        static let framesPerSecond: Double = 30
        static let letGoWindow: TimeInterval = 0.85
        static let dropGap: ClosedRange<TimeInterval> = 0.055...0.195
        static let dropRise: TimeInterval = 0.2
        static let cellFade: ClosedRange<TimeInterval> = 0.65...1.45
        static let colorCycle: TimeInterval = 1.35
        static let claimSpan: TimeInterval = 0.65
        static let settleUp: TimeInterval = 0.2
        static let settleDownLongest: TimeInterval = 0.9
        static let colorSettle: TimeInterval = 0.32
        static let reducedCrossfade: TimeInterval = 0.2
    }
}
