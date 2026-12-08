import AppKit

// What a window shows of the update flow: the sidebar card, the collapsed sidebar's button and the notes page.
@MainActor
protocol UpdateDisplay: AnyObject {
    var updateCard: UpdateCardView? { get }
    func showUpdateCard(_ card: UpdateCardView?)
    func showCollapsedUpdateStatus(_ state: UpdateCardView.State?)
    var updateNotes: UpdateNotesOverlay? { get }
    func presentUpdateNotes(_ overlay: UpdateNotesOverlay)
    func closeUpdateNotes()
}
