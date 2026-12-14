enum PageDownloadPolicy: Equatable {
    case block
    case automatic
    case confirm

    init(sourceIsMain: Bool, targetIsMain: Bool, requestedByApp: Bool) {
        if !sourceIsMain || !targetIsMain {
            self = .block
        } else if requestedByApp {
            self = .automatic
        } else {
            self = .confirm
        }
    }
}
