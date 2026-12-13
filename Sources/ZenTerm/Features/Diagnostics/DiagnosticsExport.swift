import AppKit
import AppLog
import ServerKit
import TerminalKit
import UniformTypeIdentifiers

// Export Diagnostics: asks where to save, builds the bundle off the main thread, and toasts how it went.
@MainActor
enum DiagnosticsExport {
    static func run(over window: NSWindow, directStarts: String?, toast: @escaping (ToastContent) -> Void) {
        let panel = NSSavePanel()
        panel.title = "Export Diagnostics"
        panel.nameFieldStringValue = "ZenTerm Diagnostics.zip"
        panel.allowedContentTypes = [.zip]
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let destination = panel.url else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                let failure = build(to: destination, directStarts: directStarts)
                DispatchQueue.main.async {
                    toast(
                        failure.map(failedToast(reason:)) ?? exportedToast(file: destination.lastPathComponent))
                }
            }
        }
    }

    static func exportedToast(file: String) -> ToastContent {
        ToastContent(
            variant: .positive, title: "Diagnostics Exported",
            message: "Saved \(file). It holds your logs and system info.")
    }

    static func failedToast(reason: String) -> ToastContent {
        ToastContent(
            variant: .warning, title: "Export Failed", message: "Couldn't write the diagnostics file: \(reason)")
    }

    // Answers why the bundle could not be written, or nil once it is.
    private nonisolated static func build(to destination: URL, directStarts: String?) -> String? {
        let session = ServerIdentity.session(flavor: SocketFlavor.current)
        let builder = DiagnosticsBundleBuilder(
            report: .current(), logFiles: Log.fileSink?.fileURLs ?? [],
            serverState: ServerIdentity.stateFolder(of: session, environment: ProcessInfo.processInfo.environment),
            serverStatus: directStarts.map {
                TerminalServer.statusReport(
                    executable: ServerIdentity.executable(
                        bundleURL: Bundle.main.bundleURL, executable: ServerIdentity.build),
                    session: session, environment: [:]) + "\n" + $0
            })
        do {
            try builder.build(to: destination)
            Log.info("diagnostics exported to \(destination.lastPathComponent)", category: .app)
            return nil
        } catch {
            Log.error("diagnostics export failed: \(error.localizedDescription)", category: .app)
            return error.localizedDescription
        }
    }
}
