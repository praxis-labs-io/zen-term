import AppKit
import AppLog
import TerminalKit
import UniformTypeIdentifiers

// Programs that take images read their own machine's clipboard on Ctrl+V, so this Mac's image goes there first.
@MainActor
final class MachineImagePaste {
    typealias Hold = @MainActor (NSResponder?) -> HeldPaneInput?
    typealias SetImage = @Sendable (Data, String) async throws -> Void

    nonisolated enum Failure: Equatable, Sendable {
        case tooLarge, notAMac, notCopied
    }

    static let holdLimit: Duration = .seconds(10)
    // Under the hold limit by the 8 MB upload, so a copy that ends the hold rarely lands after the held Ctrl+V.
    static let copyTimeout: TimeInterval = 5
    private static let reservable: NSEvent.ModifierFlags = [.command, .shift, .option, .control]
    private static let imageTypes: [NSPasteboard.PasteboardType] = [.png, .tiff]
    private static let ansiV: UInt16 = 9
    private static let controlV = TerminalKey(keyCode: ansiV, modifiers: .control, unshiftedCodepoint: 0x76)

    let pasteboard: NSPasteboard
    var holdLimit: Duration
    private let hold: Hold
    private let setImage: SetImage
    // One copy at a time, so each Ctrl+V reaches its machine after its own image does.
    private var lastCopy: Task<Void, Never>?
    private var notMacs: Set<String> = []

    init(
        pasteboard: NSPasteboard = .general, holdLimit: Duration = holdLimit, hold: @escaping Hold,
        setImage: @escaping SetImage
    ) {
        self.pasteboard = pasteboard
        self.holdLimit = holdLimit
        self.hold = hold
        self.setImage = setImage
    }

    @discardableResult
    func keyReachedFocus(
        _ event: NSEvent, at responder: NSResponder?, onFailure: @escaping @MainActor (ToastContent) -> Void
    ) -> Task<Void, Never>? {
        guard Self.isImagePasteKey(event), Self.holdsImage(pasteboard) else { return nil }
        return copyImage(toPaneAt: responder, onFailure: onFailure)
    }

    // Cmd+V of an image alone presses Ctrl+V, so the program reads the image as it would from the key.
    @discardableResult
    func pressControlV(
        into surface: TerminalSurface, onFailure: @escaping @MainActor (ToastContent) -> Void
    ) -> Task<Void, Never>? {
        let copy = copyImage(toPaneAt: surface.view, onFailure: onFailure)
        surface.press(Self.controlV)
        return copy
    }

    private func copyImage(
        toPaneAt responder: NSResponder?, onFailure: @escaping @MainActor (ToastContent) -> Void
    ) -> Task<Void, Never>? {
        guard let held = hold(responder) else { return nil }
        let machine = held.machine
        guard !notMacs.contains(machine) else {
            held.release()
            return nil
        }
        let finish = Finish(held: held) { [weak self] failure in
            if failure == .notAMac { self?.notMacs.insert(machine) }
            onFailure(Self.toast(failure, machine: machine))
        }
        let limit = holdLimit
        finish.timer = Task { @MainActor in
            guard (try? await Task.sleep(for: limit)) != nil else { return }
            finish(.notCopied)
        }
        let source = ImageSource(pasteboard: pasteboard.name, changeCount: pasteboard.changeCount)
        let setImage = setImage
        let earlier = lastCopy
        let copy = Task { @MainActor [weak self] in
            if await source.holdsOnlyOtherFiles() { finish(nil) }
            await earlier?.value
            guard finish.isHolding else { return }
            guard self?.notMacs.contains(machine) != true else { return finish(nil) }
            let png: Data
            switch await source.read() {
            case .png(let data): png = data
            case .notAnImage: return finish(nil)
            case .unreadable: return finish(.notCopied)
            }
            guard finish.isHolding else { return }
            finish(await Self.send(png, to: machine, setImage))
        }
        lastCopy = copy
        return copy
    }

    // The layout's character, or the V key on a layout without Latin letters, as the terminal encodes Ctrl+V.
    static func isImagePasteKey(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, !event.isARepeat, event.modifierFlags.intersection(reservable) == .control,
            let typed = event.charactersIgnoringModifiers?.lowercased()
        else { return false }
        return typed == "v" || (event.keyCode == ansiV && !typed.allSatisfy(\.isASCII))
    }

