import ControlProtocol
import WorktreeKit

enum CloseWarning {
    enum Subject: Equatable {
        case pane(running: String?)
        case drawer(running: String?)
        case float(running: String?)
        case tab, window
        case workspace(String)
        case lastPane(running: Bool)
        case lastTab(running: Bool)
        case lastWorkspace(running: Bool)

        var title: String {
            switch self {
            case .pane: return "Close Pane"
            case .drawer: return "Close Drawer"
            case .float: return "Close Float"
            case .tab: return "Close Tab"
            case .workspace: return "Close Workspace"
            case .window, .lastPane, .lastTab, .lastWorkspace: return "Close Window"
            }
        }

        fileprivate var consequence: String {
            switch self {
            case .pane(let program): return Self.stopping(program, closing: "pane")
            case .drawer(let program): return Self.stopping(program, closing: "drawer")
            case .float(let program): return Self.stopping(program, closing: "float")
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
            }
        }

        fileprivate var namesProgram: Bool {
            switch self {
            case .pane(let program), .drawer(let program), .float(let program): return program != nil
            default: return false
            }
        }

        private static func stopping(_ program: String?, closing container: String) -> String {
            "Closing this \(container) will stop " + (program ?? "the process running in it")
        }
    }

    static func prompt(closing subject: Subject, naming names: [String] = [], closingOtherWindows others: Int = 0)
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

    // Only tool floats run outside ZenTerm Server, so they are all a persistent quit stops.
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
        action + " will stop everything running in tool floats."
    }

    private static let keepsRunning = "Your other programs keep running in ZenTerm Server."

    static func paneName(_ pane: PaneHandle) -> String {
        if let drawer = pane.drawer { return drawerName(drawer) }
        let title =
            switch pane.content {
            case .terminal(let surface): surface.title
            case .page(let page): page.title
            }
        return pane.record.name ?? (title.isEmpty ? "pane \(pane.token)" : title)
    }

    static func drawerName(_ edge: DrawerEdge) -> String {
        switch edge {
        case .bottom: return "the bottom drawer"
        case .right: return "the right drawer"
        }
    }

    static func message(closing subject: Subject, naming names: [String], closingOtherWindows others: Int = 0)
        -> String
    {
        let named =
            subject.namesProgram && !names.isEmpty
            ? subject.consequence + ". It also stops " + SpokenList.joined(unique(names)) + "."
            : sentence(subject.consequence, naming: names)
        switch others {
        case 0: return named
        case 1: return named + " It also closes another window."
        default: return named + " It also closes \(others) other windows."
        }
    }

    private static func sentence(_ consequence: String, naming names: [String]) -> String {
        names.isEmpty ? consequence + "." : consequence + ", including " + SpokenList.joined(unique(names)) + "."
    }

    private static func unique(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }
}
