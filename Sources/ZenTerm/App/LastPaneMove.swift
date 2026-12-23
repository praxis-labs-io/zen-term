// What moving a tab's only tiled pane, with nothing swapped back, does to the tab it leaves.
enum LastPaneMove: Equatable {
    case keepsTab
    case closesTab
    case refused

    static func outcome(toNewTabBeside: Bool, closingStopsSomething: Bool) -> LastPaneMove {
        if closingStopsSomething { return .keepsTab }
        return toNewTabBeside ? .refused : .closesTab
    }
}
