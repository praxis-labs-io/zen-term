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

    @Test func theLandingFunctionMatchesTheLandingCurve() {
        #expect(Motion.FramePath.landing(0) < 0.001)
        #expect(Motion.FramePath.landing(1) == 1)
        #expect(abs(Motion.FramePath.landing(0.2) - 0.752) < 0.005)
        #expect(abs(Motion.FramePath.landing(0.5) - 0.972) < 0.005)
    }

    @Test func anOptimizedCardStartsAtItsHomeAndEndsAtRest() throws {
        let style = Motion.style
        defer { Motion.style = style }
        Motion.style = .optimized
        let home = CGRect(x: 10, y: 20, width: 30, height: 40)
        let rest = CGRect(x: 100, y: 100, width: 600, height: 400)
        let anchor = CGPoint(x: 0.5, y: 0.5)

        let path = Motion.FramePath.arrival(from: home, to: rest, rest: rest, anchor: anchor, travel: 1, settle: 1)

        let values = try #require(path.values as? [NSValue])
        let first = try #require(values.first).caTransform3DValue
        let last = try #require(values.last).caTransform3DValue
        #expect(path.duration == Motion.FramePath.cardDuration)
        #expect(abs(first.m11 - 0.05) < 0.001)
        #expect(abs(last.m11 - 1) < 0.001)
        #expect(abs(last.m41) < 0.001)
    }
}
