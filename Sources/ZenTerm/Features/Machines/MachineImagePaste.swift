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

    private let pasteboard: NSPasteboard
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
        guard Self.isImagePasteKey(event), Self.holdsImage(pasteboard), let held = hold(responder) else { return nil }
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
            await earlier?.value
            guard finish.isHolding else { return }
            guard self?.notMacs.contains(machine) != true else { return finish(nil) }
            finish(await Self.copy(from: source, to: machine, setImage))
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
    private static func copy(from source: ImageSource, to machine: String, _ setImage: SetImage) async -> Failure? {
        let png: Data
        switch source.read() {
        case .png(let data): png = data
        case .notAnImage: return nil
        case .unreadable: return .notCopied
        }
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
    // A copied file's own bytes go, since a file copied in Finder brings its icon as the clipboard's image.
    nonisolated struct ImageSource: Sendable {
        enum Read: Equatable {
            case png(Data)
            case notAnImage, unreadable
        }

        let pasteboard: NSPasteboard.Name
        let changeCount: Int

        func read() -> Read {
            let pasteboard = NSPasteboard(name: pasteboard)
            guard pasteboard.changeCount == changeCount else { return .unreadable }
            let files =
                pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
                as? [URL] ?? []
            let read =
                if files.isEmpty {
                    pasteboard.data(forType: .png).map(Read.png) ?? Self.png(from: pasteboard.data(forType: .tiff))
                } else {
                    Self.image(in: files)
                }
            return pasteboard.changeCount == changeCount ? read : .unreadable
        }

        private static func image(in files: [URL]) -> Read {
            guard files.count == 1, let file = files.first,
                let type = try? file.resourceValues(forKeys: [.contentTypeKey]).contentType, type.conforms(to: .image)
            else { return .notAnImage }
            guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return .unreadable }
            return type.conforms(to: .png) ? .png(data) : png(from: data)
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
