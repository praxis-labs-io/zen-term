import Foundation
import os

/// The application name a web pane adds to WebKit's user agent, so a site that checks for Safari serves the page.
public enum PageUserAgent {
    static let fallbackVersion = "18.0"

    // WebKit's default user agent names no Safari version, and only Safari's bundle holds it, so it is read off main.
    private static let safariVersion = OSAllocatedUnfairLock<String?>(initialState: nil)

    private static let reading: Void = { Task(priority: .utility) { await readSafariVersion() } }()

    @concurrent private static func readSafariVersion() async {
        let version =
            Bundle(url: URL(fileURLWithPath: "/Applications/Safari.app"))?
            .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        safariVersion.withLock { $0 = version }
    }

    /// Starts reading Safari's version off the main thread. A page made before it finishes takes a fixed version.
    public static func prepare() { _ = reading }

    /// `Version/<safariVersion> Safari/605.1.15`, with a fixed version when `safariVersion` is nil.
    public static func applicationName(safariVersion: String?) -> String {
        "Version/\(safariVersion ?? fallbackVersion) Safari/605.1.15"
    }

    static var current: String {
        prepare()
        return applicationName(safariVersion: safariVersion.withLock { $0 })
    }
}
