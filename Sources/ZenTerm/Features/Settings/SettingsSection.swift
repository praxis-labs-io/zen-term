import AppKit

protocol SettingsSection: AnyObject {
    var landing: SettingsLanding { get }
    var rows: [SettingsRowDescription] { get }
    var footer: ModalActionBar? { get }
    var hasUnsavedChanges: Bool { get }
    var onExitToNav: (() -> Void)? { get set }
    func makeDetailView() -> NSView
    func detailStops() -> [NSView]
    func sectionWillHide()
    func sectionWillDismiss()
    func reapplyTheme()
}

protocol SettingsCountReporting: AnyObject {
    var onCountChange: (() -> Void)? { get set }
    var count: Int { get }
    var countedNavTitle: String { get }
}

protocol ResettableSettingsSection: SettingsSection {
    var onReset: ((ConfirmPrompt, @escaping (Bool) -> Void, NSView) -> Void)? { get set }
}

extension SettingsSection {
    var rows: [SettingsRowDescription] { [] }
    var navTitle: String { landing.navTitle ?? "Settings" }
    var hasUnsavedChanges: Bool { false }
    func sectionWillHide() {}
    func sectionWillDismiss() {}
    func reapplyTheme() {}
}
