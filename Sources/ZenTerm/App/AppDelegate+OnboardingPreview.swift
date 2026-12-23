#if DEBUG
    import AppKit

    extension AppDelegate {
        private static weak var onboardingPreview: ShowcaseWindow?

        @objc func previewOnboarding(_ sender: Any?) {
            if let preview = Self.onboardingPreview {
                preview.makeKeyAndOrderFront(nil)
                return
            }
            let window = ShowcaseWindow(title: "Welcome to ZenTerm", returningTo: NSApp.keyWindow)
            Self.onboardingPreview = window
            OnboardingCoordinator(window: window).start()
        }
    }
#endif
