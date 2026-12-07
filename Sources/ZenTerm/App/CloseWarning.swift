enum CloseWarning {
    enum LoginTarget: String { case pane, drawer, tab }

    enum Subject: Equatable {
        case pane, drawer, float, tab, window
        case workspace(String)
        case lastPane(running: Bool)
        case lastTab(running: Bool)
        case lastWorkspace(running: Bool)
        case login(host: String, closing: LoginTarget)

        var title: String {
            switch self {
            case .pane: return "Close Pane"
            case .drawer: return "Close Drawer"
            case .float: return "Close Float"
            case .tab: return "Close Tab"
            case .workspace: return "Close Workspace"
            case .window, .lastPane, .lastTab, .lastWorkspace: return "Close Window"
            case .login(_, let target): return "Close \(target.rawValue.capitalized)"
            }
        }

        fileprivate var consequence: String {
            switch self {
            case .pane: return "Closing this pane will stop the process running in it"
            case .drawer: return "Closing this drawer will stop the process running in it"
            case .float: return "Closing this float will stop the process running in it"
            case .tab: return "Closing this tab will stop everything running in it"
            case .window: return "Closing this window will stop everything running in it"
            case .workspace(let name): return "Closing \(name) will stop everything running in it"
            case .lastPane(let running):
                return "Closing this pane will close the window"
                    + (running ? " and stop everything running in it" : "")
            case .lastTab(let running):
                return "Closing this tab will close the window"
                    + (running ? " and stop everything running in it" : "")
            case .lastWorkspace(let running):
                return "Closing this workspace will close the window"
                    + (running ? " and stop everything running in it" : "")
            case .login(let host, let target):
                return "Closing this \(target.rawValue) will stop connecting to \(host) and close its tabs"
            }
        }
    }

    static func prompt(closing subject: Subject, naming names: [String], closingOtherWindows others: Int = 0)
        -> ConfirmPrompt
    {
        ConfirmPrompt(
            title: subject.title,
            body: .message(message(closing: subject, naming: names, closingOtherWindows: others)),
            confirmLabel: "Close", start: .onConfirm)
    }

    static func quit(tabCount: Int, windowCount: Int, naming names: [String]) -> ConfirmPrompt {
        let tabs = tabCount == 1 ? "1 tab" : "\(tabCount) tabs"
        let consequence: String
        switch (windowCount > 1, tabCount) {
        case (true, 0):
            consequence = "Quitting will close \(windowCount) windows and stop everything running in them"
        case (true, _):
            consequence = "Quitting will close \(tabs) in \(windowCount) windows and stop everything running in them"
        case (false, 0):
            consequence = "Quitting will close the window and stop everything running in it"
        case (false, 1):
            consequence = "Quitting will close your tab and stop everything running in it"
        case (false, _):
            consequence = "Quitting will close all \(tabs) and stop everything running in them"
        }
        return ConfirmPrompt(
            title: "Quit ZenTerm", body: .message(sentence(consequence, naming: names)), confirmLabel: "Quit",
            start: .onConfirm)
    }

    // Only SSH host panes and tool floats run outside ZenTerm Server, so they are all a persistent quit stops.
    static let quitKeepingServerPanes = ConfirmPrompt(
        title: "Quit ZenTerm",
        body: .message(stopsOutsideServer("Quitting") + " " + keepsRunning),
        confirmLabel: "Quit", start: .onConfirm)

    static let quitEndingPrograms = ConfirmPrompt(
        title: "Quit and End Programs",
        body: .message(
            "Quitting will end every program ZenTerm runs, in open windows and in the background. "
                + "The next launch opens a new window. Workspace tabs reopen and run their commands again."),
        confirmLabel: "Quit and End Programs")

    static func closeKeepingServerPanes(pointsToMenuBar: Bool) -> ConfirmPrompt {
        let message = stopsOutsideServer("Closing this window") + " " + keepsRunning
        return ConfirmPrompt(
            title: "Close Window", body: .message(pointsToMenuBar ? message + " " + findThem : message),
            confirmLabel: "Close", start: .onConfirm)
    }

    static let firstCloseKeepingPrograms = ConfirmPrompt(
        title: "Close Window",
        body: .message("Your programs keep running in ZenTerm Server after this window closes. " + findThem),
        confirmLabel: "Close", start: .onConfirm)

    private static let findThem = "Open ZenTerm from the menu bar to get back to them."

    private static func stopsOutsideServer(_ action: String) -> String {
        action + " will stop everything running in SSH host panes and tool floats."
    }

    private static let keepsRunning = "Your other programs keep running in ZenTerm Server."

    static func drawerName(_ edge: DrawerEdge) -> String {
        switch edge {
        case .bottom: return "the bottom drawer"
        case .right: return "the right drawer"
        }
    }

    static func message(closing subject: Subject, naming names: [String], closingOtherWindows others: Int = 0)
        -> String
    {
        let named = sentence(subject.consequence, naming: names)
        switch others {
        case 0: return named
        case 1: return named + " It also closes another window."
        default: return named + " It also closes \(others) other windows."
        }
    }

    private static func sentence(_ consequence: String, naming names: [String]) -> String {
        names.isEmpty ? consequence + "." : consequence + ", including " + list(names) + "."
    }

    static func list(_ names: [String]) -> String {
        guard let last = names.last else { return "" }
        guard names.count > 1 else { return last }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }
}
