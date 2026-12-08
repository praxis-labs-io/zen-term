import Foundation

nonisolated enum Machine: Hashable, Sendable {
    case thisMac
    case remote(String)
}
