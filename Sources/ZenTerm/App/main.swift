import AppKit
import ServerKit

// Launched from another ZenTerm's pane, the server, libghostty and mise would otherwise hand every shell that app's zen.
func removeLaunchingAppFromEnvironment() {
    let environment = ProcessInfo.processInfo.environment
    guard LaunchingPane(environment: environment) != nil else { return }
    for (name, value) in ShellIntegrationLaunch.environmentWithoutLaunchingApp(
        in: environment, own: ShellIntegrationLaunch.executableDirectory)
    {
        // swiftlint:disable:next set_env - runs first, before libghostty starts and takes its copy of the environment
        setenv(name, value, 1)
    }
}

removeLaunchingAppFromEnvironment()

let app = NSApplication.shared
app.setActivationPolicy(.regular)

let delegate = MainActor.assumeIsolated {
    let delegate = AppDelegate()
    app.delegate = delegate
    return delegate
}

app.run()
