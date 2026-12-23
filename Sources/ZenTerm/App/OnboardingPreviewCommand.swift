#if DEBUG
    import AppKit

    final class OnboardingPreviewCommand: NSObject, NSMenuItemValidation {
        private static weak var preview: ShowcaseWindow?
        static let shared = OnboardingPreviewCommand(
            modes: {
                guard let source = NSApp.keyWindow?.delegate as? WindowController else { return (false, false) }
                return (source.search.isActive, source.scrollMode.isActive)
            },
            present: {
                if let preview {
                    preview.makeKeyAndOrderFront(nil)
                    return
                }
                let window = ShowcaseWindow(title: "Welcome to ZenTerm", returningTo: NSApp.keyWindow)
                preview = window
                OnboardingCoordinator(window: window, agentSetup: AgentOptIn.previewSetup()).start()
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
