import AppKit
import ZenTermCore

protocol SettingsSection: AnyObject {
    var landing: SettingsLanding { get }
    var rows: [SettingsRowDescription] { get }
    var footer: ModalActionBar? { get }
    var detailTitle: String { get }
    var detailHeaderView: NSView? { get }
    var detailFooter: ModalActionBar? { get }
    var detailFooterView: NSView? { get }
    var onDetailChromeChange: (() -> Void)? { get set }
    var isShowingOverlaidCard: Bool { get }
    func handleEscape() -> Bool
    var protectsDraftOnNavigation: Bool { get }
    var isBusy: Bool { get }
    var hasUnsavedChanges: Bool { get }
    var onExitToNav: (() -> Void)? { get set }
    func makeDetailView() -> NSView
    func detailStops() -> [NSView]
    func focusRow(_ row: SettingsRowDescription)
    func sectionWillHide()
    func sectionWillDismiss()
    func reapplyTheme()
}

protocol EditingSettingsSection: SettingsSection {
    var owner: SettingsOverlay? { get set }
    var page: SettingsEditorPage? { get }
    func finishEditing()
    func openAddFromSearch()
    func owns(_ chord: KeyChord) -> Bool
    func handle(_ chord: KeyAction) -> Bool
    func performKeyEquivalent(with event: NSEvent) -> Bool
    var blocksEditorInput: Bool { get }
    func cancelActiveStep() -> Bool
}

extension EditingSettingsSection {
    var detailHeaderView: NSView? { page?.header }
    var detailFooter: ModalActionBar? { page?.footer ?? footer }
    var detailFooterView: NSView? { page?.footerView }
    var protectsDraftOnNavigation: Bool { page != nil }

    func owns(_ chord: KeyChord) -> Bool { false }
    func handle(_ chord: KeyAction) -> Bool { false }
    func performKeyEquivalent(with event: NSEvent) -> Bool { false }
    var blocksEditorInput: Bool { false }

    func cancelActiveStep() -> Bool { false }

    func handleEscape() -> Bool {
        guard page != nil else { return false }
        if cancelActiveStep() { return true }
        guard !isBusy, owner?.isShowingOverlaidCard != true else { return true }
        if hasUnsavedChanges {
            owner?.leave { [weak self] in self?.finishEditing() }
        } else {
            finishEditing()
        }
        return true
    }

    func makeEditorPage() -> SettingsEditorPage {
        SettingsEditorPage(
            owner: owner, destination: navTitle, exitToNav: { [weak self] in self?.onExitToNav?() },
            onBack: { [weak self] in _ = self?.handleEscape() })
    }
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
    var detailFooterView: NSView? { nil }
    var isShowingOverlaidCard: Bool { false }
    func handleEscape() -> Bool { false }
    func focusRow(_ row: SettingsRowDescription) {
        guard let target = detailStops().first else { return }
        target.window?.makeFirstResponder(target)
        KeyboardFocus.reveal(target, among: detailStops())
    }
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
