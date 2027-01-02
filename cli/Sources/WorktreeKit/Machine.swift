import Foundation

public nonisolated enum Machine: Hashable, Sendable {
    case thisMac
    case remote(String)

    public var name: String {
        switch self {
        case .thisMac: "this Mac"
        case .remote(let name): name
        }
    }
}
