import AppKit

final class DestinationHighlight {
    private weak var view: NSView?
    private var work: DispatchWorkItem?
    private(set) var isActive = false

    init(view: NSView) {
        self.view = view
        view.wantsLayer = true
    }

    func flash(_ color: NSColor) {
        work?.cancel()
        isActive = true
        view?.layer?.backgroundColor = color.cgColor
        let work = DispatchWorkItem { [weak self] in
            self?.isActive = false
            self?.view?.layer?.backgroundColor = nil
        }
        self.work = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.Linger.notice, execute: work)
    }

    func reapply(_ color: NSColor) {
        view?.layer?.backgroundColor = isActive ? color.cgColor : nil
    }
}
