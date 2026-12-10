import Foundation

// The only trace of a card still loading: stops a second press presenting twice, or a late load presenting after Esc.
struct PendingModal {
    var kind: ModalKind? { didSet { read = nil } }
    var read: GitRepoStatus.RefreshToken? { didSet { oldValue?.cancel() } }
}
