import Foundation

/// An address an agent sent a page to, with an id of its own, so the page's copy on another Mac loads it once and
/// the same address sent again counts as a new navigation.
public struct PageAgentNavigation: Equatable, Sendable {
    public let id: UUID
    public let url: URL

    public init(id: UUID = UUID(), url: URL) {
        self.id = id
        self.url = url
    }
}
