import Foundation

@MainActor
enum WarningProbe {
    static var count = 0

    static func read() {
        DispatchQueue.global().async { precondition(count < 1) }
    }
}
