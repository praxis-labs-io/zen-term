import SwiftUI

/// The text and pictures of one message. Each message has its own, so a keyboard that finishes a word after the tap on Send writes to
/// one that is gone.
@MainActor @Observable
final class Draft: Identifiable {
    var text: String
    var pictures: [Picture] = []
    /// The pictures that were picked and that the phone is still fetching.
    var awaited: [UUID] = []
    /// What was picked for it so far, in that order. A picture has the ID of its pick.
    private var order: [UUID] = []
    /// Whether the keyboard opens for it, as it does for a message that came back to be edited.
    let opensKeyboard: Bool

    init(_ text: String = "", opensKeyboard: Bool = false) {
        self.text = text
        self.opensKeyboard = opensKeyboard
    }

    /// Whether nothing is here to send, though a picture may be on its way.
    var isEmpty: Bool { text.allSatisfy(\.isWhitespace) && pictures.isEmpty }
    var isBlank: Bool { isEmpty && awaited.isEmpty }

    func expect(_ picks: [UUID]) {
        awaited += picks
        order += picks
    }

    /// Puts a picture where it was picked, whichever came first.
    func add(_ picture: Picture) {
        let later = order.drop { $0 != picture.id }
        pictures.insert(picture, at: pictures.firstIndex { later.contains($0.id) } ?? pictures.endIndex)
    }

    /// Puts what was written since after a message that came back.
    func takeOn(_ later: Draft) {
        text = [text, later.text].filter { !$0.isEmpty }.joined(separator: "\n")
        pictures += later.pictures
        awaited += later.awaited
        order += later.order
    }
}
