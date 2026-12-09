import AppKit
import ZenTermTestSupport

@testable import ZenTerm

// A tab laid out in a root view the size of a window's content under Reduce Motion, recording what it spawns and hands up.
@MainActor
final class MountedTab {
    private final class Spawns {
        var all: [RecordingSurface] = []
    }

    let tab: TabController
    private let root: NSView
    private let spawns = Spawns()
    private let originalReduceMotion = Motion.isReduceMotionEnabled
    private(set) var toasts: [ToastContent] = []
    private(set) var headerChords: [KeyInterceptor.ReservedChord] = []

    init(size: NSSize = NSSize(width: 1200, height: 700)) {
        Motion.isReduceMotionEnabled = { true }
        let spawns = spawns
        tab = TabController(
            initialCWD: nil,
            makeSurface: {
                let surface = RecordingSurface()
                spawns.all.append(surface)
                return surface
            })
        root = NSView(frame: NSRect(origin: .zero, size: size))
        tab.view.frame = root.bounds
        tab.view.autoresizingMask = [.width, .height]
        root.addSubview(tab.view)
        tab.onRequestToast = { [weak self] in self?.toasts.append($0) }
        tab.onHeaderControl = { [weak self] in self?.headerChords.append($0) }
        tab.start()
        settle()
    }

    var spawned: [RecordingSurface] { spawns.all }

    func shutdown() {
        tab.shutdown()
        Motion.isReduceMotionEnabled = originalReduceMotion
    }

    func settle() { root.layoutSubtreeIfNeeded() }

    func resize(to size: NSSize) {
        root.setFrameSize(size)
        settle()
    }

    var hosts: [PanelHostView] { Self.descendants(of: tab.view).compactMap { $0 as? PanelHostView } }

    var paneHosts: [PanelHostView] {
        hosts.filter { $0.header?.controlsForTesting.contains(.splitHorizontal) == true }
    }

    var drawers: [PanelHostView] { hosts.filter { !paneHosts.contains($0) } }

    var focused: PanelHostView? { tab.focusedScrollTarget?.panel }

    func isShown(_ host: PanelHostView) -> Bool { host.isDescendant(of: tab.view) }

    func surface(of host: PanelHostView) -> RecordingSurface? {
        spawned.first { $0.view.isDescendant(of: host) }
    }

    var lastSpawned: RecordingSurface? { spawned.last }

    var focusModeToasts: [ToastContent] { toasts.filter { $0.title == "Focus Mode" } }

    private static func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
