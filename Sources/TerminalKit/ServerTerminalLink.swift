import Foundation
import ServerKit

// Joins an external-backend surface to its server terminal: input, size, focus and display out, output in.
final class ServerTerminalLink: ExternalTerminalIO, @unchecked Sendable {
    let key: ObjectIdentifier
    weak var surface: GhosttySurface?
    private weak var server: TerminalServer?
    private let lock = NSLock()
    // Held while output reaches the surface, so a bind's held paint goes in before any later output.
    private let feeding = NSLock()
    // Parsing a paint of 10,000 lines takes longer than a frame, so held output reaches the surface off main.
    private let draining = DispatchQueue(label: "zenterm.server.link.draining")
    private var attachment: ServerAttachment?
    private var unsent = Data()
    private var lastSize: (columns: Int, rows: Int)?
    private var lastFocus: Bool?
    private var isShown = false
    private var lastDisplay = ViewerDisplay()
    private var output: GhosttyExternalIO?
    private var isEnded = false
    private var sizeWaiters: [CheckedContinuation<Void, Never>] = []
    private var attempt = 0
    private var heldOutput = Data()
    private var isDraining = false
    private let inputCutoff: InputCutoff
    private var linkState = TerminalLinkState.connected
    private var cutoffRun = 0
    // The server lists a machine connected before it reattaches each viewer, and tells a viewer only by repainting it.
    // Output and machine events reach the link on different queues, so the repaint is told by its stream position.
    private var resume = (listed: false, repainted: false)
    private var offlineAt: UInt64 = 0
    private var lastOutputAt: UInt64 = 0
    // The terminal's grid as the server last announced it, and whose viewer set it.
    private var terminalGrid: GridPlacement.Size?
    private var sizedBy: SizeSetter?
    // The grid drawn before this pane took its own size back: libghostty may still report it once.
    private var staleDrawnGrid: GridPlacement.Size?
    // The grid libghostty last took, and whether output waits for it to take the next one.
    private var surfaceGrid: GridPlacement.Size?
    private var awaitsSurfaceGrid = false
    private var followsCursor = false
    private var shownOwner: SizeSetter?? = .some(nil)

    @MainActor private var addressWaiters: [CheckedContinuation<Void, Never>] = []
    @MainActor var address: String? {
        didSet {
            guard address != nil else { return }
            finishWaitingForAddress()
            server?.addressLanded(self)
        }
    }
    // Sent again whenever an address lands, since the terminal there may have been asked for with older labels.
    @MainActor var relabels: [String: String] = [:]
    @MainActor var isRelabeling = false

    @MainActor func waitForAddress() async {
        if address != nil { return }
        await withCheckedContinuation { addressWaiters.append($0) }
    }

    @MainActor func finishWaitingForAddress() {
        let waiting = addressWaiters
        addressWaiters = []
        for waiter in waiting { waiter.resume() }
    }
    // A detached link's surface closing leaves its terminal running.
    @MainActor var isDetached = false
    // Nil until the pane closes; a run that lands after the close ends as that closer asked.
    @MainActor var closer: TerminalCloser?
    let pane: String
    // The pane's token, which a child's run names as its parent.
    let token: String?
    @MainActor var awaitsRelaunchOutcome: Bool
    @MainActor var reportedPreAttachStatus = false

    var isStreamUp: Bool { lock.withLock { attachment?.isStreamUp == true } }

    init(
        surface: GhosttySurface, server: TerminalServer, pane: String, token: String?, awaitsRelaunchOutcome: Bool,
        inputCutoff: InputCutoff
    ) {
        key = ObjectIdentifier(surface)
        self.surface = surface
        self.server = server
        self.pane = pane
        self.token = token
        self.awaitsRelaunchOutcome = awaitsRelaunchOutcome
        self.inputCutoff = inputCutoff
    }

    var state: TerminalLinkState { lock.withLock { linkState } }

    func linkDropped() {
        let run: Int? = lock.withLock {
            guard !isEnded, linkState == .connected else { return nil }
            linkState = .reconnecting
            cutoffRun += 1
            return cutoffRun
        }
        guard let run else { return }
        reportState()
        inputCutoff.arm { [weak self] in self?.cutOffInput(run) }
    }

    func linkRestored() {
        if lock.withLock({ restoreLink() }) { reportState() }
    }

    // Only the machine's own state ends Not Connected: a reattach can land before the server lists the machine back.
    private func restoreLink() -> Bool {
        guard !isEnded, linkState != .connected else { return false }
        if case .unreachable = linkState { return false }
        linkState = .connected
        return true
    }

