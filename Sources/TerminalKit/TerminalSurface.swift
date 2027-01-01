import AppKit

public struct TerminalSurfaceConfig {
    public var command: String?
    public var args: [String]
    public var workingDirectory: URL?
    public var environment: [String: String]
    public var fontSize: CGFloat?
    public var theme: TerminalTheme?
    public var behavior: TerminalBehavior?
    /// False for a session whose prompt marks never arrive (a remote shell), so `isBusy` always reads false.
    public var tracksBusy: Bool
    /// The backing scale of the window the surface will mount into. Sizes the grid while it has no window.
    public var backingScale: CGFloat?
    /// False for a program whose end closes its pane, so a terminal server never starts a shell in its place.
    public var restartsWhenLost: Bool
    /// The shell argv a terminal server brings the terminal back in after losing its program. Nil: the server's own.
    public var restartShell: [String]?
    /// The added machine whose server runs it, by the local server's name for it. Nil: this Mac.
    public var machine: String?

    public init(
        command: String? = nil,
        args: [String] = [],
        workingDirectory: URL? = nil,
        environment: [String: String] = [:],
        fontSize: CGFloat? = nil,
        theme: TerminalTheme? = nil,
        behavior: TerminalBehavior? = nil,
        tracksBusy: Bool = true,
        backingScale: CGFloat? = nil,
        restartsWhenLost: Bool = true,
        restartShell: [String]? = nil,
        machine: String? = nil
    ) {
        self.command = command
        self.args = args
        self.workingDirectory = workingDirectory
        self.environment = environment
        self.fontSize = fontSize
        self.theme = theme
        self.behavior = behavior
        self.tracksBusy = tracksBusy
        self.backingScale = backingScale
        self.restartsWhenLost = restartsWhenLost
        self.restartShell = restartShell
        self.machine = machine
    }
}

public struct TerminalNotification {
    public var title: String
    public var body: String
    public init(title: String, body: String) {
        self.title = title
        self.body = body
    }
}

public struct TerminalProgress {
    public enum State { case running, paused, error, indeterminate }
    public var state: State
    public var fraction: Double?
    public init(state: State, fraction: Double? = nil) {
        self.state = state
        self.fraction = fraction
    }
}

/// What a program says it is doing (OSC 7501), as it changes.
public struct TerminalProgramStatus: Equatable {
    public enum State: Equatable {
        case idle, working, done
        case blocked(Need?)
        case failed
    }
    public enum Need: Equatable { case permission, question, auth }
    public var state: State
    /// A stable program name such as `claude-code`, for matching, not display.
    public var app: String?
    /// One line for people. Never parse it for meaning.
    public var message: String?
    /// A short label for people, naming what the program is on.
    public var title: String?

    public init(state: State, app: String? = nil, message: String? = nil, title: String? = nil) {
        self.state = state
        self.app = app
        self.message = message
        self.title = title
    }

    // The program's text is untrusted, and neither libghostty nor zen-server strips control characters from it.
    static func displayable(_ text: String) -> String? {
        let printable = text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let kept = String(String.UnicodeScalarView(printable)).trimmingCharacters(in: .whitespaces)
        return kept.isEmpty ? nil : kept
    }
}

/// A foreground command's result from shell integration. `exitCode` is nil when the shell reported
/// none; `duration` is in seconds.
public struct TerminalCommandResult: Equatable {
    public var exitCode: Int?
    public var duration: TimeInterval

    public init(exitCode: Int?, duration: TimeInterval) {
        self.exitCode = exitCode
        self.duration = duration
    }
}

/// A move through the scrollback in terminal units. A positive amount scrolls down, toward newer output.
public enum TerminalScroll: Equatable {
    case lines(Int)
    /// Puts this row, counted from the top of the scrollback, at the viewport's top.
    case row(Int)
    /// A fraction of the visible grid's height.
    case pageFraction(Double)
    case top, bottom
    /// To where the selection starts. Does nothing when nothing is selected.
    case selection
    /// A signed count of shell prompts. Needs shell integration; a backend without it does nothing.
    case prompt(Int)
}

/// The viewport's place in the buffer, in lines. `offset + viewport == total` means at the bottom.
public struct TerminalScrollPosition: Equatable {
    public var total: Int
    public var offset: Int
    public var viewport: Int
    /// True when the terminal's grid changed size since its last report, so a change in this report is a rewrap.
    public var resized: Bool

    public init(total: Int, offset: Int, viewport: Int, resized: Bool = false) {
        self.total = total
        self.offset = offset
        self.viewport = viewport
        self.resized = resized
    }

