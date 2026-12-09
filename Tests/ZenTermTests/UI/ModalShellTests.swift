import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .reducedMotion)
@MainActor
final class ModalShellTests {
    private final class Sink {
        var cancelled = 0
        var dismissed = 0
        var cancelOverrides = 0
    }

    private final class TestShell: ModalShell {
        var overlaid = false
        var busy = false
        var onCancelOverride: (() -> Void)?

        override var isShowingOverlaidCard: Bool { overlaid }
        override var isBusy: Bool { busy }

        override func cancel() {
            if let onCancelOverride {
                onCancelOverride()
                return
            }
            super.cancel()
        }
    }

    private let host = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 400))
    private let sink = Sink()

    @Test func escWhileDismissing_isNotClaimed() throws {
        let shell = mount()
        shell.animateOut {}

        #expect(!shell.performKeyEquivalent(with: try TypedKey.escape.event()))
        #expect(sink.cancelled == 0)
    }

    @Test func aClickWhileDismissing_fallsThrough() throws {
        let shell = mount()
        let center = NSPoint(x: host.bounds.midX, y: host.bounds.midY)
        #expect(try #require(host.hitTest(center)).isDescendant(of: shell))

        shell.animateOut {}

        #expect(host.hitTest(center)?.isDescendant(of: shell) != true)
    }

    @Test func escWhileShowingAnOverlaidCard_isLeftToTheCardOnTop() throws {
        let shell = mount()
        shell.overlaid = true

        #expect(!shell.performKeyEquivalent(with: try TypedKey.escape.event()))
        #expect(sink.cancelled == 0)
    }

    @Test func whileBusy_escAndBackdropDoNothing() throws {
        let shell = mount(withOnDismiss: true)
        shell.busy = true

        _ = shell.performKeyEquivalent(with: try TypedKey.escape.event())
        try #require(backdrop(in: shell)).mouseDown(with: NSEvent())

        #expect(sink.cancelled == 0)
        #expect(sink.dismissed == 0)
    }

    @Test func withOnDismiss_backdropDismisses_andEscCancels() throws {
        let shell = mount(withOnDismiss: true)

        try #require(backdrop(in: shell)).mouseDown(with: NSEvent())
        #expect(sink.dismissed == 1)
        #expect(sink.cancelled == 0)

        #expect(shell.performKeyEquivalent(with: try TypedKey.escape.event()))
        #expect(sink.cancelled == 1)
        #expect(sink.dismissed == 1)
    }

    @Test func withoutOnDismiss_backdropCancels() throws {
        let shell = mount()

        try #require(backdrop(in: shell)).mouseDown(with: NSEvent())

        #expect(sink.cancelled == 1)
    }

    @Test func aSubclassOverridingCancel_getsEsc() throws {
        let shell = mount()
        shell.onCancelOverride = { [sink] in sink.cancelOverrides += 1 }

        #expect(shell.performKeyEquivalent(with: try TypedKey.escape.event()))

        #expect(sink.cancelOverrides == 1)
        #expect(sink.cancelled == 0)
    }

    private func mount(withOnDismiss: Bool = false) -> TestShell {
        let sink = sink
        let shell = TestShell(
            width: 300, onCancel: { sink.cancelled += 1 },
            onDismiss: withOnDismiss ? { sink.dismissed += 1 } : nil)
        host.addSubview(shell)
        NSLayoutConstraint.activate([
            shell.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            shell.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            shell.topAnchor.constraint(equalTo: host.topAnchor),
            shell.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
        host.layoutSubtreeIfNeeded()
        return shell
    }

    private func backdrop(in shell: NSView) -> BackdropView? {
        shell.subviews.compactMap { $0 as? BackdropView }.first
    }
}
