import ZenTermCore

// The core's close and quit warnings as the prompts a confirm card draws.
enum CloseWarning {
    static let closeOtherTabsTitle = "Close Other Tabs"

    static func prompt(for facts: CloseFacts) -> ConfirmPrompt? {
        closeConsequences(facts: facts).map { prompt(closeWarningText(consequences: $0)) }
    }

    static func prompt(
        closing subject: CloseSubject, naming names: [String] = [], alsoClosing closed: [String] = [],
        closingOtherWindows others: Int = 0
    ) -> ConfirmPrompt {
        prompt(
            closeWarningText(
                consequences: CloseConsequences(
                    subject: subject, stops: names, alsoCloses: closed, otherWindows: UInt32(others))))
    }

    static func quit(tabCount: Int, windowCount: Int, naming names: [String]) -> ConfirmPrompt {
        prompt(quitWarningText(tabs: UInt32(tabCount), windows: UInt32(windowCount), names: names))
    }

    // Ending every program cannot be undone, so Return there answers nothing.
    static func prompt(keeping leaving: KeptPrograms) -> ConfirmPrompt {
        prompt(keptProgramsText(leaving: leaving), start: leaving == .quitEndingThem ? .unfocused : .onConfirm)
    }

    private static func prompt(_ text: WarningText, start: ConfirmPrompt.Start = .onConfirm) -> ConfirmPrompt {
        ConfirmPrompt(title: text.title, body: .message(text.message), confirmLabel: text.confirm, start: start)
    }

    static func paneName(_ pane: PaneHandle) -> String {
        let title =
            switch pane.content {
            case .terminal(let surface): surface.title
            case .page(let page): page.title
            }
        return stoppedPaneName(
            name: pane.record.name, place: pane.location.familyPlace, title: title, token: Int64(pane.token))
    }

    nonisolated static func drawerName(_ edge: DrawerEdge) -> String {
        stoppedPaneName(name: nil, place: edge.familyPlace, title: "", token: 0)
    }
}

extension DrawerEdge {
    nonisolated fileprivate var familyPlace: FamilyPlace {
        switch self {
        case .bottom: .bottomDrawer
        case .right: .rightDrawer
        }
    }
}

extension PaneHandle.Location {
    var familyPlace: FamilyPlace {
        switch self {
        case .tree: .tree
        case .drawer(let edge): edge.familyPlace
        case .float: .float
        case .scratch: .scratch
        }
    }
}