    /// Rows of scrollback below the viewport. Zero at the bottom.
    public var linesBelow: Int { max(0, total - offset - viewport) }
}

/// Where the character grid sits inside the surface view, in points.
public struct TerminalCellMetrics: Equatable {
    public var columns: Int
    public var rows: Int
    public var cellWidth: CGFloat
    public var cellHeight: CGFloat
    /// Space before the first cell. Leftover space that fits no whole cell sits at the far edge instead.
    public var gridInset: CGFloat
    /// How far the grid sits above the view's top: a grid taller than the view shifts up to keep the cursor in view.
    public var hiddenTop: CGFloat

    public init(
        columns: Int, rows: Int, cellWidth: CGFloat, cellHeight: CGFloat, gridInset: CGFloat, hiddenTop: CGFloat = 0
    ) {
        self.columns = columns
        self.rows = rows
        self.cellWidth = cellWidth
        self.cellHeight = cellHeight
        self.gridInset = gridInset
        self.hiddenTop = hiddenTop
    }

    /// The frame of one viewport row, origin at the top. Clamps `row` to the grid.
    public func rowFrame(_ row: Int, width: CGFloat) -> CGRect {
        let clamped = min(max(row, 0), max(rows - 1, 0))
        return CGRect(
            x: 0, y: gridInset + CGFloat(clamped) * cellHeight - hiddenTop, width: width, height: cellHeight)
    }

    /// The frame of an inclusive run of cells on one row, clamped to the grid's last column.
    public func cellFrame(row: Int, columns range: ClosedRange<Int>) -> CGRect {
        let last = max(columns - 1, 0)
        let first = min(max(range.lowerBound, 0), last)
        let final = min(max(range.upperBound, first), last)
        let frame = rowFrame(row, width: 0)
        return CGRect(
            x: gridInset + CGFloat(first) * cellWidth, y: frame.origin.y,
            width: CGFloat(final - first + 1) * cellWidth, height: cellHeight)
    }
}

/// An inclusive span of viewport cells, start before end. Never reaches into the scrollback.
public struct TerminalViewportRange: Equatable {
    public var startRow: Int
    public var startColumn: Int
    public var endRow: Int
    public var endColumn: Int

    /// Orders the two ends, so a reversed span reads the same as a forward one.
    public init(startRow: Int, startColumn: Int, endRow: Int, endColumn: Int) {
        let startsFirst =
            startRow < endRow || (startRow == endRow && startColumn <= endColumn)
        self.startRow = startsFirst ? startRow : endRow
        self.startColumn = startsFirst ? startColumn : endColumn
        self.endRow = startsFirst ? endRow : startRow
        self.endColumn = startsFirst ? endColumn : startColumn
    }

    public var rowCount: Int { endRow - startRow + 1 }
}

/// How a server-backed surface stands with the terminal it shows. A surface the server never serves reports none.
public enum TerminalLinkState: Equatable {
    /// Shows a server terminal, which outlives the app.
    case connected
    /// Could not reach the server, so its program runs directly and ends with the app.
    case direct
    /// The link to its terminal is down. Input is held and sent when it comes back.
    case reconnecting
    /// The link has been down past the input cutoff. New input is dropped; input held before it is still sent.
    case waiting
    /// The machine its terminal runs on is offline. Input is dropped, and the pane comes back when the machine does.
    case unreachable(machine: String)
}

public enum TerminalSearchStep: Equatable { case next, previous }

public enum ScreenFileDisposition: Equatable {
    /// Types the path into the pane.
    case paste
    case copy
    case open
}

public struct TerminalKey: Equatable {
    /// The macOS virtual keycode: the physical key, not the glyph a layout puts there.
    public var keyCode: UInt16
    public var modifiers: NSEvent.ModifierFlags
    /// The character with no modifiers held, or 0 for a key that types none.
    public var unshiftedCodepoint: UInt32
    /// The character typed with Shift applied, or nil. A bind written `_` matches `⇧-` only through this.
    public var text: String?

    public init(
        keyCode: UInt16, modifiers: NSEvent.ModifierFlags, unshiftedCodepoint: UInt32 = 0,
        text: String? = nil
    ) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.unshiftedCodepoint = unshiftedCodepoint
        self.text = text
    }
}

