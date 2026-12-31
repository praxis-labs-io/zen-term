import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct CursorTrailFlightTests {
    private typealias Quad = CursorTrailFlight.Quad

    private let from = CGRect(x: 0, y: 0, width: 10, height: 20)
    private let right = CGRect(x: 100, y: 0, width: 10, height: 20)

    @Test func aMoveRightPutsTheRightCornersThereAtOnce_andLeavesTheLeftBehind() throws {
        let flight = try #require(CursorTrailFlight(from: Quad(from), to: right, lineHeight: 20, at: 5, duration: 1))
        let quad = flight.quad(at: 5)

        #expect(quad.topRight == Quad(right).topRight)
        #expect(quad.bottomRight == Quad(right).bottomRight)
        #expect(quad.topLeft == Quad(from).topLeft)
        #expect(quad.bottomLeft == Quad(from).bottomLeft)
    }

    @Test func aStraightMoveHasABluntTailThatCatchesUp_andADiagonalOneHasNone() throws {
        let sideways = try #require(CursorTrailFlight(from: Quad(from), to: right, lineHeight: 20, at: 0, duration: 1))
        let up = from.offsetBy(dx: 0, dy: 100)
        let rising = try #require(CursorTrailFlight(from: Quad(from), to: up, lineHeight: 20, at: 0, duration: 1))
        let away = try #require(
            CursorTrailFlight(from: Quad(from), to: from.offsetBy(dx: 90, dy: 90), lineHeight: 20, at: 0, duration: 1))

        #expect(sideways.bluntTail(at: 0) == CGPoint(x: from.minX, y: from.midY))
        #expect(sideways.bluntTail(at: 1) == CGPoint(x: right.minX, y: right.midY))
        #expect(rising.bluntTail(at: 0) == CGPoint(x: from.midX, y: from.minY))
        #expect(away.bluntTail(at: 0) == nil)
    }

    @Test func aFlightEndsOnTheCursor() throws {
        let up = CGRect(x: 40, y: 200, width: 4, height: 30)
        let flight = try #require(CursorTrailFlight(from: Quad(from), to: up, lineHeight: 20, at: 5, duration: 1))

        #expect(flight.quad(at: 5.9) != Quad(up))
        #expect(flight.quad(at: 6) == Quad(up))
    }

    @Test func aDiagonalMoveBringsTheSideCornersInBeforeTheTail() throws {
        let away = CGRect(x: 100, y: 100, width: 10, height: 20)
        let flight = try #require(CursorTrailFlight(from: Quad(from), to: away, lineHeight: 20, at: 0, duration: 1))
        let quad = flight.quad(at: 0.5)

        #expect(quad.topRight == Quad(away).topRight)
        #expect(quad.topLeft == Quad(away).topLeft)
        #expect(quad.bottomRight == Quad(away).bottomRight)
        #expect(quad.bottomLeft != Quad(away).bottomLeft)
    }

    @Test func aDiagonalMoveMeetsTheCursorWithAWholeEdge() throws {
        let wide = from.offsetBy(dx: 300, dy: 60)
        let steep = from.offsetBy(dx: 10, dy: -300)
        let across = try #require(CursorTrailFlight(from: Quad(from), to: wide, lineHeight: 20, at: 0, duration: 1))
            .quad(at: 0)
        let down = try #require(CursorTrailFlight(from: Quad(from), to: steep, lineHeight: 20, at: 0, duration: 1))
            .quad(at: 0)

        #expect(across.topRight == Quad(wide).topRight)
        #expect(across.bottomRight == Quad(wide).bottomRight)
        #expect(down.bottomLeft == Quad(steep).bottomLeft)
        #expect(down.bottomRight == Quad(steep).bottomRight)
    }

    @Test func aTurnMidFlightStartsAsWideAsTheCursor() throws {
        let up = from.offsetBy(dx: 0, dy: 300)
        let flight = try #require(CursorTrailFlight(from: Quad(from), to: up, lineHeight: 20, at: 0, duration: 1))

        #expect(flight.handoff(of: flight.quad(at: 0), to: up.offsetBy(dx: 300, dy: 0)) == Quad(up))
        #expect(flight.handoff(of: flight.quad(at: 0), to: from) == Quad(up))
    }

    @Test func aMoveOnTheSameWayContinuesTheTrailAsDrawn() throws {
        let flight = try #require(CursorTrailFlight(from: Quad(from), to: right, lineHeight: 20, at: 0, duration: 1))
        let shown = flight.quad(at: 0)

        #expect(flight.handoff(of: shown, to: right.offsetBy(dx: 200, dy: 0)) == shown)
    }

    @Test func typingRightAfterAJumpLeavesTheTrailAsDrawn() throws {
        let up = from.offsetBy(dx: 0, dy: 300)
        let flight = try #require(CursorTrailFlight(from: Quad(from), to: up, lineHeight: 20, at: 0, duration: 1))
        let shown = flight.quad(at: 0)

        #expect(flight.handoff(of: shown, to: up.offsetBy(dx: 10, dy: 0)) == shown)
    }

    @Test func typingACharacterDrawsNoTrail_andAJumpDoes() {
        #expect(
            CursorTrailFlight(from: Quad(from), to: from.offsetBy(dx: 10, dy: 0), lineHeight: 20, at: 0, duration: 1)
                == nil)
        #expect(
            CursorTrailFlight(from: Quad(from), to: from.offsetBy(dx: 40, dy: 0), lineHeight: 20, at: 0, duration: 1)
                != nil)
    }

    @Test func typingWithAnUnderlineCursorDrawsNoTrail_andAJumpDoes() {
        let stroke = CGRect(x: 0, y: 0, width: 10, height: 2)
        func flight(right: CGFloat) -> CursorTrailFlight? {
            CursorTrailFlight(
                from: Quad(stroke), to: stroke.offsetBy(dx: right, dy: 0), lineHeight: 20, at: 0, duration: 1)
        }
        #expect(flight(right: 10) == nil)
        #expect(flight(right: 20) == nil)
        #expect(flight(right: 40) != nil)
    }

    @Test func aCursorThatStaysPutDrawsNoTrail() {
        #expect(CursorTrailFlight(from: Quad(from), to: from, lineHeight: 20, at: 0, duration: 1) == nil)
    }
}
