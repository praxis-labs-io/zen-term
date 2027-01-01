import AppKit
import TerminalKit
import ZenTermCore

public final class RecordingSurface: NSObject, TerminalSurface {
    public final class ResizingView: NSView {
        public var onResize: (() -> Void)?
        public var markedText = ""
        override public var acceptsFirstResponder: Bool { true }
        override public func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            onResize?()
        }
    }

    override public init() {
        super.init()
        #if DEBUG
            SurfaceRegistry.add(self)
        #endif
    }

    public let resizingView = ResizingView()
    public var view: NSView { resizingView }
    public weak var delegate: TerminalSurfaceDelegate?
    public var title = ""
    public private(set) var isFocused = false
    public var lastConfig: TerminalSurfaceConfig?
    public var currentDirectory: URL?
    public var isBusy = false
    public var hasTakenInput = false
    public var foreground: ForegroundProgram?
    public private(set) var interruptCount = 0
    public var interruptSucceeds = true
    public func interrupt(_ done: @escaping (Bool) -> Void) {
        interruptCount += 1
        done(interruptSucceeds)
    }
    public var backgroundOverride: Rgb?
    public var linkState = TerminalLinkState.connected
    public var sizeOwner: TerminalSizeOwner?
    public var terminated = false
    public var failOnStart = false
    public private(set) var startCount = 0
    public private(set) var isStarted = false
    public func start(_ config: TerminalSurfaceConfig) {
        guard !terminated else { return }
        startCount += 1
        isStarted = !failOnStart
        lastConfig = config
        if let theme = config.theme, let behavior = config.behavior {
            lastAppearance = (theme, behavior)
        }
        if let fontSize = config.fontSize { fontSizes.append(fontSize) }
        if failOnStart {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.delegate?.surfaceDidFailToStart(self)
            }
        }
    }
    public private(set) var lastAppearance: (theme: TerminalTheme, behavior: TerminalBehavior)?
    public func applyAppearance(theme: TerminalTheme, behavior: TerminalBehavior) {
        lastAppearance = (theme, behavior)
    }
    public private(set) var fontSizes: [CGFloat] = []
    public var lastFontSize: CGFloat? { fontSizes.last }
    public func setFontSize(_ points: CGFloat) { fontSizes.append(points) }

    public private(set) var focusCount = 0
    // Mirrors the backend: only a real responder move reports focused, so an unmounted or already focused view reports nothing.
    public func focus() {
        let window = resizingView.window
        let moved = window?.firstResponder !== resizingView && window?.makeFirstResponder(resizingView) == true
        isFocused = true
        focusCount += 1
        if moved { focusRenders.append(true) }
    }
    public private(set) var closer: TerminalCloser?
    public func terminate(by closer: TerminalCloser) {
        terminated = true
        self.closer = closer
        isStarted = false
    }
    public private(set) var focusRenders: [Bool] = []
    public func setFocused(_ focused: Bool) { focusRenders.append(focused) }
    public private(set) var sizeSyncHolds = 0
    public func setSizeSyncSuspended(_ suspended: Bool) { sizeSyncHolds = max(0, sizeSyncHolds + (suspended ? 1 : -1)) }
    public enum Input: Equatable {
        case paste(String)
        case submit
        case press(TerminalKey)
    }
    public private(set) var inputs: [Input] = []
    public private(set) var pastes: [String] = []
    public func paste(_ text: String) {
        pastes.append(text)
        inputs.append(.paste(text))
    }
    public func submit() { inputs.append(.submit) }
    public func press(_ key: TerminalKey) { inputs.append(.press(key)) }
    public var selectionText: String?
    public func copySelection() -> String? { selectionText }
    public private(set) var scrolls: [TerminalScroll] = []
    public func scroll(_ command: TerminalScroll) { scrolls.append(command) }

    public private(set) var clearScreenCount = 0
    public private(set) var selectAllCount = 0
    public private(set) var screenFileDispositions: [ScreenFileDisposition] = []
    public var writeScreenFileCount: Int { screenFileDispositions.count }
    public func clearScreen() { clearScreenCount += 1 }
    public func selectAll() { selectAllCount += 1 }
    public func writeScreenToFile(_ disposition: ScreenFileDisposition) {
        screenFileDispositions.append(disposition)
    }

    public private(set) var searches: [String] = []
    public private(set) var searchSteps: [TerminalSearchStep] = []
    public private(set) var endSearchCount = 0
    public func search(_ needle: String) { searches.append(needle) }
    public func stepSearch(_ step: TerminalSearchStep) { searchSteps.append(step) }

    public var echoesEndSearch = false
    public func endSearch() {
        endSearchCount += 1
        if echoesEndSearch { delegate?.surfaceDidEndSearch(self) }
    }

    public private(set) var modifierKeyCodes: [UInt16] = []
    public func modifiersDidChange(_ event: NSEvent) { modifierKeyCodes.append(event.keyCode) }

    public var cellMetrics: TerminalCellMetrics? = TerminalCellMetrics(
        columns: 80, rows: 24, cellWidth: 8, cellHeight: 16, gridInset: 2)

    public lazy var recordingGrid = RecordingGrid(surface: self)
    private var gridRemoved = false
    public var grid: TerminalGrid? {
        get { isStarted && !terminated && !gridRemoved ? recordingGrid : nil }
        set { gridRemoved = newValue == nil }
    }

    public var rows: [String] = {
        var rows = Array(repeating: "", count: 24)
        rows[2] = "❯ seq 1 3"
        rows[3] = "1"
        rows[4] = "2"
        rows[5] = "3"
        rows[6] = ""
        rows[7] = "❯ echo hi"
        rows[8] = "hi"
        rows[9] = ""
        rows[10] = "~/bin"
        rows[11] = "❯"
        return rows
    }()

    public func text(viewportRow row: Int) -> String? {
        guard row < (cellMetrics?.rows ?? rows.count), rows.indices.contains(row) else { return nil }
        return text(
            in: TerminalViewportRange(
                startRow: row, startColumn: 0, endRow: row,
                endColumn: max((cellMetrics?.columns ?? rows[row].count) - 1, 0)))
    }

    public var scrollback: [String] = []
    public var screenIsUnreadable = false

    public var activeScreenText: String? { screenIsUnreadable ? nil : rows.joined(separator: "\n") }

    public func text(lastLines count: Int) -> String? {
        guard !screenIsUnreadable, !terminated else { return nil }
        var lines = scrollback + rows
        while let last = lines.last, last.isEmpty { lines.removeLast() }
        return lines.suffix(count).joined(separator: "\n")
    }

    public static let unwritten: Character = "\0"

    public static func width(_ character: Character) -> Int {
        guard let scalar = character.unicodeScalars.first else { return 1 }
        switch scalar.value {
        case 0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
            0xA000...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE6F, 0xFF00...0xFF60,
            0xFFE0...0xFFE6, 0x1F300...0x1F64F, 0x1F900...0x1F9FF, 0x20000...0x3FFFD:
            return 2
        default:
            return 1
        }
    }

    public func text(in range: TerminalViewportRange) -> String? {
        guard rows.indices.contains(range.startRow), rows.indices.contains(range.endRow) else {
            return nil
        }
        let sliced = (range.startRow...range.endRow).map { row -> String in
            let from = row == range.startRow ? range.startColumn : 0
            let through = row == range.endRow ? range.endColumn : Int.max
            var cell = 0
            var taken = ""
            var blanks = 0
            for character in rows[row] {
                let last = cell + Self.width(character) - 1
                defer { cell = last + 1 }
                guard cell <= through, last >= from else { continue }
                guard character != Self.unwritten else {
                    blanks += 1
                    continue
                }
                taken += String(repeating: " ", count: blanks)
                blanks = 0
                taken.append(character)
            }
            return taken
        }
        return sliced.joined(separator: "\n")
    }
}

extension RecordingSurface.ResizingView: NSTextInputClient {
    public func insertText(_ string: Any, replacementRange: NSRange) {}
    public func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        markedText = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""
    }
    public func unmarkText() { markedText = "" }
    public func selectedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }
    public func markedRange() -> NSRange {
        markedText.isEmpty ? NSRange(location: NSNotFound, length: 0) : NSRange(location: 0, length: markedText.count)
    }
    public func hasMarkedText() -> Bool { !markedText.isEmpty }
    public func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?)
        -> NSAttributedString?
    {
        nil
    }
    public func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    public func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect { .zero }
    public func characterIndex(for point: NSPoint) -> Int { NSNotFound }
}
