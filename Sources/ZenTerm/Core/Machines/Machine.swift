import Foundation

nonisolated enum Machine: Hashable, Sendable {
    case thisMac
    case remote(String)

    var name: String {
        switch self {
        case .thisMac: "this Mac"
        case .remote(let name): name
        }
    }
}
