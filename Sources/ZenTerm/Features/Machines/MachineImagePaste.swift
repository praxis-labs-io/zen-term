import AppKit
import AppLog
import TerminalKit

// Programs that take images read their own machine's clipboard on Ctrl+V, so this Mac's image goes there first.
@MainActor
final class MachineImagePaste {
    typealias Hold = @MainActor (NSResponder?) -> HeldPaneInput?
    typealias SetImage = @Sendable (Data, String) async throws -> Void

    nonisolated enum Failure: Equatable, Sendable {
        case tooLarge, notCopied
    }

    static let copyTimeout: TimeInterval = 10
    private static let reservable: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

    private let pasteboard: NSPasteboard
    private let holdLimit: Duration
    private let hold: Hold
    private let setImage: SetImage

    init(
        pasteboard: NSPasteboard = .general, holdLimit: Duration = .seconds(copyTimeout), hold: @escaping Hold,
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
        guard Self.isImagePasteKey(event), let image = Self.image(on: pasteboard), let held = hold(responder) else {
            return nil
        }
        let machine = held.machine
        let finish = Finish(held: held) { onFailure(Self.toast($0, machine: machine)) }
        let limit = holdLimit
        finish.timer = Task { @MainActor in
            guard (try? await Task.sleep(for: limit)) != nil else { return }
            finish(.notCopied)
        }
        let setImage = setImage
        return Task { @MainActor in
            finish(await Self.copy(image, to: machine, setImage))
        }
    }

    static func isImagePasteKey(_ event: NSEvent) -> Bool {
        event.type == .keyDown && !event.isARepeat && event.modifierFlags.intersection(reservable) == .control
            && event.charactersIgnoringModifiers?.lowercased() == "v"
    }

    static func image(on pasteboard: NSPasteboard) -> PasteboardImage? {
        if let png = pasteboard.data(forType: .png) { return .png(png) }
        return pasteboard.data(forType: .tiff).map(PasteboardImage.tiff)
    }

    static func toast(_ failure: Failure, machine: String) -> ToastContent {
        let message =
            switch failure {
            case .tooLarge:
                "The image is over 8 MB, so it did not reach \(machine). The paste there used its own clipboard."
            case .notCopied: "The image did not reach \(machine), so the paste there used its own clipboard."
            }
        return ToastContent(variant: .warning, title: "Image Not Copied", message: message)
    }

    @concurrent
    private static func copy(_ image: PasteboardImage, to machine: String, _ setImage: SetImage) async -> Failure? {
        guard let png = image.png else { return .notCopied }
        do {
            try await setImage(png, machine)
            return nil
        } catch TerminalServer.PasteboardImageFailure.tooLarge {
            return .tooLarge
        } catch {
            Log.warning("the clipboard image did not reach \(machine): \(error)", category: .surface)
            return .notCopied
        }
    }

    nonisolated enum PasteboardImage: Equatable, Sendable {
        case png(Data)
        case tiff(Data)

        var png: Data? {
            switch self {
            case .png(let data): data
            case .tiff(let data): NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
            }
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

        func callAsFunction(_ failure: Failure?) {
            guard let held else { return }
            self.held = nil
            timer?.cancel()
            held.release()
            if let failure { fail(failure) }
        }
    }
}
