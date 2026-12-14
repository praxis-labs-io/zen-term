import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized, .scopedMotion)
@MainActor
final class MotionTests {
    private let originalReduceMotion = Motion.isReduceMotionEnabled

    isolated deinit {
        Motion.isReduceMotionEnabled = originalReduceMotion
    }

    @Test func underReduceMotion_springScaleFadeAppearing_runsItsCompletionSynchronously() {
        Motion.isReduceMotionEnabled = { true }
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))

        var ran = false
        Motion.springScaleFade(view, appearing: true) { ran = true }

        #expect(ran, "completion must run synchronously under Reduce Motion")
    }

    @Test func underReduceMotion_springScaleFadeDisappearing_runsItsCompletionSynchronously() {
        Motion.isReduceMotionEnabled = { true }
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))

        var ran = false
        Motion.springScaleFade(view, appearing: false) { ran = true }

        #expect(ran)
    }

    @Test func underReduceMotion_easeSetsTheModelValue_andRunsItsCompletion() {
        Motion.isReduceMotionEnabled = { true }
        let layer = CALayer()
        layer.opacity = 0

        var ran = false
        Motion.ease(layer, keyPath: "opacity", to: Float(1)) { ran = true }

        #expect(ran)
        #expect(layer.opacity == 1)
    }

    @Test func theMotionSettingForcesReduceMotionOnAndOff() {
        MotionConfig.apply(.on)
        #expect(Motion.isReduceMotionEnabled())
        MotionConfig.apply(.off)
        #expect(!Motion.isReduceMotionEnabled())
    }

    @Test func theSystemMotionSettingRestoresTheSystemReader() {
        let systemValue = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        MotionConfig.apply(.on)
        #expect(Motion.isReduceMotionEnabled())
        MotionConfig.apply(.system)
        #expect(Motion.isReduceMotionEnabled() == systemValue, "`.system` must restore the OS reader")
    }
}
