import AppKit
import AppLog
import LayoutKit
import TerminalKit
import WorktreeKit
import ZenTermCore

/// A tab's float panes: panes it owns that the window shows in its float slot instead of the split tree.
final class PaneFloats: NSObject {
    private struct Entry {
        let token: Int
        let surfaceID: SurfaceID
        let surface: TerminalSurface
        let launch: TerminalSurfaceConfig
        let cwd: URL?
        var record = PaneRecord()
    }

    private var entries: [Entry] = []
    var workspaceEnv: [String: String]
    private let machine: () -> ShellMachine
    private let backingScale: CGFloat?
    private let makeSurface: () -> TerminalSurface
    private let startSurface: SurfaceStart

    // Whatever shows a float pane takes its presentation events; its guard on the shown surface drops a hidden one's.
    weak var presenter: TerminalSurfaceDelegate?

    var onSurfacesRegistered: (([SurfaceID]) -> Void)?
    var onSurfacesReleased: (([SurfaceID]) -> Void)?
    var onSurfaceExited: ((TerminalSurface) -> Void)?
    var onPaneTokensReleased: (([Int]) -> Void)?
    var onProgramLaunched: ((SurfaceID, String) -> Void)?
    var onNotification: ((SurfaceID, TerminalNotification) -> Void)?
    var onCommandFinished: ((SurfaceID, TerminalCommandResult) -> Void)?
    var onProgress: ((SurfaceID, TerminalProgress?) -> Void)?
    var onProgramStatus: ((SurfaceID, TerminalProgramStatus?) -> Void)?
    var onTitle: ((SurfaceID, String) -> Void)?
    // Whether the load changed what the layout saves for the pane.
    var onRecordLoaded: ((TerminalSurface, SurfaceID, PaneRecord, _ changedLayout: Bool) -> Void)?
    var onLabelsChanged: ((TerminalSurface, SurfaceID, [String: String]) -> Void)?
    var onFolderChanged: (() -> Void)?
    var onSurfaceStartFailed: ((@escaping () -> Void, @escaping () -> Void) -> Void)?

    init(
        env: [String: String], backingScale: CGFloat?, machine: @escaping () -> ShellMachine = { .thisMac },
        makeSurface: @escaping () -> TerminalSurface, startSurface: @escaping SurfaceStart
    ) {
        workspaceEnv = env
        self.machine = machine
        self.backingScale = backingScale
        self.makeSurface = makeSurface
        self.startSurface = startSurface
        super.init()
    }

    var handles: [PaneHandle] {
        entries.map {
            PaneHandle(
                token: $0.token, content: .terminal($0.surface), location: .float, surfaceID: $0.surfaceID,
                cwd: $0.surface.currentDirectory ?? $0.cwd, record: $0.record)
        }
    }

    var surfaces: [TerminalSurface] { entries.map(\.surface) }

    var surfaceIDs: [SurfaceID] { entries.map(\.surfaceID) }

    func contains(token: Int) -> Bool { entries.contains { $0.token == token } }

    func contains(surface id: SurfaceID) -> Bool { entries.contains { $0.surfaceID == id } }

    func surface(_ id: SurfaceID) -> TerminalSurface? { entries.first { $0.surfaceID == id }?.surface }

    // Sized before it starts, because a view never attached to a window has no frame to push to its grid.
    func open(
        running program: PaneProgram?, cwd: URL?, size: NSSize?, restoring: Int? = nil, on machine: ShellMachine? = nil
    ) -> Int {
        let machine = machine ?? self.machine()
        let surface = makeSurface()
        surface.delegate = self
        let token = NavRegistry.shared.mintToken(restoring: restoring)
        NavRegistry.shared.register(token: token) { _ in }
        let surfaceID = SurfaceIDs.mint()
        let env = PaneEnvironment.variables(base: workspaceEnv, token: token)
        var launch =
            if let program {
                ShellLaunch.program(program.command, cwd: cwd, env: env, on: machine)
            } else {
                ShellLaunch.shell(cwd: cwd, env: env, on: machine)
            }
        launch.backingScale = backingScale
        let record = PaneRecord()
        entries.append(
            Entry(token: token, surfaceID: surfaceID, surface: surface, launch: launch, cwd: cwd, record: record))
        if let size { surface.view.setFrameSize(size) }
        onSurfacesRegistered?([surfaceID])
        startSurface(surface, surfaceID, launch, record.serverLabels)
        if let program { onProgramLaunched?(surfaceID, program.command) }
        Log.info("surface started (float pane)", category: .surface)
        return token
    }

    func updateRecord(token: Int, _ change: (inout PaneRecord) -> Void) {
        guard let index = entries.firstIndex(where: { $0.token == token }) else { return }
        change(&entries[index].record)
    }

    func close(token: Int, by closer: TerminalCloser) {
        guard let index = entries.firstIndex(where: { $0.token == token }) else { return }
        let entry = entries.remove(at: index)
        entry.surface.terminate(by: closer)
        NavRegistry.shared.unregister(token: token)
        Log.info("surface stopped (float pane)", category: .surface)
        onSurfacesReleased?([entry.surfaceID])
        onPaneTokensReleased?([token])
    }

    func release(token: Int) -> PaneInTransit? {
        guard let index = entries.firstIndex(where: { $0.token == token }) else { return nil }
        let entry = entries.remove(at: index)
        return PaneInTransit(
            content: .terminal(entry.surface), token: token, surfaceID: entry.surfaceID,
            cwd: entry.surface.currentDirectory ?? entry.cwd, record: entry.record, launch: entry.launch, wasFloat: true
        )
    }

