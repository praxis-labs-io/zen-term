import TabKit

// What a confirm is about, which decides what besides its own buttons ends it.
enum ConfirmScope: Equatable {
    case showing
    case tab(TabID)
    case window
}
