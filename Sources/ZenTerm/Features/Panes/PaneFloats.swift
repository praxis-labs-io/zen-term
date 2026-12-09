import AppKit
import AppLog
import LayoutKit
import TerminalKit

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
    private var exitHold = LaunchedExitHold<Int>()
    private let workspaceEnv: [String: String]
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
    var onLaunchedPaneExited: ((LaunchedPaneExit) -> Void)?
    var onProgramLaunched: ((SurfaceID, String) -> Void)?
    var onNotification: ((SurfaceID, TerminalNotification) -> Void)?
    var onCommandFinished: ((SurfaceID, TerminalCommandResult) -> Void)?
    var onProgress: ((SurfaceID, TerminalProgress?) -> Void)?
    var onProgramStatus: ((SurfaceID, TerminalProgramStatus?) -> Void)?
    var onTitle: ((SurfaceID, String) -> Void)?
    // Whether the load changed what the layout saves for the pane.
    var onRecordLoaded: ((TerminalSurface, Bool) -> Void)?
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
                token: $0.token, surfaceID: $0.surfaceID, surface: $0.surface, location: .float,
                cwd: $0.surface.currentDirectory ?? $0.cwd, record: $0.record)
        }
    }

    var surfaces: [TerminalSurface] { entries.map(\.surface) }

    var surfaceIDs: [SurfaceID] { entries.map(\.surfaceID) }

    func contains(token: Int) -> Bool { entries.contains { $0.token == token } }

    func contains(surface id: SurfaceID) -> Bool { entries.contains { $0.surfaceID == id } }

    func surface(_ id: SurfaceID) -> TerminalSurface? { entries.first { $0.surfaceID == id }?.surface }

    // Sized before it starts, because a view never attached to a window has no frame to push to its grid.
    func open(running program: PaneProgram?, cwd: URL?, size: NSSize?, restoring: Int? = nil) -> Int {
        let surface = makeSurface()
        surface.delegate = self
        let token = NavRegistry.shared.mintToken(restoring: restoring)
        NavRegistry.shared.register(token: token) { _ in }
        let surfaceID = SurfaceIDs.mint()
        let env = PaneEnvironment.variables(base: workspaceEnv, token: token)
        var launch =
            if let program {
                ShellLaunch.program(
                    program.command, cwd: cwd, env: env, exitClosesPane: program.exitClosesPane,
                    marksExit: program.marksExit, on: machine())
            } else {
                ShellLaunch.shell(cwd: cwd, env: env, on: machine())
            }
        launch.backingScale = backingScale
        if program?.exitClosesPane == true { exitHold.watch(token) }
        let record = program?.record ?? PaneRecord()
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

    func close(token: Int) {
        guard let index = entries.firstIndex(where: { $0.token == token }) else { return }
        if let exit = exitHold.takeAtClose(token) { handOver(exit, of: entries[index]) }
        let entry = entries.remove(at: index)
        entry.surface.terminate()
        NavRegistry.shared.unregister(token: token)
        Log.info("surface stopped (float pane)", category: .surface)
        onSurfacesReleased?([entry.surfaceID])
        onPaneTokensReleased?([token])
    }

    func shutdown() {
        for token in entries.map(\.token) { close(token: token) }
    }

    private func entry(of s: TerminalSurface) -> Entry? { entries.first { $0.surface === s } }

    private func closeExited(_ token: Int) {
        guard let entry = entries.first(where: { $0.token == token }), let exit = exitHold.take(token) else { return }
        handOver(exit, of: entry)
        close(token: token)
    }

    private func handOver(_ exit: (exitCode: Int?, lastLines: String?, outputFile: URL?), of entry: Entry) {
        onLaunchedPaneExited?(
            LaunchedPaneExit(
                token: entry.token, record: entry.record, exitCode: exit.exitCode, lastLines: exit.lastLines,
                outputFile: exit.outputFile))
    }

    private func retryStart(_ token: Int) {
        guard let entry = entries.first(where: { $0.token == token }) else { return }
        startSurface(entry.surface, entry.surfaceID, entry.launch, entry.record.serverLabels)
    }
}

extension PaneFloats: TerminalSurfaceDelegate {
    func surface(_ s: TerminalSurface, reattachedWithLabels labels: [String: String]) -> [String: String] {
        guard let index = entries.firstIndex(where: { $0.surface === s }) else { return [:] }
        let saved = LayoutDocument.Record(entries[index].record)
        defer { onRecordLoaded?(s, LayoutDocument.Record(entries[index].record) != saved) }
        return entries[index].record.load(labels)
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
        exitHold.recordMark(entry.token, exitCode: result.exitCode)
        onCommandFinished?(entry.surfaceID, result)
        if exitHold.hasExited(entry.token) { closeExited(entry.token) }
    }
    func surfaceDidExit(_ s: TerminalSurface, code: Int32?) {
        guard let token = entry(of: s)?.token else { return }
        onSurfaceExited?(s)
        guard exitHold.closesOnExit(token) else { return close(token: token) }
        let lastLines = s.text(lastLines: LaunchedExitHold<Int>.tailLines)
        let exitCode = code.map(Int.init)
        exitHold.recordEnd(token, exitCode: exitCode, lastLines: lastLines)
        RunOutput.save(s, token: token) { [weak self] in
            self?.exited(token, exitCode: exitCode, lastLines: lastLines, outputFile: $0)
        }
    }

    private func exited(_ token: Int, exitCode: Int?, lastLines: String?, outputFile: URL?) {
        exitHold.recordExit(token, exitCode: exitCode, lastLines: lastLines, outputFile: outputFile)
        if exitHold.hasMark(token) { return closeExited(token) }
        DispatchQueue.main.asyncAfter(deadline: .now() + LaunchedExitHold<Int>.markGrace) { [weak self] in
            self?.closeExited(token)
        }
    }
    func surfaceDidFailToStart(_ s: TerminalSurface) {
        guard let token = entry(of: s)?.token else { return }
        onSurfaceStartFailed?(
            { [weak self] in self?.retryStart(token) },
            { [weak self] in self?.close(token: token) })
    }
    func surface(_ s: TerminalSurface, backgroundDidChange color: TerminalColor) {
        presenter?.surface(s, backgroundDidChange: color)
    }
    func surface(_ s: TerminalSurface, linkStateDidChange state: TerminalLinkState) {
        presenter?.surface(s, linkStateDidChange: state)
    }
    func surface(_ s: TerminalSurface, hoveredLinkDidChange url: String?) {
        presenter?.surface(s, hoveredLinkDidChange: url)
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