    // The server keeps a relayed stream open while its machine is offline, so the machine's state says it is down.
    func machineWentOffline(_ machine: String, at position: UInt64) {
        let changed = lock.withLock {
            guard !isEnded else { return false }
            let isSameOutage = linkState == .unreachable(machine: machine) && !resume.listed
            if !isSameOutage {
                offlineAt = position
                resume = (false, lastOutputAt > position)
            }
            guard linkState != .unreachable(machine: machine) else { return false }
            linkState = .unreachable(machine: machine)
            return true
        }
        if changed { reportState() }
    }

    func machineCameBack() {
        let streamDown: Bool? = lock.withLock {
            guard !isEnded, case .unreachable = linkState, !resume.listed else { return nil }
            resume.listed = true
            guard attachment?.isStreamUp == true else {
                linkState = .connected
                return true
            }
            return resumed() ? false : nil
        }
        guard let streamDown else { return }
        if streamDown { linkDropped() } else { reportState() }
    }

    private func resumed() -> Bool {
        guard resume.listed, resume.repainted else { return false }
        linkState = .connected
        return true
    }

    private func cutOffInput(_ run: Int) {
        let cut = lock.withLock {
            guard !isEnded, linkState == .reconnecting, run == cutoffRun else { return false }
            linkState = .waiting
            return true
        }
        if cut { reportState() }
    }

