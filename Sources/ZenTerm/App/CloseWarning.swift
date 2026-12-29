import ControlProtocol
import WorktreeKit

enum CloseWarning {
    static let closeOtherTabsTitle = "Close Other Tabs"

    enum Subject: Equatable {
        case pane(running: String?)
        case idlePane
        case drawer(running: String?)
        case idleDrawer
        case float(running: String?)
        case idleFloat
        case tab(running: Bool)
        case otherTabs(running: Bool)
        case window(running: Bool)
        case workspace(String, running: Bool)
        case lastPane(running: Bool)
        case lastTab(running: Bool)
        case otherTabsAndWindow(running: Bool)
        case lastWorkspace(running: Bool)

        static var tab: Self { .tab(running: true) }
        static var window: Self { .window(running: true) }
        static func workspace(_ name: String) -> Self { .workspace(name, running: true) }

        static func closing(_ pane: PaneHandle?, isBusy: Bool, program: String?) -> Self {
            switch pane?.location {
            case .drawer: isBusy ? .drawer(running: program) : .idleDrawer
            case .float, .scratch: isBusy ? .float(running: program) : .idleFloat
            case .tree, nil: isBusy ? .pane(running: program) : .idlePane
            }
        }

        var title: String {
            switch self {
            case .pane, .idlePane: return "Close Pane"
            case .drawer, .idleDrawer: return "Close Drawer"
            case .float, .idleFloat: return "Close Float"
            case .tab: return "Close Tab"
            case .otherTabs: return CloseWarning.closeOtherTabsTitle
            case .workspace: return "Close Workspace"
            case .window, .lastPane, .lastTab, .otherTabsAndWindow, .lastWorkspace: return "Close Window"
            }
        }

        fileprivate var idleLabel: String? {
            switch self {
            case .idlePane: return "this pane"
            case .idleDrawer: return "this drawer"
            case .idleFloat: return "this float"
            case .tab(running: false): return "this tab"
            case .otherTabs(running: false): return "the other tabs"
            case .window(running: false): return "this window"
            case .workspace(let name, running: false): return name
            default: return nil
            }
        }

        fileprivate var isRunning: Bool {
            switch self {
            case .pane, .drawer, .float: return true
            case .idlePane, .idleDrawer, .idleFloat: return false
            case .tab(let running), .otherTabs(let running), .window(let running), .workspace(_, let running),
                .lastPane(let running), .lastTab(let running), .otherTabsAndWindow(let running),
                .lastWorkspace(let running):
                return running
            }
        }

        fileprivate var consequence: String {
            switch self {
            case .pane(let program): return Self.stopping(program, closing: "pane")
            case .drawer(let program): return Self.stopping(program, closing: "drawer")
            case .float(let program): return Self.stopping(program, closing: "float")
            case .idlePane: return "Closing this pane will close its child panes"
            case .idleDrawer: return "Closing this drawer will close its child panes"
            case .idleFloat: return "Closing this float will close its child panes"
            case .tab: return "Closing this tab will stop everything running in it"
            case .otherTabs: return "Closing the other tabs will stop everything running in them"
            case .window: return "Closing this window will stop everything running in it"
            case .workspace(let name, _): return "Closing \(name) will stop everything running in it"
            case .lastPane(let running):
                return "Closing this pane will close the window"
                    + (running ? " and stop everything running in it" : "")
            case .lastTab(let running):
                return "Closing this tab will close the window"
                    + (running ? " and stop everything running in it" : "")
            case .otherTabsAndWindow(let running):
                return "Closing the other tabs will close the window"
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

    static func prompt(
        closing subject: Subject, naming names: [String] = [], alsoClosing closed: [String] = [],
        closingOtherWindows others: Int = 0
    ) -> ConfirmPrompt {
        ConfirmPrompt(
            title: subject.title,
            body: .message(
                message(closing: subject, naming: names, alsoClosing: closed, closingOtherWindows: others)),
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
        if let name = pane.record.name, !name.isEmpty { return name }
        if let drawer = pane.drawer { return drawerName(drawer) }
        let title =
            switch pane.content {
            case .terminal(let surface): surface.title
            case .page(let page): page.title
            }
        return title.isEmpty ? "pane \(pane.token)" : title
    }

    nonisolated static func drawerName(_ edge: DrawerEdge) -> String {
        switch edge {
        case .bottom: return "the bottom drawer"
        case .right: return "the right drawer"
        }
    }

    static func message(
        closing subject: Subject, naming names: [String], alsoClosing closed: [String] = [],
        closingOtherWindows others: Int = 0
    ) -> String {
        let stops = unique(names)
        let closedItems = unique(closed) + otherWindowItems(others)

        if let idleLabel = subject.idleLabel {
            if !stops.isEmpty {
                let head = "Closing \(idleLabel) will stop \(SpokenList.joined(stops))."
                return closedItems.isEmpty ? head : "\(head) It also closes \(SpokenList.joined(closedItems))."
            }
            if !closedItems.isEmpty {
                return "Closing \(idleLabel) will also close \(SpokenList.joined(closedItems))."
            }
            return "Closing \(idleLabel) will close its child panes."
        }

        let head: String
        let alsoStops: [String]
        if subject.namesProgram || !subject.isRunning {
            head = subject.consequence + "."
            alsoStops = stops
        } else {
            head = sentence(subject.consequence, naming: stops)
            alsoStops = []
        }

        switch (alsoStops.isEmpty, closedItems.isEmpty) {
        case (true, true):
            return head
        case (false, true):
            return "\(head) It also stops \(SpokenList.joined(alsoStops))."
        case (true, false):
            return "\(head) It also closes \(SpokenList.joined(closedItems))."
        case (false, false):
            return "\(head) It also stops \(SpokenList.joined(alsoStops)) and closes \(SpokenList.joined(closedItems))."
        }
    }

    private static func otherWindowItems(_ others: Int) -> [String] {
        switch others {
        case 0: return []
        case 1: return ["another window"]
        default: return ["\(others) other windows"]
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
