import SwiftUI

@main
struct CompanionApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var companion = Companion()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(companion)
                .environment(Alerts.shared)
                .environment(\.theme, companion.theme)
                .tint(companion.theme.ink)
                .preferredColorScheme(companion.theme.isDark ? .dark : .light)
        }
    }
}
