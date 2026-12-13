import Foundation
import Synchronization

#if canImport(os)
    import os
#endif

/// The `os.Logger` category and the `[name]` tag in the file line.
public struct LogCategory: Hashable, Sendable {
    public let name: String
    public init(_ name: String) { self.name = name }

    public static let app = LogCategory("app")
    public static let config = LogCategory("config")
    public static let keybinds = LogCategory("keybinds")
    public static let nav = LogCategory("nav")
    public static let control = LogCategory("control")
    public static let update = LogCategory("update")
    public static let surface = LogCategory("surface")
    public static let server = LogCategory("server")
    public static let workspace = LogCategory("workspace")
    public static let toolFloat = LogCategory("tool-float")
    public static let panes = LogCategory("panes")
    public static let tabs = LogCategory("tabs")
    public static let drawers = LogCategory("drawers")
}

/// Writes each line to `os.Logger` (subsystem `com.drucial.ZenTerm`) where it exists, and to `fileSink`.
public enum Log {
    /// Seeded from `ZENTERM_LOG_VERBOSE=1`; the app overrides it from config at launch.
    public static var isVerbose: Bool {
        get { state.withLock { $0.isVerbose } }
        set { state.withLock { $0.isVerbose = newValue } }
    }

    /// Nil disables file logging. The app installs `LogFileSink.standard(flavor:)` at launch.
    public static var fileSink: LogFileSink? {
        get { state.withLock { $0.fileSink } }
        set { state.withLock { $0.fileSink = newValue } }
    }

    /// Builds and writes `message` only when `isVerbose` is on.
    public static func debug(_ message: @autoclosure () -> String, category: LogCategory) {
        guard isVerbose else { return }
        write(.debug, message(), category)
    }

    public static func info(_ message: @autoclosure () -> String, category: LogCategory) {
        write(.info, message(), category)
    }

    public static func warning(_ message: @autoclosure () -> String, category: LogCategory) {
        write(.warning, message(), category)
    }

    public static func error(_ message: @autoclosure () -> String, category: LogCategory) {
        write(.error, message(), category)
    }

    private static func write(_ level: LogLevel, _ text: String, _ category: LogCategory) {
        #if canImport(os)
            logger(for: category).log(level: level.osLogType, "\(text, privacy: .public)")
        #endif
        let entry = LogEntry(level: level, category: category.name, message: text, timestamp: Date())
        fileSink?.writeLine(entry.fileLine())
    }

    private static let subsystem = "com.drucial.ZenTerm"

    private struct State {
        var isVerbose = ProcessInfo.processInfo.environment["ZENTERM_LOG_VERBOSE"] == "1"
        var fileSink: LogFileSink?
        #if canImport(os)
            var loggers: [String: Logger] = [:]
        #endif
    }

    private static let state = Mutex(State())

    #if canImport(os)
        private static func logger(for category: LogCategory) -> Logger {
            state.withLock { state in
                if let existing = state.loggers[category.name] { return existing }
                let logger = Logger(subsystem: subsystem, category: category.name)
                state.loggers[category.name] = logger
                return logger
            }
        }
    #endif
}
