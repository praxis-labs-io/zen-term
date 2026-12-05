import CoreGraphics
import Foundation
import TerminalKit

/// Reads nothing from `Theme`, so the dependency on it stays one-way.
struct GeneralConfig: Equatable {
    enum ReduceMotion: Equatable { case system, on, off }
    enum ToastDismissal: Equatable { case off, sticky, auto }

    var cursorStyle: TerminalBehavior.CursorStyle
    var cursorBlink: Bool
    var cursorThickness: Int
    var optionAsAlt: Bool
    var fontThicken: Bool
    var scrollMultiplier: Double

    var cursorShader: String?

    var backgroundAlpha: Double

    var themeName: String?

    var accentColor: AccentSlot?

    /// Lives here because ghostty themes carry no font.
    var fontName: String
    var fontSize: CGFloat

    var windowChrome: Bool
    var backdropAlpha: CGFloat
    var windowGutter: CGFloat
    var panelGap: CGFloat
    var bottomDrawerFraction: CGFloat
    var rightDrawerFraction: CGFloat
    var drawerResizeStep: CGFloat
    var maxDrawerFraction: CGFloat
    var hiddenToolbarButtons: Set<ToolbarButton> = []
    var paneHeaders = true

    var reduceMotion: ReduceMotion

    var agentNotifications: Bool

    var attentionToast: ToastDismissal
    var completionToast: ToastDismissal
    var toastDuration: TimeInterval

    var automaticUpdateChecks: Bool

    var keepAwakeDisplay = false
    var keepAwakeBatteryStop: Int? = 10
    var keepAwakeGrace: TimeInterval = 60
    static let keepAwakeBatteryStops: [Int?] = [nil, 5, 10, 20]

    var debug: Bool

    var shell: String?
    var shellArgs: [String]
    var term: String
    var tabInheritCWD: Bool

    // Read once at launch: switching it while panes run would split them between two backends.
    var sessionPersistence = false

    var ai: String?
    var agents: [String] = []
    var sshHosts: [SSHHostEntry] = []

    var floats: [ToolFloat]
    var keymap: [Chord: KeyInterceptor.ReservedChord]
    /// Carried beside `keymap`: an action missing from it is either unbound or a collision.
    var unboundActions: Set<KeyInterceptor.ReservedChord> = []
    var configDiagnostics: [ConfigDiagnostic] = []

    static let builtIn = GeneralConfig(
        cursorStyle: .block,
        cursorBlink: true,
        cursorThickness: 2,
        optionAsAlt: true,
        fontThicken: false,
        scrollMultiplier: 1.5,
        cursorShader: nil,
        backgroundAlpha: 1,
        themeName: nil,
        accentColor: nil,
        fontName: "JetBrainsMono Nerd Font Mono",
        fontSize: 14,
        windowChrome: true,
        backdropAlpha: 0.82,
        windowGutter: 8,
        panelGap: 8,
        bottomDrawerFraction: 0.28,
        rightDrawerFraction: 0.30,
        drawerResizeStep: 40,
        maxDrawerFraction: 0.7,
        reduceMotion: .system,
        agentNotifications: true,
        attentionToast: .off,
        completionToast: .off,
        toastDuration: Motion.Linger.toast,
        automaticUpdateChecks: true,
        debug: false,
        shell: nil,
        shellArgs: [],
        term: ShellIntegrationLaunch.defaultTerm,
        tabInheritCWD: false,
        ai: nil,
        floats: [],
        keymap: KeymapDefaults.map)

    /// Starts at `builtIn` because a lazy loading default would run a main-thread-only call on any thread.
    static private(set) var current: GeneralConfig = .builtIn

    @MainActor
    static func reloadCurrent() { current = ConfigLoader.loadGeneralConfig() }

    #if DEBUG
        static func setCurrentForTesting(_ config: GeneralConfig) { current = config }
    #endif

    var listedAgents: [String] {
        let legacy = ai.flatMap(AgentRoster.program(of:))?.lowercased()
        return legacy.map { agents.contains($0) ? agents : agents + [$0] } ?? agents
    }

    var sshHostAliases: [String] { sshHosts.map(\.alias) }

    func sshHost(_ host: SSHHostID) -> SSHHostEntry {
        sshHosts.first { $0.alias == host.alias } ?? SSHHostEntry(alias: host.alias)
    }

    func displayName(of host: SSHHostID) -> String { sshHost(host).displayName }

    var terminalBehavior: TerminalBehavior {
        TerminalBehavior(
            cursorStyle: cursorStyle, cursorBlink: cursorBlink, cursorThickness: cursorThickness,
            optionAsAlt: optionAsAlt, fontThicken: fontThicken, scrollMultiplier: scrollMultiplier,
            cursorShader: cursorShader, backgroundAlpha: backgroundAlpha)
    }
}
