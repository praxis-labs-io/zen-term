import Foundation
import ServerKit
import ZenTermCore

// Tells a config that still holds a retired setting or default, once, what replaced it.
@MainActor
final class RetiredSettingNotice {
    struct Setting {
        let shownKey: String
        let toast: ToastContent
        var asksUntilAnswered = false
        let isHeld: @MainActor (_ configText: String) -> Bool
    }

    private let setting: Setting
    private let defaults: UserDefaults
    private let canShow: () -> Bool
    private let show: (ToastContent) -> Bool
    private(set) var heldConfig: String?
    private var launchWindowsOpen = false
    private var shownThisLaunch = false

    init(
        _ setting: Setting, defaults: UserDefaults = .standard, canShow: @escaping () -> Bool = { true },
        show: @escaping (ToastContent) -> Bool
    ) {
        self.canShow = canShow
        self.setting = setting
        self.defaults = defaults
        self.show = show
    }

    func readConfig(at url: URL) {
        guard !defaults.bool(forKey: setting.shownKey) else { return }
        DispatchQueue.global(qos: .utility).async {
            let text = (try? ConfigFileIO.readExistingOrEmpty(url)) ?? ""
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.configRead(text) }
            }
        }
    }

    func configRead(_ text: String) {
        guard !defaults.bool(forKey: setting.shownKey), setting.isHeld(text) else { return }
        heldConfig = text
        if launchWindowsOpen { surface() }
    }

    func launchWindowsOpened() {
        launchWindowsOpen = true
        if !shownThisLaunch { surface() }
    }

    // A config read while no window was open found nowhere to show its toast.
    func windowOpened() {
        if launchWindowsOpen, !shownThisLaunch { surface() }
    }

    func windowHoldingItClosed() {
        shownThisLaunch = false
        surface()
    }

    func settle() {
        heldConfig = nil
        defaults.set(true, forKey: setting.shownKey)
    }

    private func surface() {
        guard heldConfig != nil, canShow(), show(setting.toast) else { return }
        shownThisLaunch = true
        if !setting.asksUntilAnswered { defaults.set(true, forKey: setting.shownKey) }
    }
}

extension RetiredSettingNotice.Setting {
    static let sessionPersistence = Self(
        shownKey: "RetiredSessionPersistenceNoticeShown",
        toast: ToastContent(
            variant: .info, title: "Session Persistence Removed",
            message: "The session-persistence setting is gone.\nPrograms keep running in ZenTerm Server."),
        isHeld: turnsOffSessionPersistence)

    // Nothing installs on its own: an `ssh-host` line may name a host that should never run ZenTerm Server.
    static let remoteHosts = Self(
        shownKey: "RetiredRemoteHostsNoticeShown",
        toast: ToastContent(
            variant: .info, title: "Remote Hosts Are Now Machines",
            message: "Remote hosts no longer open as workspaces.\nAdd one as a machine to work on it."),
        isHeld: { !FormerRemoteHosts.aliases(inConfig: $0).isEmpty })

    static let cursorShader = Self(
        shownKey: "RetiredCursorShaderNoticeShown",
        toast: ToastContent(
            variant: .info, title: "Cursor Shader Is Now Cursor Trail",
            message: "The trail now crosses between panes.\nChange it in Settings → Appearance."),
        isHeld: turnsOnTheTrailWithAShader)

    // The trail is off by default, so one that no `cursor-trail` line names came from a former shader.
    private nonisolated static func turnsOnTheTrailWithAShader(_ configText: String) -> Bool {
        let named = configText.split(whereSeparator: \.isNewline).compactMap { configEntry(line: String($0))?.key }
        return !named.contains("cursor-trail")
            && parseConfig(text: configText, composed: nil, platform: .mac, home: "").config.cursorTrail
    }

    private nonisolated static func turnsOffSessionPersistence(_ configText: String) -> Bool {
        var value: String?
        for rawLine in configText.split(whereSeparator: \.isNewline) {
            let line = configLine(line: String(rawLine)).text
            guard let equals = line.firstIndex(of: "="),
                line[..<equals].trimmingCharacters(in: .whitespaces) == "session-persistence"
            else { continue }
            let assigned = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces).lowercased()
            if assigned == "true" || assigned == "false" { value = assigned }
        }
        return value == "false"
    }
}