    // Reports the state current on arrival, so reports hopping to main from different threads never land stale.
    private func reportState() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            MainActor.assumeIsolated { self.server?.linkStateChanged(self, self.state) }
        }
    }

    var feed: GhosttyExternalIO? {
        get { lock.withLock { output } }
        set { lock.withLock { output = newValue } }
    }

    var size: (columns: Int, rows: Int)? { lock.withLock { lastSize } }

    enum Binding { case bound, ended, resized }

    // A surface is born at a provisional size, and an attach at it reflows the screen narrower for good.
    func awaitLaidOutSize(within timeout: TimeInterval) async {
        await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
            let isReady = lock.withLock {
                guard lastSize == nil, !isEnded else { return true }
                sizeWaiters.append(waiter)
                return false
            }
            if isReady { return waiter.resume() }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in self?.releaseSizeWaiters() }
        }
    }

    private func releaseSizeWaiters() {
        let waiters = lock.withLock {
            defer { sizeWaiters = [] }
            return sizeWaiters
        }
        for waiter in waiters { waiter.resume() }
    }

    var display: ViewerDisplay? { lock.withLock { lastDisplay == ViewerDisplay() ? nil : lastDisplay } }

    // Each attach is an attempt, and only the current attempt's output reaches the surface.
    func beginAttempt() -> Int {
        let (current, drawn): (Int, GridPlacement.Size??) = lock.withLock {
            self.attempt += 1
            heldOutput = Data()
            let drawn = settingDrawnGrid {
                terminalGrid = nil
                sizedBy = nil
                awaitsSurfaceGrid = false
            }
            return (self.attempt, drawn)
        }
        if let drawn { draw(drawn) }
        reportSizeOwner()
        return current
    }

    // A pane resized while its attach was in flight was painted at the old size: that attempt's output is dropped.
    func bind(_ attachment: ServerAttachment, attachedAt size: (columns: Int, rows: Int), attempt: Int) -> Binding {
        var restored = false
        let binding: Binding = lock.withLock {
            guard !isEnded, attempt == self.attempt else { return .ended }
            if let lastSize, lastSize != size {
                self.attempt += 1
                heldOutput = Data()
                return .resized
            }
            self.attachment = attachment
            if lastDisplay != ViewerDisplay() { attachment.report(lastDisplay) }
            if let lastFocus { attachment.focus(lastFocus) }
            attachment.show(isShown)
            if !unsent.isEmpty { attachment.write(unsent) }
            unsent = Data()
            lastFocus = nil
            isDraining = !awaitsSurfaceGrid
            restored = attachment.isStreamUp && restoreLink()
            return .bound
        }
        if restored { reportState() }
        if binding == .bound, lock.withLock({ isDraining }) { draining.async { [self] in feedHeldOutput() } }
        return binding
    }

    // Off main and behind any held output, since a long text parses slower than a frame.
    func show(_ text: Data) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            draining.async { [self] in
                feeding.lock()
                defer { feeding.unlock() }
                feed?.feed(text)
                done.resume()
            }
        }
    }

    private func feedHeldOutput() {
        feeding.lock()
        defer { feeding.unlock() }
        let (held, target): (Data, GhosttyExternalIO?) = lock.withLock {
            defer { isDraining = false }
            guard !awaitsSurfaceGrid else { return (Data(), nil) }
            defer { heldOutput = Data() }
            return (heldOutput, output)
        }
        guard !held.isEmpty, let target else { return }
        target.feed(held)
        followCursor()
    }

    @discardableResult
    func end() -> ServerAttachment? {
        defer { releaseSizeWaiters() }
        return lock.withLock {
            isEnded = true
            output = nil
            defer { attachment = nil }
            return attachment
        }
    }

    func receive(_ event: ServerAttachment.Event, from attempt: Int) {
        switch event {
        case .output(let bytes, let position):
            feeding.lock()
            defer { feeding.unlock() }
            var repainted = false
            let target: GhosttyExternalIO? = lock.withLock {
                guard attempt == self.attempt, !isEnded else { return nil }
                lastOutputAt = max(lastOutputAt, position)
                if case .unreachable = linkState, !resume.repainted, position > offlineAt {
                    resume.repainted = true
                    repainted = resumed()
                }
                guard attachment != nil, !isDraining, !awaitsSurfaceGrid else {
                    heldOutput.append(bytes)
                    return nil
                }
                return output
            }
            target?.feed(bytes)
            if repainted { reportState() }
            if target != nil { followCursor() }
        case .sized(let columns, let rows):
            let grid = GridPlacement.Size(columns: columns, rows: rows)
            let (drawn, released): (GridPlacement.Size??, Bool) = lock.withLock {
                guard attempt == self.attempt, !isEnded else { return (nil, false) }
                var released = false
                let drawn = settingDrawnGrid {
                    terminalGrid = grid
                    let expected = drawnGrid ?? lastSize.map { GridPlacement.Size(columns: $0.columns, rows: $0.rows) }
                    guard let surfaceGrid, expected == grid else { return }
                    if surfaceGrid != grid {
                        awaitsSurfaceGrid = true
                    } else if awaitsSurfaceGrid {
                        awaitsSurfaceGrid = false
                        released = attachment != nil && !isDraining
                        if released { isDraining = true }
                    }
                }
                return (drawn, released)
            }
            if released { draining.async { [self] in feedHeldOutput() } }
            if let drawn { draw(drawn) }
            reportSizeOwner()
        case .sizedBy(let setter):
            let drawn: GridPlacement.Size?? = lock.withLock {
                guard attempt == self.attempt, !isEnded else { return nil }
                return settingDrawnGrid { sizedBy = setter }
            }
            if let drawn { draw(drawn) }
            reportSizeOwner()
        case .detached:
            guard lock.withLock({ attempt == self.attempt }) else { return }
            linkDropped()
        case .reattached:
            guard lock.withLock({ attempt == self.attempt }) else { return }
            linkRestored()
        case .ended(let ending):
            guard lock.withLock({ attempt == self.attempt }) else { return }
            feedHeldOutput()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                MainActor.assumeIsolated { self.server?.ended(self, ending) }
            }
        }
    }

    // While a machine is down, only the server's hold, under its cap, may keep keys: nothing here caps them.
    func surfaceWrote(_ bytes: Data) {
        let (target, machineDown): (ServerAttachment?, Bool) = lock.withLock {
            guard !isEnded else { return (nil, false) }
            switch linkState {
            case .waiting: return (nil, false)
            case .unreachable: return (attachment?.holdsInputAcrossMachineDrops == true ? attachment : nil, true)
            case .connected, .direct, .reconnecting: break
            }
            if attachment == nil { unsent.append(bytes) }
            return (attachment, false)
        }
        if machineDown { target?.sendOrDrop(bytes) } else { target?.write(bytes) }
    }

    var unsentForTesting: Data { lock.withLock { unsent } }

    var attemptsForTesting: Int { lock.withLock { attempt } }

    var awaitsSurfaceGridForTesting: Bool { lock.withLock { awaitsSurfaceGrid } }

    // Input typed for a terminal that turned out gone was never meant for the one started in its place.
    func dropUnsentInput() {
        lock.withLock { unsent = Data() }
    }

    func surfaceAnswered(_ bytes: Data) {
        let target: ServerAttachment? = lock.withLock { isEnded ? nil : attachment }
        target?.answer(bytes)
    }

    // On libghostty's IO thread, under the lock its output parse takes: held output goes in once this returns.
    func surfaceResized(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int) {
        let grid = GridPlacement.Size(columns: columns, rows: rows)
        let (target, released, redraw): (ServerAttachment?, Bool, Bool) = lock.withLock {
            guard !isEnded else { return (nil, false, false) }
            surfaceGrid = grid
            if drawnGrid == nil, grid == staleDrawnGrid { return (nil, false, false) }
            staleDrawnGrid = nil
            let taken = drawnGrid.map { $0 == grid } ?? true
            let released = taken && awaitsSurfaceGrid && attachment != nil && !isDraining
            if taken { awaitsSurfaceGrid = false }
            if released { isDraining = true }
            if let drawnGrid { return (nil, released, drawnGrid != grid) }
            lastSize = (columns, rows)
            return (attachment, released, false)
        }
        if released { draining.async { [self] in feedHeldOutput() } }
        if redraw { draw(lock.withLock { drawnGrid }) }
        releaseSizeWaiters()
        target?.resize(columns: columns, rows: rows)
        reportSizeOwner()
        updateDisplay {
            $0.cellWidth = cellWidth
            $0.cellHeight = cellHeight
        }
    }

    func surfaceFits(columns: Int, rows: Int) {
        let target: ServerAttachment? = lock.withLock {
            guard !isEnded, drawnGrid != nil, lastSize.map({ $0 != (columns, rows) }) ?? true else { return nil }
            lastSize = (columns, rows)
            return attachment
        }
        releaseSizeWaiters()
        target?.resize(columns: columns, rows: rows)
        reportSizeOwner()
    }

    // The terminal's grid unless this viewer sets it: a grid nobody sets is the last one set, still in use.
    private var drawnGrid: GridPlacement.Size? {
        switch sizedBy {
        case .machine, .unknownMachine, .nobody: terminalGrid
        case .thisViewer, nil: nil
        }
    }

    // Under `lock`: the drawn grid after `change` when it moved, remembering one this pane stops drawing.
    private func settingDrawnGrid(_ change: () -> Void) -> GridPlacement.Size?? {
        let before = drawnGrid
        change()
        guard before != drawnGrid else { return nil }
        if drawnGrid == nil { staleDrawnGrid = before }
        return .some(drawnGrid)
    }

    // A grid libghostty takes on main, so a font change while drawing another's grid pushes it again.
    private func draw(_ grid: GridPlacement.Size?) {
        DispatchQueue.main.async { [weak self] in
            guard let view = self?.surface?.hostView else { return }
            if view.drawnGrid == grid { view.syncSizeAndScale() } else { view.drawnGrid = grid }
        }
    }

    private func followCursor() {
        let follows = lock.withLock {
            guard drawnGrid != nil, !followsCursor else { return false }
            followsCursor = true
            return true
        }
        guard follows else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            lock.withLock { self.followsCursor = false }
            surface?.hostView.layoutCanvas()
        }
    }

    // Another machine's viewer that sets the size, only while this pane draws a size other than its own.
    var sizeOwner: SizeSetter? { lock.withLock { visibleOwner } }

    // Once shown, it stays until the owner changes: hiding a header it opened would refit the pane to match again.
    private var visibleOwner: SizeSetter? {
        guard let drawnGrid, let lastSize, let owner = sizedBy, owner != .nobody else { return nil }
        if shownOwner == .some(owner) { return owner }
        return drawnGrid != GridPlacement.Size(columns: lastSize.columns, rows: lastSize.rows) ? owner : nil
    }

    // Reports the owner current on arrival, as `reportState` does.
    private func reportSizeOwner() {
        let changed = lock.withLock {
            defer { shownOwner = .some(visibleOwner) }
            return shownOwner != .some(visibleOwner)
        }
        guard changed else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            MainActor.assumeIsolated { self.server?.sizeOwnerChanged(self, to: self.sizeOwner) }
        }
    }

    func surfaceFocused(_ focused: Bool) {
        let target: ServerAttachment? = lock.withLock {
            guard !isEnded else { return nil }
            if attachment == nil { lastFocus = focused }
            return attachment
        }
        target?.focus(focused)
    }

    var shown: Bool { lock.withLock { isShown } }

    func surfaceShown(_ shown: Bool) {
        let target: ServerAttachment? = lock.withLock {
            guard !isEnded else { return nil }
            isShown = shown
            return attachment
        }
        target?.show(shown)
    }

    func surfaceInterrupted(_ done: @escaping (Bool) -> Void) {
        MainActor.assumeIsolated {
            guard let address, let server else { return done(false) }
            server.interrupt(address, done)
        }
    }

    func surfaceThemed(_ theme: TerminalTheme) {
        updateDisplay {
            $0.background = theme.colors.background.hex()
            $0.foreground = theme.colors.foreground.hex()
            $0.cursor = theme.colors.cursor.hex()
            $0.palette = theme.colors.palette.map { $0.hex() }
        }
    }

    // Reports under the lock, so a theme on the main thread and a cell size on the IO thread reach the server in order.
    private func updateDisplay(_ change: (inout ViewerDisplay) -> Void) {
        lock.withLock {
            guard !isEnded else { return }
            var display = lastDisplay
            change(&display)
            guard display != lastDisplay else { return }
            lastDisplay = display
            attachment?.report(display)
        }
    }

    func surfaceTerminated(by closer: TerminalCloser) {
        MainActor.assumeIsolated { server?.terminated(self, by: closer) }
    }
}
