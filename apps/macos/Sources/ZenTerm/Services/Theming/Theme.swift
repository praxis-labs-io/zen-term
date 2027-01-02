import ZenTermCore

enum Theme {
    static let builtIn = readTheme(text: nil, accent: nil).theme

    static var current: AppTheme { AppConfig.state.theme }

    static func reloadCurrent() { AppConfig.state.theme = ConfigLoader.loadAppTheme() }

    #if DEBUG
        static func setCurrentForTesting(_ theme: AppTheme) { AppConfig.state.theme = theme }
    #endif
}
