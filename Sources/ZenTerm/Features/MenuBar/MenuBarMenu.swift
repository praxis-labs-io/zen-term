import AppKit

// The status item's menu. It rebuilds each time it opens, and while open it updates its agent rows where they stand.
final class MenuBarMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu()
    private let choose: (MenuBarTarget) -> Void
    private let refresh: () -> Void
    // Nil until the first read answers, so the menu never claims nothing runs before it knows.
    private var contents: MenuBarContents?
    private var isOpen = false
    private var quit: NSMenuItem?
    private var settings: NSMenuItem?
    private let canOpenSettings: () -> Bool

    static let quitSubtitle = "Programs keep running in ZenTerm Server."

    init(
        choose: @escaping (MenuBarTarget) -> Void, refresh: @escaping () -> Void,
        canOpenSettings: @escaping () -> Bool = { !((NSApp?.keyWindow ?? NSApp?.mainWindow) is ShowcaseWindow) }
    ) {
        self.canOpenSettings = canOpenSettings
        self.choose = choose
        self.refresh = refresh
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
        rebuild()
    }

    func show(_ contents: MenuBarContents) {
        guard contents != self.contents else { return }
        let first = self.contents == nil
        self.contents = contents
        if isOpen, !first { updateAgentRows(contents) } else { rebuild() }
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        isOpen = true
        settings?.isEnabled = canOpenSettings()
        refresh()
    }

    // AppKit sends the chosen row's action after this returns, so the rows it holds stay until then.
    func menuDidClose(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        isOpen = false
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isOpen else { return }
            self.rebuild()
        }
    }

    private func rebuild() {
        menu.removeAllItems()
        if let contents, contents.isRunning || !contents.agents.isEmpty {
            addAgentRows(contents)
            addWorkspaces(contents)
        } else if contents != nil {
            let none = menu.addItem(withTitle: "No programs running", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(.separator())
        }
        addRow("Open ZenTerm", .layout)
        settings = addRow("Settings…", .settings)
        settings?.isEnabled = canOpenSettings()
        menu.addItem(.separator())
        let quit = menu.addItem(
            withTitle: "Quit ZenTerm", action: #selector(AppDelegate.quitZenTerm(_:)), keyEquivalent: "")
        if contents?.isRunning == true { quit.subtitle = Self.quitSubtitle }
        self.quit = quit
        menu.addItem(
            withTitle: "Quit and End Programs", action: #selector(AppDelegate.quitAndEndPrograms(_:)), keyEquivalent: ""
        )
    }

    private func addAgentRows(_ contents: MenuBarContents) {
        for group in MenuBarContents.Group.allCases {
            let rows = contents.agents.filter { $0.group == group }
            guard !rows.isEmpty else { continue }
            menu.addItem(.sectionHeader(title: group.heading))
            for agent in rows {
                let item = addRow(agent.name, .agent(address: agent.address))
                Self.dress(item, as: agent)
            }
        }
        if !contents.agents.isEmpty { menu.addItem(.separator()) }
    }

    private func addWorkspaces(_ contents: MenuBarContents) {
        guard !contents.workspaces.isEmpty else { return }
        let item = menu.addItem(withTitle: "Workspaces", action: nil, keyEquivalent: "")
        item.badge = NSMenuItemBadge(count: contents.workspaces.count)
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for workspace in contents.workspaces {
            let row = NSMenuItem(
                title: workspace.title, action: #selector(chose(_:)), keyEquivalent: "")
            row.target = self
            row.representedObject = Choice(workspace.pane.map(MenuBarTarget.workspace) ?? .layout)
            row.badge = NSMenuItemBadge(string: workspace.tabs == 1 ? "1 tab" : "\(workspace.tabs) tabs")
            submenu.addItem(row)
        }
        item.submenu = submenu
        menu.addItem(.separator())
    }

    // A row keeps its place while the menu is open, so the one under the pointer is the one chosen.
    private func updateAgentRows(_ contents: MenuBarContents) {
        let byAddress = Dictionary(contents.agents.map { ($0.address, $0) }) { first, _ in first }
        for item in menu.items {
            guard let address = (item.representedObject as? Choice)?.agent else { continue }
            if let agent = byAddress[address] {
                Self.dress(item, as: agent)
            } else {
                item.isEnabled = false
            }
        }
        quit?.subtitle = contents.isRunning ? Self.quitSubtitle : nil
    }

    @discardableResult
    private func addRow(_ title: String, _ target: MenuBarTarget) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: #selector(chose(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = Choice(target)
        return item
    }

    private static func dress(_ item: NSMenuItem, as agent: MenuBarContents.Agent) {
        item.title = agent.name
        item.image = StateDot.image(agent.group.dot)
        item.isEnabled = agent.lands
        (item.representedObject as? Choice)?.agent = agent.address
        item.subtitle = agent.detail
    }

    @objc private func chose(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? Choice else { return }
        choose(choice.target)
    }

    private final class Choice {
        let target: MenuBarTarget
        var agent: String?

        init(_ target: MenuBarTarget) {
            self.target = target
        }
    }
}
