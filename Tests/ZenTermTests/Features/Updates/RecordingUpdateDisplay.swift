import AppKit

@testable import ZenTerm

// A window's side of the update flow. Like the window, it drops its dialog before it animates that dialog out.
@MainActor
final class RecordingUpdateDisplay: UpdateDisplay {
    private(set) var entries: [UpdateEntryPoint?] = []
    private(set) var updateDialog: UpdateDialog?
    var refusesDialogs = false

    var entry: UpdateEntryPoint? { entries.last ?? nil }

    func showUpdateEntry(_ entry: UpdateEntryPoint?) { entries.append(entry) }

    func presentUpdateDialog(_ dialog: UpdateDialog) {
        guard !refusesDialogs else { return }
        updateDialog = dialog
    }

    func closeUpdateDialog() {
        guard let dialog = updateDialog else { return }
        updateDialog = nil
        dialog.animateOut {}
    }
}
