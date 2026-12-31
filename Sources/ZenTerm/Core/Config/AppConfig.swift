import Foundation
import ZenTermCore

extension Notification.Name {
    static let configDidChange = Notification.Name("ZenTerm.configDidChange")
}

enum AppConfig {
    @MainActor final class State {
        var config = LoadedConfig.builtIn
        var theme = Theme.builtIn
        var fontSize = GeneralConfig.builtIn.fontSize
        var baseFontSize = GeneralConfig.builtIn.fontSize
        #if DEBUG
            var rootOverride: URL?
        #endif

        var general: GeneralConfig {
            get { config.general }
            set { config.general = newValue }
        }
    }

    private static let processState = State()

    #if DEBUG
        @TaskLocal static var scopedState: State?
    #endif

    static var state: State {
        #if DEBUG
            if let scopedState { return scopedState }
        #endif
        return processState
    }

    static func loadAtLaunch() {
        LoadedConfig.reloadCurrent()
        Theme.reloadCurrent()
        SessionFontSize.seed(from: GeneralConfig.current)
    }

    static func write(
        _ write: @escaping @Sendable (URL) throws -> Void,
        completion: @escaping @MainActor (Result<Void, Error>) -> Void
    ) {
        self.write(preparing: { write }, completion: completion)
    }

    static func write(
        preparing write: @escaping @MainActor () -> @Sendable (URL) throws -> Void,
        completion: @escaping @MainActor (Result<Void, Error>) -> Void
    ) {
        #if DEBUG
            let state = scopedState
        #endif
        ConfigLoader.write {
            #if DEBUG
                $scopedState.withValue(state) { write() }
            #else
                write()
            #endif
        } completion: { result in
            #if DEBUG
                $scopedState.withValue(state) { finishWrite(result, completion: completion) }
            #else
                finishWrite(result, completion: completion)
            #endif
        }
    }

    private static func finishWrite(
        _ result: Result<Void, Error>, completion: @MainActor (Result<Void, Error>) -> Void
    ) {
        if case .success = result { reload() }
        completion(result)
    }

    /// Re-seeds the session font size before broadcasting, because observers run in registration order.
    static func reload(force: Bool = false) {
        let oldConfig = LoadedConfig.current
        let oldTheme = Theme.current
        LoadedConfig.reloadCurrent()
        Theme.reloadCurrent()
        SessionFontSize.reseedIfBaseChanged(from: GeneralConfig.current)
        let change =
            force
            ? .all
            : ConfigChange.between(
                old: oldConfig, new: LoadedConfig.current, oldTheme: oldTheme,
                newTheme: Theme.current)
        NotificationCenter.default.post(
            name: .configDidChange, object: nil, userInfo: [ConfigChange.userInfoKey: change])
    }
}
