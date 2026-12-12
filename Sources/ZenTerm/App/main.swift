import AppKit
import ServerKit

// Launched from another ZenTerm's pane, the server and libghostty would hand that app's `zen` to every shell first.
if let path = ShellIntegrationLaunch.pathWithoutLaunchingApp(
    in: ProcessInfo.processInfo.environment, own: ShellIntegrationLaunch.executableDirectory)
{
    // swiftlint:disable:next set_env - runs first, before libghostty starts and takes its copy of the environment
    setenv("PATH", path, 1)
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)

let delegate = MainActor.assumeIsolated {
    let delegate = AppDelegate()
    app.delegate = delegate
    return delegate
}

app.run()