/// What a backend does with a keystroke the chrome did not claim.
public enum ChordDisposition: Equatable {
    /// Reaches the program unchanged.
    case ignores
    /// Runs an action and swallows the key.
    case claims
    /// Runs an action and passes the key on.
    case claimsButPasses
    /// Runs the action only when it would do something, else passes the key. Never treat as `claims`:
    /// bare Escape ends a search but reaches vim whenever no search is running.
    case mayClaim
}

public protocol TerminalSurfaceDelegate: AnyObject {
    func surface(_ s: TerminalSurface, titleDidChange title: String)
    func surface(_ s: TerminalSurface, cwdDidChange url: URL)
    func surfaceDidRingBell(_ s: TerminalSurface)
    func surface(_ s: TerminalSurface, didPostNotification n: TerminalNotification)
    func surface(_ s: TerminalSurface, progressDidChange p: TerminalProgress?)
    /// The program reported its status, or cleared it (nil).
    func surface(_ s: TerminalSurface, programStatusDidChange status: TerminalProgramStatus?)
    func surface(_ s: TerminalSurface, commandDidFinish result: TerminalCommandResult)
    /// The program repainted this surface's background (OSC 11, or an OSC 111 reset to the current
    /// theme color). Foreground, cursor and palette changes send nothing.
    func surface(_ s: TerminalSurface, backgroundDidChange color: TerminalColor)
    /// The program ended. `code` is its exit status, nil when a signal ended it or the backend cannot tell.
    func surfaceDidExit(_ s: TerminalSurface, code: Int32?)
    /// The pointer entered a clickable link, or left one (nil). A `String` because an OSC 8 URI may not parse.
    func surface(_ s: TerminalSurface, hoveredLinkDidChange url: String?)
    /// The user opened a file link in a pane on another machine. Nothing opened: the file is on `link.machine`.
    func surface(_ s: TerminalSurface, wantsToOpenRemoteFile link: RemoteFileLink)
    /// The user opened a web link in a pane on another machine. Nothing opened. Sent after the click returns.
    func surface(_ s: TerminalSurface, wantsToOpenRemotePage link: RemoteWebLink)
    /// The user opened a program's link that waits on their say, or never opens. Nothing opened.
    func surface(_ s: TerminalSurface, heldLink link: HeldLink)
    /// The user clicked the content. The chrome decides whether focus moves.
    func surfaceWantsFocus(_ s: TerminalSurface)
    /// The user asked for a menu and the program did not take the click. `point` is in the window's coordinates, and
    /// `link` is what is under it. A surface without the keyboard sends `surfaceWantsFocus` first.
    func surface(_ s: TerminalSurface, wantsMenuAt point: CGPoint, link: TerminalLink?)
    /// The backend could not create the terminal and the surface is inert. Never sent synchronously
    /// inside `start`.
    func surfaceDidFailToStart(_ s: TerminalSurface)
    /// The viewport moved or the buffer grew under it, from output or `scroll(_:)`.
    func surface(_ s: TerminalSurface, scrollPositionDidChange position: TerminalScrollPosition)
    /// The live needle's match count, or nil. Climbs repeatedly while the search runs.
    func surface(_ s: TerminalSurface, searchTotalDidChange total: Int?)
    /// The selected match, zero-based, or nil, and a mark on its first cell when the backend knows. A fresh needle
    /// stays nil until the first `stepSearch`.
    func surface(_ s: TerminalSurface, searchSelectionDidChange index: Int?, start: TerminalGridMark?)
    /// The selection changed, from the mouse, `grid?.setSelection`, or the terminal clearing it. Read it from `grid`.
    func surfaceSelectionDidChange(_ s: TerminalSurface)
    /// The backend ended its search on its own. Close the find field without calling `endSearch()`.
    func surfaceDidEndSearch(_ s: TerminalSurface)
    /// The backend asks the chrome to open its find field, seeded with `needle`.
    func surface(_ s: TerminalSurface, wantsSearchWithNeedle needle: String)
    /// The surface's link to its server terminal changed, as `linkState` now reads. May repeat the current state.
    func surface(_ s: TerminalSurface, linkStateDidChange state: TerminalLinkState)
    /// Who sets the size of the terminal changed, as `sizeOwner` now reads.
    func surface(_ s: TerminalSurface, sizeOwnerDidChange owner: TerminalSizeOwner?)
    /// The surface reattached to a server terminal that carries `labels`, as the server holds them, before its attach
    /// when a relaunch listing had them and again after it. Returns the labels the terminal is to take after the attach.
    func surface(_ s: TerminalSurface, reattachedWithLabels labels: [String: String]) -> [String: String]
    /// The surface's server terminal carries `labels`, as the server holds them. Sent when this app or another client
    /// changes one, and again at each reconnect.
    func surface(_ s: TerminalSurface, labelsDidChange labels: [String: String])
}

