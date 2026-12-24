import AppKit

// What a window shows of the update flow: one entry point in its sidebar, or the dialog it opens.
@MainActor
protocol UpdateDisplay: AnyObject {
    func showUpdateEntry(_ entry: UpdateEntryPoint?)
    var updateDialog: UpdateDialog? { get }
    func presentUpdateDialog(_ dialog: UpdateDialog)
    func closeUpdateDialog()
}
