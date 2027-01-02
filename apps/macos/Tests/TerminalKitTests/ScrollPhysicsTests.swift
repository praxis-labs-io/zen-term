import CoreGraphics
import Foundation
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@Suite(.leakChecked)
struct ScrollPhysicsTests {
    private let extent = ScrollPhysics.Extent(limit: 1000, viewport: 800)
    private static let frame = 1.0 / 120

    private func settle(
        _ physics: inout ScrollPhysics, from offset: CGFloat, after start: TimeInterval
    ) -> [CGFloat] {
        var path: [CGFloat] = []
        var offset = offset
        var time = start
        while physics.isMoving, path.count < 1000 {
            time += Self.frame
            offset = physics.step(from: offset, in: extent, at: time)
            path.append(offset)
        }
        return path
    }

    @Test func aDragInsideTheScrollbackFollowsTheFingersExactly() {
        var physics = ScrollPhysics()
        physics.touch()
        var offset: CGFloat = 500
        for step in 1...30 { offset = physics.drag(by: 3.25, from: offset, in: extent, at: Double(step) * Self.frame) }
        #expect(abs(offset - 597.5) < 0.0001)
        #expect(!physics.isMoving)
    }

    // The distances AppKit's own trackpad stretch gives for the same pull on an 800 point viewport.
    @Test(arguments: [(100.0, 7.43), (400.0, 28.92), (1600.0, 104.35)])
    func aDragPastTheEndStretchesAsAppKitDoes(pull: CGFloat, stretch: CGFloat) {
        var once = ScrollPhysics()
        #expect(abs(once.drag(by: pull, from: 1000, in: extent, at: 0) - 1000 - stretch) < 0.01)

        var inSteps = ScrollPhysics()
        var offset: CGFloat = 1000
        for _ in 0..<50 { offset = inSteps.drag(by: pull / 50, from: offset, in: extent, at: 0) }
        #expect(abs(offset - 1000 - stretch) < 0.01)
    }

    @Test func aDragBackFromAStretchRetracesItAndLeavesTheEnd() {
        var physics = ScrollPhysics()
        let out = physics.drag(by: -300, from: 0, in: extent, at: 0)
        #expect(out < 0)
        #expect(abs(physics.drag(by: 340, from: out, in: extent, at: 0) - 40) < 0.01)
    }

    @Test func lettingGoOfAStretchSettlesAtTheEndWithoutCrossingIt() {
        var physics = ScrollPhysics()
        let out = physics.drag(by: 900, from: 1000, in: extent, at: 0)
        physics.release(at: out, in: extent, at: 0)
        let path = settle(&physics, from: out, after: 0)
        #expect(path.last == 1000)
        #expect(path.allSatisfy { $0 >= 1000 })
        #expect(zip(path, path.dropFirst()).allSatisfy { $0 >= $1 })
    }

    @Test func aCoastIntoTheEndOvershootsOnceAndSettles() {
        var physics = ScrollPhysics()
        physics.touch()
        var offset: CGFloat = 900
        var time = 0.0
        while !physics.isMoving {
            time += Self.frame
            offset = physics.coast(by: 25, from: offset, in: extent, at: time)
        }
        let stretch = offset
        let path = settle(&physics, from: stretch, after: time)
        let peak = path.max() ?? 0
        #expect(peak > 1020 && peak < 1035)
        #expect(path.last == 1000)
        #expect(path.allSatisfy { $0 >= 1000 })
        #expect(physics.coast(by: 25, from: 1000, in: extent, at: time + 1) == 1000, "the rest of the coast moved it")
    }

    @Test func eventsThatArriveTogetherDoNotReadAsSpeed() {
        var physics = ScrollPhysics()
        physics.touch()
        _ = physics.drag(by: 0, from: 999, in: extent, at: 1)
        _ = physics.coast(by: 25, from: 999, in: extent, at: 1.000002)
        #expect((settle(&physics, from: 1000, after: 1).max() ?? 0) < 1035)
    }

    @Test func aFingerLandingStopsASettle() {
        var physics = ScrollPhysics()
        physics.release(at: 1030, in: extent, at: 0)
        #expect(physics.isMoving)
        physics.touch()
        #expect(!physics.isMoving)
    }

    @Test func aWheelNotchGlidesItsWholeDistanceAndStopsAtTheEnd() {
        var physics = ScrollPhysics()
        physics.wheel(by: 48, at: 0)
        let path = settle(&physics, from: 500, after: 0)
        #expect(abs((path.last ?? 0) - 548) < 0.0001)
        #expect(path.count > 5)

        physics.wheel(by: 400, at: 0)
        #expect(settle(&physics, from: 900, after: 0).max() == 1000)
    }

    // Typing at a stretched prompt, or output that fills the screen, can leave the end behind mid-settle.
    @Test func aSettleLeavesAViewportThatMovedAwayAlone() {
        var physics = ScrollPhysics()
        physics.release(at: -20, in: extent, at: 0)
        #expect(physics.step(from: 1000, in: extent, at: Self.frame) == 1000)
        #expect(!physics.isMoving)
    }
}
