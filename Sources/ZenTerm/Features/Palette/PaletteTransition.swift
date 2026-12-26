import AppKit

// The rows arriving as a panel opens, until they land or a key, a scroll or a query settles them.
final class PaletteTransition {
    // Weak, so a row that a reload removes mid-arrival goes with the list that dropped it.
    private let arrivals = NSHashTable<NSView>.weakObjects()
    var arriving: [NSView] { arrivals.allObjects }

    func open(_ views: [NSView]) {
        arrivals.removeAllObjects()
        for (order, view) in views.enumerated() {
            arrivals.add(view)
            Motion.Palette.arrive(view, order: order)
        }
    }

    func settle() {
        for view in arriving { Motion.Palette.settle(view) }
        arrivals.removeAllObjects()
    }
}