/// Default no-ops, so a consumer implements only the events it needs.
extension TerminalSurfaceDelegate {
    public func surface(_ s: TerminalSurface, titleDidChange title: String) {}
    public func surface(_ s: TerminalSurface, cwdDidChange url: URL) {}
    public func surfaceDidRingBell(_ s: TerminalSurface) {}
    public func surface(_ s: TerminalSurface, didPostNotification n: TerminalNotification) {}
    public func surface(_ s: TerminalSurface, progressDidChange p: TerminalProgress?) {}
    public func surface(_ s: TerminalSurface, programStatusDidChange status: TerminalProgramStatus?) {}
    public func surface(_ s: TerminalSurface, commandDidFinish result: TerminalCommandResult) {}
    public func surface(_ s: TerminalSurface, backgroundDidChange color: TerminalColor) {}
    public func surfaceDidExit(_ s: TerminalSurface, code: Int32?) {}
    public func surface(_ s: TerminalSurface, hoveredLinkDidChange url: String?) {}
    public func surface(_ s: TerminalSurface, wantsToOpenRemoteFile link: RemoteFileLink) {}
    public func surface(_ s: TerminalSurface, wantsToOpenRemotePage link: RemoteWebLink) {}
    public func surface(_ s: TerminalSurface, heldLink link: HeldLink) {}
    public func surfaceWantsFocus(_ s: TerminalSurface) {}
    public func surface(_ s: TerminalSurface, wantsMenuAt point: CGPoint, link: TerminalLink?) {}
    public func surfaceDidFailToStart(_ s: TerminalSurface) {}
    public func surface(_ s: TerminalSurface, scrollPositionDidChange position: TerminalScrollPosition) {}
    public func surface(_ s: TerminalSurface, searchTotalDidChange total: Int?) {}
    public func surface(_ s: TerminalSurface, searchSelectionDidChange index: Int?, start: TerminalGridMark?) {}
    public func surfaceSelectionDidChange(_ s: TerminalSurface) {}
    public func surfaceDidEndSearch(_ s: TerminalSurface) {}
    public func surface(_ s: TerminalSurface, wantsSearchWithNeedle needle: String) {}
    public func surface(_ s: TerminalSurface, linkStateDidChange state: TerminalLinkState) {}
    public func surface(_ s: TerminalSurface, sizeOwnerDidChange owner: TerminalSizeOwner?) {}
    public func surface(_ s: TerminalSurface, reattachedWithLabels labels: [String: String]) -> [String: String] {
        [:]
    }
    public func surface(_ s: TerminalSurface, labelsDidChange labels: [String: String]) {}
}

public protocol TerminalSurface: AnyObject {
    var view: NSView { get }
    var delegate: TerminalSurfaceDelegate? { get set }
    var title: String { get }
    var isFocused: Bool { get }

    /// The shell's working directory, resolved live without OSC 7, or nil.
    var currentDirectory: URL? { get }

    /// Whether the shell is running a foreground command.
    var isBusy: Bool { get }

    /// The program in front: the shell at a prompt, else the job it runs. A served terminal's comes from its server, on
    /// whichever machine it runs. Nil while `isStarted` is false or when the backend cannot say.
    var foreground: ForegroundProgram? { get }

    /// False until `start(_:)` brings the terminal up, after a failed start, and after `terminate(by:)`.
    var isStarted: Bool { get }

    /// Whether any input was sent to the program, whatever its source: a key, a paste, a click. A modifier alone,
    /// pointer movement and scrolling do not count.
    var hasTakenInput: Bool { get }

    /// The screen and scrollback as cells, or nil while `isStarted` is false or when the backend has no grid.
    var grid: TerminalGrid? { get }

    /// The background the terminal last reported (OSC 11), or nil if it never has.
    var backgroundOverride: TerminalColor? { get }

    /// How the surface stands with its server terminal. `connected` for a surface the server never served.
    var linkState: TerminalLinkState { get }

    /// Who sets the terminal's size while the pane draws it at a size other than its own; nil while the pane's own
    /// size is the terminal's.
    var sizeOwner: TerminalSizeOwner? { get }

    /// Does nothing once `terminate(by:)` has run.
    func start(_ config: TerminalSurfaceConfig)
    func focus()

    /// Re-applies font, colors, cursor and option-as-alt to a running surface. The shell never changes.
    func applyAppearance(theme: TerminalTheme, behavior: TerminalBehavior)

