import Foundation

// How long a dropped link holds a pane's typing, on a timer a test can hold still.
struct InputCutoff {
    // Two minutes of typing into a pane that cannot answer is still one intent; past that it would land as a surprise.
    var delay: TimeInterval = 120
    var timer: (TimeInterval, @escaping () -> Void) -> Void = { delay, fire in
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { fire() }
    }

    func arm(_ fire: @escaping () -> Void) { timer(delay, fire) }
}
