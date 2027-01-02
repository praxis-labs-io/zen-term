import AppKit

struct PaneFlightInput {
    private var blockedButtons: Set<Int> = []
    private var blocksScrollSequence = false
    private var waitsForScrollStart = false

    // When the drawn and settled cards differ, stop the gesture rather than press another card.
    mutating func blocks(_ event: NSEvent, settle: () -> Bool) -> Bool {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            return press(event.buttonNumber, ambiguous: settle())
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            return drag(event.buttonNumber)
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            return release(event.buttonNumber)
        case .scrollWheel:
            return scroll(phase: event.phase, momentum: event.momentumPhase, ambiguous: settle())
        default:
            return false
        }
    }

    mutating func press(_ button: Int, ambiguous: Bool) -> Bool {
        if ambiguous { blockedButtons.insert(button) } else { blockedButtons.remove(button) }
        return ambiguous
    }

    func drag(_ button: Int) -> Bool { blockedButtons.contains(button) }

    mutating func release(_ button: Int) -> Bool { blockedButtons.remove(button) != nil }

    mutating func scroll(phase: NSEvent.Phase, momentum: NSEvent.Phase, ambiguous: Bool) -> Bool {
        if phase.isEmpty && momentum.isEmpty { return ambiguous }
        if phase.contains(.mayBegin) {
            blocksScrollSequence = ambiguous
            waitsForScrollStart = true
        } else {
            if phase.contains(.began), !waitsForScrollStart { blocksScrollSequence = false }
            if !phase.isEmpty { waitsForScrollStart = false }
            if ambiguous { blocksScrollSequence = true }
        }
        return blocksScrollSequence
    }

    static func disagrees(at point: CGPoint, settled: [Int: CGRect], drawn: [Int: CGRect]) -> Bool {
        func hits(_ cards: [Int: CGRect]) -> [Int: CGPoint] {
            cards.compactMapValues { frame in
                guard frame.contains(point), !frame.isEmpty else { return nil }
                return CGPoint(x: (point.x - frame.minX) / frame.width, y: (point.y - frame.minY) / frame.height)
            }
        }
        return hits(settled) != hits(drawn)
    }
}
