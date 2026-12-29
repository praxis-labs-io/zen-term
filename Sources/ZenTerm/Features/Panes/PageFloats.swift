import AppKit
import PageKit
import PaneKit

/// A tab's page floats: pages a person acts on, such as a login, shown over the tab until they close. The layout
/// keeps none, since each is done once the person is.
@MainActor
final class PageFloats: NSObject {
    private final class WindowVisibility {
        var overlays: Set<ObjectIdentifier> = []
        var revision = 0
    }

    private final class Overlay: SurfaceFloatOverlay {
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let window, window !== newWindow {
                let visibility = PageFloats.visibility(in: window)
                visibility.overlays.remove(ObjectIdentifier(self))
                visibility.revision += 1
            }
            if let newWindow, newWindow !== window {
                let visibility = PageFloats.visibility(in: newWindow)
                visibility.overlays.insert(ObjectIdentifier(self))
                visibility.revision += 1
            }
            super.viewWillMove(toWindow: newWindow)
        }
    }

    private static let windowVisibility = NSMapTable<NSWindow, WindowVisibility>.weakToStrongObjects()

    static func snapshotRevision(in window: NSWindow) -> Int? {
        let visibility = Self.visibility(in: window)
        return visibility.overlays.isEmpty ? visibility.revision : nil
    }

    private static func visibility(in window: NSWindow) -> WindowVisibility {
        if let visibility = windowVisibility.object(forKey: window) { return visibility }
        let visibility = WindowVisibility()
        windowVisibility.setObject(visibility, forKey: window)
        return visibility
    }

    private struct Entry {
        let token: Int
        let page: PageSurface
        let record: PaneRecord
        let overlay: SurfaceFloatOverlay
    }

    private var entries: [Entry] = []
    private let host: NSView
    private let folders: PageFolderServer?
    private let favicons: PageFavicons?
    private let history: PageHistory
    private let machine: () -> ShellMachine
    private let workspace: URL?

    var onShown: (() -> Void)?
    var onTopClosed: (() -> Void)?
    var onPaneTokensReleased: (([Int]) -> Void)?
    var onConfirmPageDownload: ((PageSurface, String, String, @escaping (Bool) -> Void) -> Void)?
    var onRequestToast: ((ToastContent) -> Void)?
    var openPagesElsewhere: (() -> [PageAddressList.OpenPage])?
    var onFocusOpenPage: ((Int) -> Void)?
    var onOpenRecentPage: ((RecentPage) -> Void)?
    var onOpenLinkInNewTab: ((URL) -> Void)?
    var onPageMessage: ((PageSurface, String) async -> String?)?

    init(
        host: NSView, folders: PageFolderServer?, workspace: URL?, favicons: PageFavicons?,
        history: PageHistory = .shared, machine: @escaping () -> ShellMachine
    ) {
        self.host = host
        self.folders = folders
        self.workspace = workspace
        self.favicons = favicons
        self.history = history
        self.machine = machine
        super.init()
    }

    var handles: [PaneHandle] {
        entries.map { PaneHandle(token: $0.token, content: .page($0.page), location: .float, record: $0.record) }
    }

    var topmostHeader: PaneHeader? { entries.last?.overlay.header }

    func contains(token: Int) -> Bool { entries.contains { $0.token == token } }

    func open(_ launch: PageLaunch, cwd: URL?) -> Int {
        let page = PageSurface(
            folders: folders, markdown: MarkdownPage.renderer, baseStylesheet: PageTheme.base,
            fileStylesheet: PageTheme.file, code: MarkdownPage.code, table: TablePage.table, favicons: favicons,
            agentID: launch.agentID)
        page.theme = PageTheme.variables()
        page.delegate = self
        page.tunnel = machine().name.map { PageForwards.shared.tunnel(on: $0) }
        let token = NavRegistry.shared.mintToken(restoring: nil)
        NavRegistry.shared.register(token: token) { _ in }
        let overlay = Overlay(
            card: ToolFloat.paneCard, content: page.view, header: header(of: page, token: token, cwd: cwd)
        ) { [weak self] in self?.close(token: token) }
        overlay.onThemeChange = { [weak page] in page?.theme = PageTheme.variables() }
        entries.append(Entry(token: token, page: page, record: launch.record, overlay: overlay))
        host.addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            overlay.topAnchor.constraint(equalTo: host.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
        try? page.load(launch.address, folder: cwd)
        overlay.animateIn()
        onShown?()
        page.focus()
        return token
    }

    func focus(token: Int) {
        guard let entry = entries.first(where: { $0.token == token }) else { return }
        onShown?()
        entry.page.focus()
    }

    func focusTopmost() -> Bool {
        guard let token = entries.last?.token else { return false }
        focus(token: token)
        return true
    }

    func closeTopmost() -> Bool {
        guard let token = entries.last?.token else { return false }
        close(token: token)
        return true
    }

    func close(token: Int) {
        guard let index = entries.firstIndex(where: { $0.token == token }) else { return }
        let wasTop = index == entries.count - 1
        let entry = entries.remove(at: index)
        entry.page.end()
        entry.overlay.animateOut { entry.overlay.removeFromSuperview() }
        NavRegistry.shared.unregister(token: token)
        onPaneTokensReleased?([token])
        if wasTop { onTopClosed?() }
    }

    func shutdown() {
        for token in entries.map(\.token) { close(token: token) }
    }

    private func header(of page: PageSurface, token: Int, cwd: URL?) -> PaneHeader {
        let header = PaneHeader(
            content: PaneCanvasController.pageHeaderContent(page, workspace: workspace),
            controls: [.back, .reload, .end],
            onControl: { [weak self, weak page] control in
                switch control {
                case .back: page?.goBack()
                case .reload: page?.reload()
                default: self?.close(token: token)
                }
            })
        header.onAddressSubmit = { [weak page] typed in
            guard let page else { return false }
            do {
                try page.load(typed, folder: cwd)
                return true
            } catch {
                return false
            }
        }
        header.onAddressEnd = { [weak page] in page?.focus() }
        header.listAddresses(
            of: page, workspace: workspace, openPages: { [weak self] in self?.openPagesElsewhere?() ?? [] },
            recent: history, focus: { [weak self] in self?.onFocusOpenPage?($0) },
            open: { [weak self] in self?.onOpenRecentPage?($0) })
        PagePanel.refresh(header, showing: page, workspace: workspace)
        PaneMenu.attach(to: header) { [weak page] header in
            PaneMenu.floatGroups(of: header, lead: PaneMenu.page(of: page))
        }
        return header
    }
}

