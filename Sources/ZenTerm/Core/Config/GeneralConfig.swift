import CoreGraphics
import Foundation
import TerminalKit
import ZenTermCore

/// Reads nothing from `Theme`, so the dependency on it stays one-way.
struct GeneralConfig: Equatable {
    enum ReduceMotion: Equatable { case system, on, off }
    enum ToastDismissal: Equatable { case off, sticky, auto }

    enum IconStyle: String, CaseIterable {
        case solid
        case tinted
        case neutral

        var displayName: String {
            switch self {
            case .tinted: return "Tinted"
            case .neutral: return "Neutral"
            case .solid: return "Solid"
            }
        }
    }

    enum TabBarPosition: String, CaseIterable {
        case bottom
        case top

        var displayName: String {
            switch self {
            case .bottom: return "Bottom"
            case .top: return "Top"
            }
        }
    }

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
    var panelGap: CGFloat
    var bottomDrawerFraction: CGFloat
    var rightDrawerFraction: CGFloat
    var drawerResizeStep: CGFloat
    var maxDrawerFraction: CGFloat
    var hiddenToolbarButtons: Set<ToolbarButton> = []
    // Holds names the palette cannot list now, such as a deleted tool float's, so they come back in place.
    var favoriteCommands: [KeyAction] = []
    var paneHeaders = true
    var tabBarPosition: TabBarPosition = .bottom
    var machineTiles = true
    var machineTileTitles = false
    // The sidebar lists agent processes, such as a dev server, under their agent.
    var agentProcesses = true
    var iconStyle: IconStyle = .solid

    var reduceMotion: ReduceMotion

    var agentNotifications: Bool

    var attentionToast: ToastDismissal
    var completionToast: ToastDismissal
    var toastDuration: TimeInterval

    var automaticUpdateChecks: Bool

    var menuBarWithWindows = true

    var keepAwakeDisplay = false
    var keepAwakeBatteryStop: Int? = 10
    var keepAwakeGrace: TimeInterval = 60
    static let keepAwakeBatteryStops: [Int?] = [nil, 5, 10, 20]

    var debug: Bool

    var shell: String?
    var shellArgs: [String]
    var tabInheritCWD: Bool
    var tabStartsInWorkspace: Bool

    var ai: String?
    var agents: [String] = []

    var floats: [ToolFloat]
    var keymap: [Chord: KeyAction]
    /// Carried beside `keymap`: an action missing from it is either unbound or a collision.
    var unboundActions: Set<KeyAction> = []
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
        tabInheritCWD: false,
        tabStartsInWorkspace: true,
        ai: nil,
        floats: [],
        keymap: KeymapDefaults.map)

    /// Starts at `builtIn` because a lazy loading default would run a main-thread-only call on any thread.
    static var current: GeneralConfig { AppConfig.state.general }

    static func reloadCurrent() { AppConfig.state.general = ConfigLoader.loadGeneralConfig() }

    #if DEBUG
        static func setCurrentForTesting(_ config: GeneralConfig) { AppConfig.state.general = config }
    #endif

    var listedAgents: [String] {
        let legacy = ai.flatMap { AgentRoster.program(of: $0) }?.lowercased()
        return legacy.map { agents.contains($0) ? agents : agents + [$0] } ?? agents
    }

    // A tab bar at the top lines up with the window buttons, so they always show beside it.
    var showsWindowButtons: Bool { windowChrome || tabBarPosition == .top }

    var terminalBehavior: TerminalBehavior {
        TerminalBehavior(
            cursorStyle: cursorStyle, cursorBlink: cursorBlink, cursorThickness: cursorThickness,
            optionAsAlt: optionAsAlt, fontThicken: fontThicken, scrollMultiplier: scrollMultiplier,
            cursorShader: cursorShader, backgroundAlpha: backgroundAlpha)
    }
}