    // Types only: reading the data can wait on the app that promised it. Whether a file is an image is read off main.
    static func holdsImage(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.availableType(from: imageTypes + [.fileURL]) != nil
    }

    static func toast(_ failure: Failure, machine: String) -> ToastContent {
        let message =
            switch failure {
            case .tooLarge:
                "The image is over \(TerminalServer.maxPasteboardImageBytes >> 20) MB, so it did not reach \(machine). "
                    + "The paste there used its own clipboard."
            case .notAMac:
                "\(machine) is not a Mac, so the image did not reach it. The paste there used its own clipboard."
            case .notCopied: "The image did not reach \(machine), so the paste there used its own clipboard."
            }
        return ToastContent(variant: .warning, title: "Image Not Copied", message: message)
    }

    @concurrent
    private static func send(_ png: Data, to machine: String, _ setImage: SetImage) async -> Failure? {
        do {
            try await setImage(png, machine)
            return nil
        } catch TerminalServer.PasteboardImageFailure.tooLarge {
            return .tooLarge
        } catch TerminalServer.PasteboardImageFailure.notAMac {
            return .notAMac
        } catch {
            Log.warning("the clipboard image did not reach \(machine): \(error)", category: .surface)
            return .notCopied
        }
    }

    // Read off main by name, since a promised image renders in the app that copied it.
    // A copy queued behind another sends the image of its own keypress or none.
    nonisolated struct ImageSource: Sendable {
        enum Read: Equatable {
            case png(Data)
            case notAnImage, unreadable
        }

        let pasteboard: NSPasteboard.Name
        let changeCount: Int

        @concurrent
        func read() async -> Read {
            let pasteboard = NSPasteboard(name: pasteboard)
            guard pasteboard.changeCount == changeCount else { return .unreadable }
            let files = TerminalPaste.files(on: pasteboard)
            let read =
                if files.isEmpty {
                    pasteboard.data(forType: .png).map(Read.png) ?? Self.png(from: pasteboard.data(forType: .tiff))
                } else if let file = Self.imageFile(in: files) {
                    Self.png(of: file)
                } else {
                    Read.notAnImage
                }
            return pasteboard.changeCount == changeCount ? read : .unreadable
        }

        // Known before the queue, so a file that is not an image never waits on another pane's upload.
        @concurrent
        func holdsOnlyOtherFiles() async -> Bool {
            let pasteboard = NSPasteboard(name: pasteboard)
            guard pasteboard.changeCount == changeCount else { return false }
            let files = TerminalPaste.files(on: pasteboard)
            return !files.isEmpty && Self.imageFile(in: files) == nil && pasteboard.changeCount == changeCount
        }

        // The file's own bytes, since a file copied in Finder brings its icon as the clipboard's image.
        private static func imageFile(in files: [URL]) -> URL? {
            guard files.count == 1, let file = files.first,
                let type = try? file.resourceValues(forKeys: [.contentTypeKey]).contentType,
                NSBitmapImageRep.imageTypes.contains(type.identifier)
            else { return nil }
            return file
        }

        // The type can come from the file's extension, so only bytes that are a PNG go as they are.
        private static func png(of file: URL) -> Read {
            guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return .unreadable }
            let isPNG =
                data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
                && NSBitmapImageRep(data: data) != nil
            return isPNG ? .png(data) : png(from: data)
        }

        private static func png(from image: Data?) -> Read {
            image.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }.map(Read.png)
                ?? .unreadable
        }
    }

    // The copy and the hold limit race; whichever ends first sends the held input.
    @MainActor
    private final class Finish {
        var timer: Task<Void, Never>?
        private var held: HeldPaneInput?
        private let fail: @MainActor (Failure) -> Void

        init(held: HeldPaneInput, fail: @escaping @MainActor (Failure) -> Void) {
            self.held = held
            self.fail = fail
        }

        var isHolding: Bool { held != nil }

        func callAsFunction(_ failure: Failure?) {
            guard let held else { return }
            self.held = nil
            timer?.cancel()
            held.release()
            if let failure { fail(failure) }
        }
    }
}