extension PageFloats: PageSurfaceDelegate {
    func pageDidChange(_ page: PageSurface) {
        PageFailureView.reflect(page)
        history.record(page)
        if let header = entries.first(where: { $0.page === page })?.overlay.header {
            PagePanel.refresh(header, showing: page, workspace: workspace)
        }
    }

    func pageWantsFocus(_ page: PageSurface) {}

    func page(_ page: PageSurface, confirmDownload name: String, from site: String, answer: @escaping (Bool) -> Void) {
        guard let onConfirmPageDownload else { return answer(false) }
        onConfirmPageDownload(page, name, site, answer)
    }

    func page(_ page: PageSurface, ended download: PageDownloads.Item) {
        onRequestToast?(PaneCanvasController.downloadEndedToast(download))
    }

    func page(_ page: PageSurface, open url: URL, in destination: PageLinkDestination) {
        guard destination == .newTab else { return NSSound.beep() }
        onOpenLinkInNewTab?(url)
    }

    func pageCanOpenBeside(_ page: PageSurface) -> Bool { false }

    func pageDidFinishLoad(_ page: PageSurface) {}

    func page(_ page: PageSurface, didSendMessage json: String) async -> String? {
        guard let onPageMessage else { return "This page has no parent pane." }
        return await onPageMessage(page, json)
    }
}
