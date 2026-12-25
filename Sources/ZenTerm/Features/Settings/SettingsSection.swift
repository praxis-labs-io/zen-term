import AppKit

protocol SettingsSection: AnyObject {
    var landing: SettingsLanding { get }
    var footer: ModalActionBar? { get }
    var detailTitle: String { get }
    var detailFooter: ModalActionBar? { get }
    var onDetailChromeChange: (() -> Void)? { get set }
    var isShowingOverlaidCard: Bool { get }
    var isBusy: Bool { get }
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
    var navTitle: String { landing.navTitle ?? "Settings" }
    var detailTitle: String {
        (self as? SettingsCountReporting)?.countedNavTitle ?? navTitle
    }
    var detailFooter: ModalActionBar? { footer }
    var isShowingOverlaidCard: Bool { false }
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
