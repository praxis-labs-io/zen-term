import WorktreeKit

#if DEBUG
    import AppKit

    enum GalleryConfirms {
        private static let running = ["claude", "npm run dev"]

        static func sections() -> [GallerySection] {
            [
                section(
                    "Confirm cards: closing",
                    [
                        ("Pane", CloseWarning.prompt(closing: .pane(running: nil), naming: [])),
                        ("Pane, program", CloseWarning.prompt(closing: .pane(running: "vim"), naming: [])),
                        (
                            "Pane, cascaded",
                            CloseWarning.prompt(closing: .idlePane, alsoClosing: ["preview", "the right drawer"])
                        ),
                        (
                            "Pane, program and cascaded",
                            CloseWarning.prompt(closing: .pane(running: "vim"), alsoClosing: ["preview"])
                        ),
                        ("Drawer", CloseWarning.prompt(closing: .drawer(running: nil), naming: [])),
                        ("Drawer, program", CloseWarning.prompt(closing: .drawer(running: "npm"), naming: [])),
                        ("Drawer, cascaded", CloseWarning.prompt(closing: .idleDrawer, alsoClosing: ["preview"])),
                        ("Float, program", CloseWarning.prompt(closing: .float(running: "htop"), naming: [])),
                        ("Tab", CloseWarning.prompt(closing: .tab(running: true), naming: running)),
                        ("Tab, cascaded", CloseWarning.prompt(closing: .tab(running: false), alsoClosing: ["preview"])),
                        (
                            "Workspace",
                            CloseWarning.prompt(
                                closing: .workspace(name: "zen-term", running: true), naming: running)
                        ),
                        (
                            "Workspace, cascaded",
                            CloseWarning.prompt(
                                closing: .workspace(name: "zen-term", running: false), alsoClosing: ["preview"])
                        ),
                        (
                            "Window",
                            CloseWarning.prompt(
                                closing: .window(running: true), naming: running, closingOtherWindows: 1)
                        ),
                        ("Last pane", CloseWarning.prompt(closing: .lastPane(running: false), naming: [])),
                        ("Last pane, running", CloseWarning.prompt(closing: .lastPane(running: true), naming: running)),
                        ("Last tab", CloseWarning.prompt(closing: .lastTab(running: false), naming: [])),
                        ("Last tab, running", CloseWarning.prompt(closing: .lastTab(running: true), naming: running)),
                        ("Last workspace", CloseWarning.prompt(closing: .lastWorkspace(running: false), naming: [])),
                        (
                            "Last workspace, running",
                            CloseWarning.prompt(closing: .lastWorkspace(running: true), naming: running)
                        ),
                        ("Quit, one tab", CloseWarning.quit(tabCount: 1, windowCount: 1, naming: [])),
                        ("Quit, tabs", CloseWarning.quit(tabCount: 4, windowCount: 1, naming: running)),
                        ("Quit, windows", CloseWarning.quit(tabCount: 6, windowCount: 2, naming: running)),
                        ("Quit, keeping server panes", CloseWarning.prompt(keeping: .quit)),
                        ("Quit and end programs", CloseWarning.prompt(keeping: .quitEndingThem)),
                        (
                            "Close window, keeping server panes",
                            CloseWarning.prompt(keeping: .closeWindow(pointsToMenuBar: false))
                        ),
                        (
                            "Close window, first time keeping programs",
                            CloseWarning.prompt(keeping: .firstCloseWindow)
                        ),
                        (
                            "Close window, first time keeping programs and stopping others",
                            CloseWarning.prompt(keeping: .closeWindow(pointsToMenuBar: true))
                        ),
                    ]),
                section(
                    "Confirm cards: deleting",
                    [
                        ("Workspace", WorkspaceFormOverlay.deletePrompt(named: "zen-term")),
                        ("Tool float", ToolFloatFormOverlay.deletePrompt(named: "Scratch")),
                        ("Worktree", worktreePrompt()),
                        ("Unsaved changes", .unsavedChanges),
                    ]),
                section(
                    "Confirm cards: shortcuts",
                    [
                        (
                            "Default shortcuts changed",
                            MovedShortcuts.prompt(
                                MovedShortcuts.changes(
                                    for: "", typeable: MovedShortcuts.typeableChords(canType: { _ in true }),
                                    keymap: DefaultShortcuts.map),
                                keepOld: {})
                        )
                    ]),
            ]
        }

        private static func section(_ title: String, _ prompts: [(String, ConfirmPrompt)]) -> GallerySection {
            GallerySection(
                title: title,
                rows: prompts.map { label, prompt in GallerySection.Row(label: label, samples: [card(prompt)]) })
        }

        private static func worktreePrompt() -> ConfirmPrompt {
            WorktreeRemovalMessage.prompt(
                for: Worktree(
                    path: URL(fileURLWithPath: "/tmp/zen-term/feature-one"), branch: "feature/one", head: "4f2c9a1",
                    isLocked: false),
                state: WorktreeState(
                    files: [
                        WorktreeFileChange(path: "Sources/App.swift", categories: [.modified]),
                        WorktreeFileChange(path: "notes.md", categories: [.untracked]),
                    ],
                    lostCommits: 1),
                carried: [".env"], closes: ClosedByRemoval(workspaces: ["zen-term: feature/one"], stopping: ["claude"]))
        }

        // The shell is full-bleed; the low-priority hug shrinks it onto the card it centers.
        private static func card(_ prompt: ConfirmPrompt) -> NSView {
            let shell = ConfirmCard(prompt, onCancel: {}, onConfirm: {})
            for hug in [
                shell.widthAnchor.constraint(equalTo: shell.card.widthAnchor),
                shell.heightAnchor.constraint(equalTo: shell.card.heightAnchor),
            ] {
                hug.priority = .defaultLow
                hug.isActive = true
            }
            return shell
        }
    }
#endif
