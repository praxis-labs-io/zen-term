import AppKit

// The person's default browser. A file goes to the browser by name, since its own default app may be another one.
enum PageBrowser {
    @MainActor
    static func open(_ url: URL) {
        guard url.isFileURL else {
            if !NSWorkspace.shared.open(url) { NSSound.beep() }
            return
        }
        Task {
            guard let browser = await application() else { return NSSound.beep() }
            _ = try? await NSWorkspace.shared.open(
                [URL(fileURLWithPath: url.path)], withApplicationAt: browser,
                configuration: NSWorkspace.OpenConfiguration())
        }
    }

    @concurrent private static func application() async -> URL? {
        URL(string: "https://example.com").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    }
}
