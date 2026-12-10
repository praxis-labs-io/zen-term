import AppKit
import AppLog
import ServerKit
import TerminalKit

// Cmd+V into a pane. A pane on another machine gets copied files sent there first, since their paths here mean nothing there.
@MainActor
final class ClipboardPaste {
    typealias RemoteAddress = @MainActor (NSResponder?) -> String?
    typealias Put = @Sendable (Data, String, String) async throws -> String

    nonisolated enum Refusal: Equatable, Sendable {
        case folder, tooLarge, notSent
    }

    // zen-server's `terminal.put` takes 8 MB at most.
    nonisolated static let maxFileBytes = 8 << 20

    private let imagePaste: MachineImagePaste
    private let remoteAddress: RemoteAddress
    private let put: Put
    // One send at a time per pane, so each Cmd+V's paths land in the order of the presses.
    private var lastSends: [String: Task<Void, Never>] = [:]

    init(imagePaste: MachineImagePaste, remoteAddress: @escaping RemoteAddress, put: @escaping Put) {
        self.imagePaste = imagePaste
        self.remoteAddress = remoteAddress
        self.put = put
    }

    @discardableResult
    func paste(
        into surface: TerminalSurface, onFailure: @escaping @MainActor (ToastContent) -> Void
    ) -> Task<Void, Never>? {
        switch TerminalPaste(imagePaste.pasteboard) {
        case .files(let files):
            guard let typed = TerminalPaste.typed(paths: files.map(\.path)) else {
                onFailure(Self.controlCharacterToast)
                return nil
            }
            guard let address = remoteAddress(surface.view) else {
                surface.paste(typed)
                return nil
            }
            return send(files, beside: address, into: surface, onFailure: onFailure)
        case .image:
            return imagePaste.pressControlV(into: surface, onFailure: onFailure)
        case .text(let text):
            surface.paste(text)
            return nil
        case nil:
            return nil
        }
    }

    static let controlCharacterToast = ToastContent(
        variant: .warning, title: "Paths Not Pasted",
        message: "A copied file's name has a line break or another control character, so no path was pasted.")

    static func toast(_ refused: [(name: String, why: Refusal)], machine: String) -> ToastContent {
        let sentences = refused.map { name, why in
            switch why {
            case .folder: "\(name) is a folder, so it was not sent to \(machine)."
            case .tooLarge: "\(name) is over \(maxFileBytes >> 20) MB, so it was not sent to \(machine)."
            case .notSent: "\(name) did not reach \(machine)."
            }
        }
        let title = refused.count == 1 ? "File Not Sent" : "Files Not Sent"
        return ToastContent(variant: .warning, title: title, message: sentences.joined(separator: " "))
    }

    private func send(
        _ files: [URL], beside address: String, into surface: TerminalSurface,
        onFailure: @escaping @MainActor (ToastContent) -> Void
    ) -> Task<Void, Never> {
        let put = put
        let earlier = lastSends[address]
        let send = Task { @MainActor [weak surface] in
            await earlier?.value
            let sent = await Self.send(files, beside: address, put)
            if let typed = TerminalPaste.typed(paths: sent.there) {
                surface?.paste(typed)
            } else if !sent.there.isEmpty {
                onFailure(Self.controlCharacterToast)
            }
            if !sent.refused.isEmpty {
                onFailure(Self.toast(sent.refused, machine: TerminalAddress.machine(of: address) ?? address))
            }
        }
        lastSends[address] = send
        Task { @MainActor [weak self] in
            await send.value
            if self?.lastSends[address] == send { self?.lastSends[address] = nil }
        }
        return send
    }

    @concurrent
    private static func send(
        _ files: [URL], beside address: String, _ put: Put
    ) async -> (there: [String], refused: [(name: String, why: Refusal)]) {
        var there: [String] = []
        var refused: [(name: String, why: Refusal)] = []
        for file in files {
            let name = file.lastPathComponent
            let target = file.resolvingSymlinksInPath()
            let values = try? target.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            if values?.isDirectory == true {
                refused.append((name, .folder))
            } else if (values?.fileSize ?? 0) > maxFileBytes {
                refused.append((name, .tooLarge))
            } else {
                do {
                    there.append(try await put(try Data(contentsOf: target), name, address))
                } catch {
                    Log.warning("a copied file did not reach \(address): \(error)", category: .surface)
                    refused.append((name, .notSent))
                }
            }
        }
        return (there, refused)
    }
}
