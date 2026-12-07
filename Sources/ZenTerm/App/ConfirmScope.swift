import TabKit

enum ConfirmScope: Equatable {
    case showing
    case tab(TabID)
    case window
}
