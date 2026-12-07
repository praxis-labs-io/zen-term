import AppKit

// AppKit keeps the last dequeued event as `currentEvent`, and the chrome reads its modifiers, so a test's ⌘ key outlives it.
@MainActor
public func resetCurrentEvent() {
    guard NSApp.currentEvent != nil,
        let neutral = NSEvent.otherEvent(
            with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, subtype: 0, data1: 0, data2: 0)
    else { return }
    NSApp.postEvent(neutral, atStart: true)
    _ = NSApp.nextEvent(matching: .applicationDefined, until: nil, inMode: .default, dequeue: true)
}
