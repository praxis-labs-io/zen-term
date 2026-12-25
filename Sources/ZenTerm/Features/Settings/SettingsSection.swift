import AppKit

protocol SettingsSection: AnyObject {
    var landing: SettingsLanding { get }
    var rows: [SettingsRowDescription] { get }
    var footer: ModalActionBar? { get }
    var detailTitle: String { get }
    var detailHeaderView: NSView? { get }
    var detailFooter: ModalActionBar? { get }
    var onDetailChromeChange: (() -> Void)? { get set }
    var isShowingOverlaidCard: Bool { get }
    func handleEscape() -> Bool
    var protectsDraftOnNavigation: Bool { get }
    var isBusy: Bool { get }
    var hasUnsavedChanges: Bool { get }
    var onExitToNav: (() -> Void)? { get set }
    func makeDetailView() -> NSView
    func detailStops() -> [NSView]
    func sectionWillHide()
    func sectionWillDismiss()
    func reapplyTheme()
}

protocol ResettableSettingsSection: SettingsSection {
    var onReset: ((ConfirmPrompt, @escaping (Bool) -> Void, NSView) -> Void)? { get set }
}

extension SettingsSection {
    var rows: [SettingsRowDescription] { [] }
    var navTitle: String { landing.navTitle ?? "Settings" }
    var detailTitle: String { landing == .support ? "Report an Issue" : navTitle }
    var detailHeaderView: NSView? { nil }
    var detailFooter: ModalActionBar? { footer }
    var isShowingOverlaidCard: Bool { false }
    func handleEscape() -> Bool { false }
    var protectsDraftOnNavigation: Bool { false }
    var isBusy: Bool { false }
    var onDetailChromeChange: (() -> Void)? {
        get { nil }
        set {}
    }
    var hasUnsavedChanges: Bool { false }
    func sectionWillHide() {}
    func sectionWillDismiss() {}
    func reapplyTheme() {}
}