    /// Overrides the theme's font size, in points. Cheap enough for key auto-repeat, unlike `applyAppearance`.
    func setFontSize(_ points: CGFloat)

    /// Sets whether the cursor renders focused, from the chrome's focus model. Unlike `focus()`, leaves
    /// the first responder alone.
    func setFocused(_ focused: Bool)

    /// Ends the program for good. `closer` says whether a person or an agent closed the pane.
    func terminate(by closer: TerminalCloser)

    /// Holds the grid size while the chrome animates the frame, reconciling when the last hold releases.
    /// Calls nest; an unmatched release is ignored.
    func setSizeSyncSuspended(_ suspended: Bool)

    /// Does nothing while `isStarted` is false.
    func paste(_ text: String)

    /// Sends Return to the program outside any paste, the way a keypress would end a line.
    /// Does nothing while `isStarted` is false.
    func submit()

    /// Presses and releases `key` the way the keyboard would, so the program reads it as a key, not a paste.
    /// Does nothing while `isStarted` is false.
    func press(_ key: TerminalKey)

    func copySelection() -> String?

    func scroll(_ command: TerminalScroll)

    /// Clears the screen and scrollback like `clear`. Does nothing on the alternate screen.
    func clearScreen()

    /// Selects the whole buffer, readable through `copySelection`.
    func selectAll()

    /// Writes the visible screen to a file and applies `disposition` to its path. The path is not returned.
    func writeScreenToFile(_ disposition: ScreenFileDisposition)

    /// The grid's geometry now, or nil before layout. Read at draw time; it moves with font and size.
    var cellMetrics: TerminalCellMetrics? { get }

    /// The text on one viewport row, or nil outside the grid.
    func text(viewportRow row: Int) -> String?

    /// The last `count` lines of the screen and its scrollback, soft wraps joined and trailing blank lines dropped.
    /// Nil when the screen cannot be read.
    func text(lastLines count: Int) -> String?

    /// The screen's own rows, below the scrollback whatever the viewport shows, soft wraps joined. A bounded read
    /// however long the scrollback is. Nil when the screen cannot be read.
    var activeScreenText: String? { get }

    /// Runs or re-runs a scrollback search. An empty needle stops the engine only.
    func search(_ needle: String)

    /// Does nothing when no search is running.
    func stepSearch(_ step: TerminalSearchStep)

    /// Idempotent.
    func endSearch()

    /// What the backend would do with `key` under the current config. Do not cache across reloads.
    func disposition(of key: TerminalKey) -> ChordDisposition

    /// Interrupts the program in front, then calls `done` on the main thread with whether it was sent. A served
    /// terminal asks its server (`terminal.interrupt`), which types Esc to a program that reports status and Ctrl-C
    /// to any other; a direct one signals its process group with SIGINT.
    func interrupt(_ done: @escaping (Bool) -> Void)

    /// Tells a surface a modifier moved anywhere in the app. Only a surface on screen in the key window
    /// reports a press; any surface reports the release of a press it reported. Idempotent, so send it
    /// to every surface, the first responder included.
    func modifiersDidChange(_ event: NSEvent)
}

extension TerminalSurface {
    public func setFocused(_ focused: Bool) {}

    public func disposition(of key: TerminalKey) -> ChordDisposition { .ignores }

    public var currentDirectory: URL? { nil }

    public var isBusy: Bool { false }

    public var foreground: ForegroundProgram? { nil }

    public func interrupt(_ done: @escaping (Bool) -> Void) { done(false) }

    public var backgroundOverride: TerminalColor? { nil }

    public var linkState: TerminalLinkState { .connected }

    public var sizeOwner: TerminalSizeOwner? { nil }

    public var cellMetrics: TerminalCellMetrics? { nil }

    public var grid: TerminalGrid? { nil }

    public func text(viewportRow row: Int) -> String? { nil }

    public var activeScreenText: String? { nil }

    public func search(_ needle: String) {}
    public func stepSearch(_ step: TerminalSearchStep) {}
    public func endSearch() {}

    public func applyAppearance(theme: TerminalTheme, behavior: TerminalBehavior) {}

    public func setFontSize(_ points: CGFloat) {}

    public func setSizeSyncSuspended(_ suspended: Bool) {}

    public func clearScreen() {}
    public func selectAll() {}
    public func writeScreenToFile(_ disposition: ScreenFileDisposition) {}

    public func modifiersDidChange(_ event: NSEvent) {}
}
