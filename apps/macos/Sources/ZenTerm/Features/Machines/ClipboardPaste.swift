import AppKit
import AppLog
import ServerKit
import TerminalKit

// Cmd+V, Ctrl+V and a file drop into a pane. A pane on another machine gets files and a copied image sent there first,
// since their paths here mean nothing there, and a program there reads that machine's clipboard, never this one.
@MainActor
final class ClipboardPaste {
    typealias RemotePane = @MainActor (NSResponder?) -> (address: String, surface: TerminalSurface)?
    typealias Put = @Sendable (Data, String, String) async throws -> String

    nonisolated enum Refusal: Error, Equatable, Sendable {
        case folder, tooLarge, notSent
    }

    // zen-server's `terminal.put` takes 8 MB at most.
    nonisolated static let maxFileBytes = 8 << 20
    private static let reservable: NSEvent.ModifierFlags = [.command, .shift, .option, .control]
    private static let ansiV: UInt16 = 9
    private static let controlV = TerminalKey(keyCode: ansiV, modifiers: .control, unshiftedCodepoint: 0x76)

    let pasteboard: NSPasteboard
    private let remotePane: RemotePane
    private let put: Put
    // One send at a time per pane, so each paste's paths land in the order of the presses.
    private var lastSends: [String: Task<Void, Never>] = [:]

    init(pasteboard: NSPasteboard = .general, remotePane: @escaping RemotePane, put: @escaping Put) {
        self.pasteboard = pasteboard
        self.remotePane = remotePane
        self.put = put
    }

    @discardableResult
    func paste(
        into surface: TerminalSurface, onFailure: @escaping @MainActor (ToastContent) -> Void
    ) -> Task<Void, Never>? {
        let keypress = Keypress(pasteboard: pasteboard.name, changeCount: pasteboard.changeCount)
        switch TerminalPaste(pasteboard) {
        case .files(let files):
            return paste(files, into: surface, onFailure: onFailure)
        case .image:
            guard let address = remotePane(surface.view)?.address else {
                surface.press(Self.controlV)
                return nil
            }
            return sendImage(keypress, beside: address, into: surface, onFailure: onFailure)
        case .text(let text):
            surface.paste(text)
            return nil
        case nil:
            return nil
        }
    }

    @discardableResult
    func paste(
        _ files: [URL], into surface: TerminalSurface, onFailure: @escaping @MainActor (ToastContent) -> Void
    ) -> Task<Void, Never>? {
        guard let typed = TerminalPaste.typed(paths: files.map(\.path)) else {
            onFailure(Self.controlCharacterToast)
            return nil
        }
        guard let address = remotePane(surface.view)?.address else {
            surface.paste(typed)
            return nil
        }
        return send(files, beside: address, into: surface, onFailure: onFailure)
    }

    // A program on this Mac reads the clipboard itself, and text or nothing leaves Ctrl+V to the program.
    // Nil when the key goes on to the pane.
    func controlV(
        _ event: NSEvent, at responder: NSResponder?, onFailure: @escaping @MainActor (ToastContent) -> Void
    ) -> Task<Void, Never>? {
        guard Self.isControlV(event), let (address, surface) = remotePane(responder) else { return nil }
        let keypress = Keypress(pasteboard: pasteboard.name, changeCount: pasteboard.changeCount)
        let holdsFiles = pasteboard.availableType(from: [.fileURL]) != nil
        let holdsImageAlone =
            pasteboard.availableType(from: [.png, .tiff]) != nil && pasteboard.availableType(from: [.string]) == nil
        guard pasteboard.changeCount == keypress.changeCount else { return nil }
        if holdsFiles { return sendFiles(keypress, beside: address, into: surface, onFailure: onFailure) }
        guard holdsImageAlone else { return nil }
        return sendImage(keypress, beside: address, into: surface, onFailure: onFailure)
    }

    // The clipboard as of one keypress, read off main by name, since a promised type renders in the app that copied it.
    nonisolated struct Keypress: Sendable {
        let pasteboard: NSPasteboard.Name
        let changeCount: Int

        func read<Value>(_ body: (NSPasteboard) -> Value?) -> Value? {
            let pasteboard = NSPasteboard(name: pasteboard)
            guard pasteboard.changeCount == changeCount, let value = body(pasteboard),
                pasteboard.changeCount == changeCount
            else { return nil }
            return value
        }
    }

