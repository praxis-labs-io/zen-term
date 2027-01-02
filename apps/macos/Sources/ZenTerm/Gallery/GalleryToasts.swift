import AgentSetup
import WorktreeKit
import ZenTermCore

#if DEBUG
    import AppKit
    import TerminalKit

    @MainActor
    enum GalleryToasts {
        typealias Attention = AttentionToasts
        typealias Window = WindowController
        typealias Forms = WindowFormsCoordinator

        static func sections() -> [GallerySection] {
            [notices(), stickyCards(), attentionCards(), fontSize()]
        }

        private static func notices() -> GallerySection {
            func setupNotices(_ agent: ManagedAgent) -> (String, [ToastContent]) {
                (
                    agent.displayName,
                    [AgentSetupToasts.setUpToast(for: agent), AgentSetupToasts.updatedToast(for: agent)]
                )
            }
            let rows: [(String, [ToastContent])] = [
                (
                    "Diagnostics",
                    [
                        DiagnosticsExport.exportedToast(file: "zenterm-diagnostics.zip"),
                        DiagnosticsExport.failedToast(reason: "You don't have permission to save in Desktop."),
                    ]
                ),
                (
                    "Float in the way",
                    [
                        Window.floatBlockedToast(isPane: false, name: "Lazygit"),
                        Window.floatBlockedToast(isPane: true, name: "review"),
                    ]
                ),
                (
                    "Machines",
                    [MachineCards.reconnectFailedToast(machine: "air", reason: "The host is not answering.")]
                ),
                (
                    "New worktree refused",
                    SidebarController.NewWorktreeRefusal.allCases.map(Window.newWorktreeRefusedToast)
                ),
                (
                    "Retired settings",
                    [
                        RetiredSettingNotice.Setting.sessionPersistence.toast,
                        RetiredSettingNotice.Setting.remoteHosts.toast,
                        RetiredSettingNotice.Setting.cursorShader.toast,
                        RetiredSettingNotice.Setting.movedShortcuts.toast,
                        MovedShortcuts.failedToast(reason: "The file is read-only."),
                    ]
                ),
                (
                    "Worktrees",
                    [
                        WorktreeToasts.newWorktreeMissing(name: "zen-term"),
                        WorktreeToasts.createFailed(reason: "A branch named feature/login already exists."),
                        WorktreeToasts.carryLost(".env is larger than 10 MB"),
                    ]
                ),
                (
                    "Workspaces",
                    [
                        WorktreeToasts.openInAnotherWindow(name: "zen-term"),
                        WorktreeToasts.removeFailed(name: "feature/login", reason: "The worktree is locked."),
                    ]
                ),
                (
                    "Reorder failed",
                    [
                        Forms.reorderToolFloatsFailedToast(reason: "The file is read-only."),
                        Forms.reorderWorkspacesFailedToast(reason: "The file is read-only."),
                    ]
                ),
                ("Favorites", [FavoriteCommands.failedToast(reason: "The file is read-only.")]),
                setupNotices(.claude),
                setupNotices(.pi),
                (
                    "Agents",
                    [
                        Attention.nothingWaitingToast(elsewhere: false, offline: false),
                        Attention.nothingWaitingToast(elsewhere: false, offline: true),
                        Attention.nothingWaitingToast(elsewhere: true, offline: false),
                    ]
                ),
                (
                    "Keep Awake",
                    [
                        KeepAwakeToasts.ended(.agentsFinished), KeepAwakeToasts.ended(.timeUp(60 * 60)),
                        KeepAwakeToasts.ended(.battery(percent: 9)),
                        KeepAwakeToasts.ended(.timeUp(60 * 60), panesHolding: 1),
                        KeepAwakeToasts.refused(.battery(percent: 8, stop: 10)),
                        KeepAwakeToasts.refused(.nothingWorking),
                        KeepAwakeToasts.refused(.system), KeepAwakeToasts.refused(.display),
                        KeepAwakeToasts.endFailed(machine: "air"),
                    ]
                ),
                (
                    "Focus Mode",
                    [TabController.zoomBlockedToast(.splitBestFit), TabController.focusModeUnavailableToast].compactMap(
                        \.self)
                ),
                ("Navigation", [TabController.noNeighborToast(.left, hint: nil)]),
                (
                    "Layout",
                    [
                        TabController.rearrangeRefusedToast(.tooSmall, .moveRight),
                        TabController.rearrangeRefusedToast(.drawer, .moveLeft),
                    ]
                ),
                (
                    "Surfaces",
                    [
                        TabController.surfaceFailedToast(descriptor: "A pane"),
                        ToolFloat.scratch.gitGuardToast(pinned: true),
                        ToolFloat.scratch.hiddenWhileRunningToast,
                        ToolFloat.hideFailedToast(reason: "The file is read-only."),
                    ]
                ),
                (
                    "Updates",
                    [
                        UpdateController.inertNotice, UpdateController.updaterDidNotStartNotice,
                        ZenUpdateDriver.upToDateNotice, ZenUpdateDriver.checkFailedNotice,
                    ]
                ),
            ]
            return GallerySection(
                title: "Toasts: notices",
                rows: rows.map { label, contents in
                    GallerySection.Row(label: label, samples: contents.map { ToastView(content: $0) })
                })
        }

        private static func stickyCards() -> GallerySection {
            let conflict = KeymapConflict(
                chord: KeyChord(command: true, key: "enter"), displaced: .command(.toggleFocusMode),
                winner: .command(.toggleSidebar))
            let diagnostics = [
                ConfigDiagnostic(key: "toast-duration", problem: .invalidValue(got: "soon", expected: "seconds")),
                ConfigDiagnostic(key: "backdrop-alpha", problem: .clamped(value: 1.4, to: 1)),
            ].map { ConfigWarning($0) }
            let rows: [GallerySection.Row] = [
                row(
                    "Worktree removed", Window.worktreeRemovedToast(name: "feature/login"),
                    Window.worktreeRemovedActions {}, showsClose: true),
                GallerySection.Row(
                    label: "Config problems",
                    samples: [Array(diagnostics.prefix(1)), diagnostics].compactMap { list in
                        ConfigWarning.toast(for: list).map {
                            sticky($0, Forms.configDiagnosticsActions(dismiss: {}, openSettings: {}))
                        }
                    }),
                row(
                    "Shortcut conflict", conflict.toast,
                    conflict.toastActions(revert: {}, accept: {}), showsClose: true),
                GallerySection.Row(
                    label: "Claude Code offers",
                    samples: [
                        AgentSetupToasts.setupPrompt(for: .claude, in: "~/.claude"),
                        AgentSetupToasts.updatePrompt(for: .claude),
                    ]
                    .map {
                        sticky($0.content, $0.actions(confirmed: {}, declined: {}), showsClose: true)
                    }),
                row(
                    "Claude Code failed",
                    AgentSetupToasts.failureToast(
                        title: AgentSetupToasts.updateFailedTitle(for: .claude),
                        reason: "~/.claude/settings.json isn't valid JSON."),
                    [], showsClose: true),
                GallerySection.Row(
                    label: "Pi offers",
                    samples: [
                        AgentSetupToasts.setupPrompt(for: .pi, in: "~/.pi/agent"),
                        AgentSetupToasts.updatePrompt(for: .pi),
                    ].map {
                        sticky($0.content, $0.actions(confirmed: {}, declined: {}), showsClose: true)
                    }),
                row("Pi skill kept", AgentSetupToasts.keptSkillToast(), [], showsClose: true),
                row(
                    "Pi failed",
                    AgentSetupToasts.failureToast(
                        title: AgentSetupToasts.updateFailedTitle(for: .pi),
                        reason: "~/.pi/agent/extensions cannot be written."
                    ),
                    [], showsClose: true),
                row(
                    "Surface failed", SurfaceFailureToast.content,
                    SurfaceFailureToast.actions(close: {}, retry: {})),
            ]
            return GallerySection(title: "Toasts: sticky", rows: rows)
        }

        private static func attentionCards() -> GallerySection {
            let actions = Attention.attentionCardActions(shortcut: { "⌘2" }, dismiss: {}, open: {})
            let results = [
                TerminalCommandResult(exitCode: 0, duration: 252), TerminalCommandResult(exitCode: 1, duration: 9),
            ]
            return GallerySection(
                title: "Toasts: attention and completion",
                rows: [
                    row(
                        "Waiting",
                        Attention.waitingCardToast(
                            title: "zen-term", titleTail: ": right drawer", message: Attention.turnEndMessage),
                        actions),
                    GallerySection.Row(
                        label: "Completed",
                        samples: results.map { result in
                            sticky(
                                Attention.completedCardToast(
                                    result.end.variant, title: "zen-term", titleTail: nil,
                                    message: result.end.message),
                                actions)
                        }),
                ])
        }

        private static func fontSize() -> GallerySection {
            GallerySection(
                title: "FontSizeCard",
                rows: [GallerySection.Row(label: "Readout", samples: [FontSizeCard(text: SessionFontSize.display)])])
        }

        private static func row(
            _ label: String, _ content: ToastContent, _ actions: [ToastAction], showsClose: Bool = false
        ) -> GallerySection.Row {
            GallerySection.Row(label: label, samples: [sticky(content, actions, showsClose: showsClose)])
        }

        private static func sticky(
            _ content: ToastContent, _ actions: [ToastAction], showsClose: Bool = false
        ) -> ToastView {
            ToastView(content: content, actions: actions, showsClose: showsClose)
        }
    }
#endif
