package import ZenTermCore

extension ControlTarget {
    package var found: Result<Int, ControlError> {
        switch self {
        case .found(let index): .success(Int(index))
        case .refused(let refusal): .failure(ControlError(refusal))
        }
    }
}

extension ControlError {
    package init(_ refusal: TargetRefusal) {
        self.init(ControlErrorCode(rawValue: refusal.code) ?? .refused, refusal.message)
    }
}

extension ControlAddress.Pane {
    package var target: PaneAddress {
        switch self {
        case .token(let token): .token(Int64(token))
        case .name(let name): .name(name)
        }
    }
}