    func receive(_ float: PaneInTransit) {
        guard let surface = float.content.terminal, let surfaceID = float.surfaceID, let launch = float.launch
        else { return }
        surface.delegate = self
        entries.append(
            Entry(
                token: float.token, surfaceID: surfaceID, surface: surface, launch: launch, cwd: float.cwd,
                record: float.record))
    }

    func shutdown(by closer: TerminalCloser) {
        for token in entries.map(\.token) { close(token: token, by: closer) }
    }

    private func entry(of s: TerminalSurface) -> Entry? { entries.first { $0.surface === s } }

    private func retryStart(_ token: Int) {
        guard let entry = entries.first(where: { $0.token == token }) else { return }
        startSurface(entry.surface, entry.surfaceID, entry.launch, entry.record.serverLabels)
    }
}

extension PaneFloats: TerminalSurfaceDelegate {
    func surface(_ s: TerminalSurface, reattachedWithLabels labels: [String: String]) -> [String: String] {
        guard let index = entries.firstIndex(where: { $0.surface === s }) else { return [:] }
        let saved = LayoutDocument.Record(entries[index].record)
        let unlabeled = entries[index].record.load(labels)
        let entry = entries[index]
        onRecordLoaded?(s, entry.surfaceID, entry.record, LayoutDocument.Record(entry.record) != saved)
        return unlabeled
    }
    func surface(_ s: TerminalSurface, labelsDidChange labels: [String: String]) {
        guard let entry = entry(of: s) else { return }
        onLabelsChanged?(s, entry.surfaceID, labels)
    }

    func surface(_ s: TerminalSurface, titleDidChange title: String) {
        guard let entry = entry(of: s) else { return }
        onTitle?(entry.surfaceID, title)
    }
    func surface(_ s: TerminalSurface, didPostNotification n: TerminalNotification) {
        guard let entry = entry(of: s) else { return }
        onNotification?(entry.surfaceID, n)
    }
    func surface(_ s: TerminalSurface, progressDidChange p: TerminalProgress?) {
        guard let entry = entry(of: s) else { return }
        onProgress?(entry.surfaceID, p)
    }
    func surface(_ s: TerminalSurface, programStatusDidChange status: TerminalProgramStatus?) {
        guard let entry = entry(of: s) else { return }
        onProgramStatus?(entry.surfaceID, status)
    }
    func surface(_ s: TerminalSurface, commandDidFinish result: TerminalCommandResult) {
        guard let entry = entry(of: s) else { return }
        onCommandFinished?(entry.surfaceID, result)
    }
    func surfaceDidExit(_ s: TerminalSurface, code: Int32?) {
        guard let token = entry(of: s)?.token else { return }
        onSurfaceExited?(s)
        close(token: token, by: .agent)
    }
    func surfaceDidFailToStart(_ s: TerminalSurface) {
        guard let token = entry(of: s)?.token else { return }
        onSurfaceStartFailed?(
            { [weak self] in self?.retryStart(token) },
            { [weak self] in self?.close(token: token, by: .user) })
    }
    func surface(_ s: TerminalSurface, backgroundDidChange color: Rgb) {
        presenter?.surface(s, backgroundDidChange: color)
    }
    func surface(_ s: TerminalSurface, linkStateDidChange state: TerminalLinkState) {
        presenter?.surface(s, linkStateDidChange: state)
    }
    func surface(_ s: TerminalSurface, sizeOwnerDidChange owner: TerminalSizeOwner?) {
        presenter?.surface(s, sizeOwnerDidChange: owner)
    }
    func surface(_ s: TerminalSurface, hoveredLinkDidChange url: String?) {
        presenter?.surface(s, hoveredLinkDidChange: url)
    }
    func surface(_ s: TerminalSurface, wantsToOpenRemoteFile link: RemoteFileLink) {
        presenter?.surface(s, wantsToOpenRemoteFile: link)
    }
    func surface(_ s: TerminalSurface, wantsToOpenRemotePage link: RemoteWebLink) {
        presenter?.surface(s, wantsToOpenRemotePage: link)
    }
    func surface(_ s: TerminalSurface, heldLink link: HeldLink) {
        presenter?.surface(s, heldLink: link)
    }
    func surface(_ s: TerminalSurface, wantsMenuAt point: CGPoint, link: TerminalLink?) {
        presenter?.surface(s, wantsMenuAt: point, link: link)
    }
    func surfaceWantsFocus(_ s: TerminalSurface) { presenter?.surfaceWantsFocus(s) }
    func surface(_ s: TerminalSurface, cwdDidChange url: URL) {
        presenter?.surface(s, cwdDidChange: url)
        onFolderChanged?()
    }
    func surface(_ s: TerminalSurface, scrollPositionDidChange position: TerminalScrollPosition) {
        presenter?.surface(s, scrollPositionDidChange: position)
    }
    func surface(_ s: TerminalSurface, searchTotalDidChange total: Int?) {
        presenter?.surface(s, searchTotalDidChange: total)
    }
    func surface(_ s: TerminalSurface, searchSelectionDidChange index: Int?, start: TerminalGridMark?) {
        presenter?.surface(s, searchSelectionDidChange: index, start: start)
    }
    func surfaceSelectionDidChange(_ s: TerminalSurface) { presenter?.surfaceSelectionDidChange(s) }
    func surfaceDidEndSearch(_ s: TerminalSurface) { presenter?.surfaceDidEndSearch(s) }
    func surface(_ s: TerminalSurface, wantsSearchWithNeedle needle: String) {
        presenter?.surface(s, wantsSearchWithNeedle: needle)
    }
}
