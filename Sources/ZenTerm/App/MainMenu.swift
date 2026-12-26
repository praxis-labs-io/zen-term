import AppKit

/// `MenuShortcuts` reads this menu and refuses any keymap bind that lands on one of its key equivalents.
enum MainMenu {
    /// Edit items take AppKit selectors with no target, so a focused field editor serves them ahead of the window.
    static func install(onboarding: OnboardingPresentation? = nil) {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        appMenu.addItem(
            withTitle: "About ZenTerm",
            action: #selector(AppDelegate.showAbout(_:)),
            keyEquivalent: "")
        appMenu.addItem(
            withTitle: "Acknowledgements…",
            action: #selector(AppDelegate.showAcknowledgements(_:)),
            keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Hide ZenTerm",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Quit ZenTerm",
            action: #selector(AppDelegate.quitZenTerm(_:)),
            keyEquivalent: "q")
        appMenu.addItem(
            withTitle: "Quit and End Programs",
            action: #selector(AppDelegate.quitAndEndPrograms(_:)),
            keyEquivalent: "")

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editItem.submenu = editMenu
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(
            withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(
            withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(
            withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(.separator())
        editMenu.addItem(
            withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        editMenu.addItem(
            withTitle: "Clear Page History", action: #selector(AppDelegate.clearPageHistory(_:)), keyEquivalent: "")

        #if DEBUG
            let debugItem = NSMenuItem()
            main.addItem(debugItem)
            let debugMenu = NSMenu(title: "Debug")
            debugItem.submenu = debugMenu
            debugMenu.addItem(
                withTitle: "Component Gallery",
                action: #selector(AppDelegate.showComponentGallery(_:)),
                keyEquivalent: "")
            debugMenu.addItem(
                withTitle: "Preview Onboarding",
                action: #selector(OnboardingPreviewCommand.show(_:)),
                keyEquivalent: ""
            ).target = OnboardingPreviewCommand.shared
            debugMenu.addItem(
                withTitle: "Optimized Animation", action: #selector(AppDelegate.toggleMotionStyle(_:)),
                keyEquivalent: "")
            let simulatorItem = debugMenu.addItem(withTitle: "Update Simulator", action: nil, keyEquivalent: "")
            let simulatorMenu = NSMenu(title: "Update Simulator")
            simulatorItem.submenu = simulatorMenu
            for scenario in UpdateSimulator.Scenario.allCases {
                simulatorMenu.addItem(
                    withTitle: scenario.title, action: #selector(AppDelegate.simulateUpdate(_:)), keyEquivalent: ""
                ).tag = scenario.rawValue
            }
        #endif

        let helpItem = NSMenuItem()
        main.addItem(helpItem)
        let helpMenu = NSMenu(title: "Help")
        helpItem.submenu = helpMenu
        helpMenu.addItem(
            withTitle: "Welcome to ZenTerm", action: #selector(OnboardingPresentation.replay(_:)), keyEquivalent: ""
        ).target = onboarding
        helpMenu.addItem(.separator())
        helpMenu.addItem(
            withTitle: "Report an Issue…",
            action: #selector(AppDelegate.reportAnIssue(_:)),
            keyEquivalent: "")
        helpMenu.addItem(
            withTitle: "Export Diagnostics…",
            action: #selector(AppDelegate.exportDiagnostics(_:)),
            keyEquivalent: "")

        NSApp.mainMenu = main
    }
}
