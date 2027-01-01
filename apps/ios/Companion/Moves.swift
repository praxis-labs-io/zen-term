import SwiftUI

extension View {
    /// Moves what changes along with `value`, and changes it at once under Reduce Motion.
    func moves(with value: some Equatable) -> some View { modifier(Moves(value: value)) }
}

private struct Moves<Value: Equatable>: ViewModifier {
    let value: Value

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(.move(unless: reduceMotion), value: value)
    }
}

extension Animation {
    /// How things move here, for a change that what is around it has to follow.
    static func move(unless isReduced: Bool) -> Animation? { isReduced ? nil : .smooth(duration: 0.28) }
}

extension AnyTransition {
    /// For something new at the end of a list. It leaves at once, since what takes its place is already there.
    static var arrives: AnyTransition {
        .asymmetric(insertion: .opacity.combined(with: .offset(y: 16)), removal: .identity)
    }

    /// For a message, which can go back to where it was typed.
    static var comesAndGoes: AnyTransition { .opacity.combined(with: .offset(y: 16)) }
}
