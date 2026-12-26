import Foundation

enum PowerHeld: Equatable {
    case nothing, mac, macAndDisplay
}

protocol PowerAssertions: AnyObject {
    func hold(keepingDisplayOn: Bool) -> PowerHeld
    func release()
}
