// libghostty gates mouse reports on an in-viewport position, so a pane retires its position when a cover takes the pointer.
struct PointerReportGate {
    enum Push: Equatable {
        case report
        case retire
    }

    // A cover arriving under a still pointer fires no event, so the first covered move is what retires the position.
    private(set) var holdsReportedPointer = false

    // Presses and releases are per button, so one release must not clear the ownership another press took.
    private var heldButtons: Set<Int> = []

    // AppKit sends a drag to the view its press landed on wherever the pointer goes, so a drag outruns a cover.
    mutating func move(overPane: @autoclosure () -> Bool, buttonsDown: Int) -> Push? {
        guard isDragging(buttonsDown: buttonsDown) || overPane() else { return retire() }
        holdsReportedPointer = true
        return .report
    }

    // A cover leaving under a still pointer fires no event either, so a press is where a retired position is recovered.
    mutating func press(_ button: Int, overPane: @autoclosure () -> Bool, buttonsDown: Int) -> Push? {
        let push = holdsReportedPointer ? nil : move(overPane: overPane(), buttonsDown: buttonsDown)
        heldButtons.insert(button)
        return push
    }

    mutating func release(_ button: Int) { heldButtons.remove(button) }

    // Our tracking stands down with the app, so a drag ending after deactivation never gets its exit.
    mutating func settleSkippedExit(buttonsDown: Int, appIsActive: Bool) -> Push? {
        guard buttonsDown == 0, !appIsActive else { return nil }
        return retire()
    }

    mutating func exit(buttonsDown: Int) -> Push? {
        guard buttonsDown == 0 else { return nil }
        return retire()
    }

    // No drag exemption, and a live drag keeps the position it drags from, as `exit` keeps it.
    mutating func parked(overPane: Bool, buttonsDown: Int) -> Push? {
        if overPane {
            holdsReportedPointer = true
            return .report
        }
        guard buttonsDown == 0 else { return nil }
        return retire()
    }

    // Ownership alone would strand the gate open on a release this pane never saw, so live button state pairs with it.
    private func isDragging(buttonsDown: Int) -> Bool { !heldButtons.isEmpty && buttonsDown != 0 }

    private mutating func retire() -> Push? {
        guard holdsReportedPointer else { return nil }
        holdsReportedPointer = false
        return .retire
    }
}
