import AppKit

protocol SettingsSection: AnyObject {
    var landing: SettingsLanding { get }
    var footer: ModalActionBar? { get }
    var hasUnsavedChanges: Bool { get }
    var onExitToNav: (() -> Void)? { get set }
    func makeDetailView() -> NSView
    func detailStops() -> [NSView]
    func sectionWillHide()
    func sectionWillDismiss()
    func reapplyTheme()
}

extension SettingsSection {
    var navTitle: String { landing.navTitle ?? "Settings" }
    var hasUnsavedChanges: Bool { false }
    func sectionWillHide() {}
    func sectionWillDismiss() {}
    func reapplyTheme() {}
}
