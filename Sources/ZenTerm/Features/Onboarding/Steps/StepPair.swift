import AppKit

final class StepPair {
    let idea: StepCard
    let piece: StepCard
    private let ideaView: StepIdeaView

    init(_ idea: StepIdea, piece: NSView) {
        ideaView = StepIdeaView(idea)
        self.idea = StepCard(content: ideaView, tile: ideaView.tile)
        self.piece = StepCard(content: piece)
    }

    func setText(_ text: String) { ideaView.setText(text) }

    var cards: [StepCard] { [idea, piece] }

    func place(_ layout: StepLayout) {
        idea.frame = layout.idea
        piece.frame = layout.piece
    }

    // The card on the side the pair comes from follows the other, so the two never cross.
    func arrive(_ turn: Motion.Steps.Turn) {
        idea.arrive(turn, order: turn == .on ? 0 : 1)
        piece.arrive(turn, order: turn == .on ? 1 : 0)
    }
}
