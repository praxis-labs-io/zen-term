import ControlProtocol

nonisolated struct PaneRecord: Equatable {
    var name: String?
    var parent: Int?
    var firstTask: FirstTask?
    var outlivesParent = false
    var closesOnExit = false
}
