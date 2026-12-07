import ControlProtocol

extension ControlError {
    static let noWindow = ControlError(.notFound, "No ZenTerm window is open.")
}