    // The layout's character, or the V key on a layout without Latin letters, as the terminal encodes Ctrl+V.
    static func isControlV(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, !event.isARepeat, event.modifierFlags.intersection(reservable) == .control,
            let typed = event.charactersIgnoringModifiers?.lowercased()
        else { return false }
        return typed == "v" || (event.keyCode == ansiV && !typed.allSatisfy(\.isASCII))
    }

    static let controlCharacterToast = ToastContent(
        variant: .warning, title: "Paths Not Pasted",
        message: "A file's name has a line break or another control character, so no path was pasted.")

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

    static func imageToast(_ why: Refusal, machine: String) -> ToastContent {
        let message =
            switch why {
            case .tooLarge: "The image is over \(maxFileBytes >> 20) MB, so it was not sent to \(machine)."
            case .folder, .notSent: "The image did not reach \(machine)."
            }
        return ToastContent(variant: .warning, title: "Image Not Sent", message: message)
    }

    private func send(
        _ files: [URL], beside address: String, into surface: TerminalSurface,
        onFailure: @escaping @MainActor (ToastContent) -> Void
    ) -> Task<Void, Never> {
        let put = put
        return enqueue(beside: address, into: surface, onFailure: onFailure) {
            let sent = await Self.send(files, beside: address, put)
            if !sent.refused.isEmpty {
                onFailure(Self.toast(sent.refused, machine: TerminalAddress.machine(of: address) ?? address))
            }
            return sent.there
        }
    }

    // Ctrl+V decides on the types alone, so the file URLs are read off main, at once, before the queue.
    private func sendFiles(
        _ keypress: Keypress, beside address: String, into surface: TerminalSurface,
        onFailure: @escaping @MainActor (ToastContent) -> Void
    ) -> Task<Void, Never> {
        let read = Task { await Self.files(of: keypress) }
        let put = put
        return enqueue(beside: address, into: surface, onFailure: onFailure) {
            let machine = TerminalAddress.machine(of: address) ?? address
            guard let files = await read.value, !files.isEmpty else {
                onFailure(Self.toast([("The copied files", .notSent)], machine: machine))
                return []
            }
            guard TerminalPaste.typed(paths: files.map(\.path)) != nil else {
                onFailure(Self.controlCharacterToast)
                return []
            }
            let sent = await Self.send(files, beside: address, put)
            if !sent.refused.isEmpty { onFailure(Self.toast(sent.refused, machine: machine)) }
            return sent.there
        }
    }

    @concurrent
    private static func files(of keypress: Keypress) async -> [URL]? {
        keypress.read { TerminalPaste.files(on: $0) }
    }

    private func sendImage(
        _ keypress: Keypress, beside address: String, into surface: TerminalSurface,
        onFailure: @escaping @MainActor (ToastContent) -> Void
    ) -> Task<Void, Never> {
        let read = Task { await ClipboardImage.file(of: keypress) }
        let put = put
        return enqueue(beside: address, into: surface, onFailure: onFailure) {
            let machine = TerminalAddress.machine(of: address) ?? address
            switch await ClipboardImage.send(await read.value, beside: address, put) {
            case .success(let there): return [there]
            case .failure(let why):
                onFailure(Self.imageToast(why, machine: machine))
                return []
            }
        }
    }

    private func enqueue(
        beside address: String, into surface: TerminalSurface, onFailure: @escaping @MainActor (ToastContent) -> Void,
        sending: @escaping @MainActor () async -> [String]
    ) -> Task<Void, Never> {
        let earlier = lastSends[address]
        let send = Task { @MainActor [weak surface] in
            await earlier?.value
            let there = await sending()
            if let typed = TerminalPaste.typed(paths: there) {
                surface?.paste(typed)
            } else if !there.isEmpty {
                onFailure(Self.controlCharacterToast)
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
                    Log.warning("a file did not reach \(address): \(error)", category: .surface)
                    refused.append((name, .notSent))
                }
            }
        }
        return (there, refused)
    }
}
