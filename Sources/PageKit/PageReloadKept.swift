import Foundation

// What the reload for a changed file puts back in the new document: the scroll offset, and the fields the person
// changed with the one holding focus, as the JSON `PageFieldCarry` reads and restores.
struct PageReloadKept: Sendable, Equatable {
    var offset: CGPoint?
    var fields: String?

    var isEmpty: Bool { offset == nil && fields == nil }
}

// A served page's answer to a change in one of its files.
enum PageChangeAnswer: Sendable, Equatable {
    // The page canceled `zenchange`, so it reads the change itself and nothing reloads.
    case taken
    case reload(PageReloadKept)

    init(_ result: Any?) {
        let answer = result as? [String: Any] ?? [:]
        guard answer["taken"] as? Bool != true else {
            self = .taken
            return
        }
        let scroll = answer["scroll"] as? [Double] ?? []
        self = .reload(
            PageReloadKept(
                offset: scroll.count == 2 ? CGPoint(x: scroll[0], y: scroll[1]) : nil,
                fields: answer["fields"] as? String))
    }
}
