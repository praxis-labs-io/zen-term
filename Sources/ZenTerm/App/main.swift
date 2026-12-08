import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.regular)

let delegate = MainActor.assumeIsolated {
    let delegate = AppDelegate()
    app.delegate = delegate
    return delegate
}

app.run()
