#if DEBUG
    import AppKit

    final class OnboardingPreviewCommand: NSObject, NSMenuItemValidation {
        private static weak var preview: ShowcaseWindow?
        private static var preparing = false
        static let shared: OnboardingPreviewCommand = OnboardingPreviewCommand(
            modes: {
                guard let source = NSApp.keyWindow?.delegate as? WindowController else { return (false, false) }
                return (source.search.isActive, source.scrollMode.isActive)
            },
            present: {
                if let preview {
                    preview.makeKeyAndOrderFront(nil)
                    return
                }
                guard !preparing else { return }
                preparing = true
                Task { @MainActor [source = NSApp.keyWindow] in
                    await ShowcaseResources.prepare()
                    preparing = false
                    guard source === NSApp.keyWindow, shared.canPresent else { return }
                    let window = ShowcaseWindow(title: "Welcome to ZenTerm", returningTo: source)
                    preview = window
                    OnboardingCoordinator(
                        window: window, agentSetup: AgentOptIn.previewSetup(), machines: .preview(),
                        probeAgents: { $0(.found([.pi])) }
                    ).start()
                }
            })

        private let modes: () -> (find: Bool, scroll: Bool)
        private let present: () -> Void

        init(modes: @escaping () -> (find: Bool, scroll: Bool), present: @escaping () -> Void) {
            self.modes = modes
            self.present = present
        }

        // Taking key ends both modes in the source window, even when bringing an existing preview forward.
        private var canPresent: Bool {
            let active = modes()
            return !active.find && !active.scroll
        }

        func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { canPresent }

        @objc func show(_ sender: Any?) {
            guard canPresent else { return }
            present()
        }
    }
#endif
