import SwiftUI

/// The text and pictures of one message. Each message has its own, so a keyboard that finishes a word after the tap on Send writes to
/// one that is gone.
@MainActor @Observable
final class Draft: Identifiable {
    var text: String
    var pictures: [Picture] = []
    /// The pictures that were picked and that the phone is still fetching.
    var awaited: [UUID] = []
    /// Whether the keyboard opens for it, as it does for a message that came back to be edited.
    let opensKeyboard: Bool

    init(_ text: String = "", opensKeyboard: Bool = false) {
        self.text = text
        self.opensKeyboard = opensKeyboard
    }

    var isBlank: Bool { text.allSatisfy(\.isWhitespace) && pictures.isEmpty && awaited.isEmpty }

    /// Puts what was written since after a message that came back.
    func takeOn(_ later: Draft) {
        text = [text, later.text].filter { !$0.isEmpty }.joined(separator: "\n")
        pictures += later.pictures
        awaited += later.awaited
    }
}
