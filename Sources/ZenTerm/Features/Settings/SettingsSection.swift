import AppKit

protocol SettingsSection: AnyObject {
    var landing: SettingsLanding { get }
    var footer: ModalActionBar? { get }
    var onExitToNav: (() -> Void)? { get set }
    func makeDetailView() -> NSView
    func detailStops() -> [NSView]
    func sectionWillHide()
    func reapplyTheme()
}

extension SettingsSection {
    var navTitle: String { landing.navTitle ?? "Settings" }
    func sectionWillHide() {}
    func reapplyTheme() {}
}
