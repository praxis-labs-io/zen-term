import SwiftUI

@main
struct ZenTermApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(Alerts.shared)
                .environment(\.theme, model.theme)
                .tint(model.theme.ink)
                .preferredColorScheme(model.theme.isDark ? .dark : .light)
        }
    }
}
