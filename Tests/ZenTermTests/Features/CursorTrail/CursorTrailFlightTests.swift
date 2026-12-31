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
        let flight = try #require(CursorTrailFlight(from: Quad(from), to: right, at: 5, duration: 1))
        let quad = flight.quad(at: 5)

        #expect(quad.topRight == Quad(right).topRight)
        #expect(quad.bottomRight == Quad(right).bottomRight)
        #expect(quad.topLeft == Quad(from).topLeft)
        #expect(quad.bottomLeft == Quad(from).bottomLeft)
    }

    @Test func aSidewaysMoveDrawsItsTailToAPoint() throws {
        let flight = try #require(CursorTrailFlight(from: Quad(from), to: right, at: 0, duration: 1))
        let quad = flight.quad(at: 0.5)

        #expect(quad.topLeft == quad.bottomLeft)
        #expect(quad.topLeft.y == right.midY)
        #expect(quad.topRight == Quad(right).topRight)
        #expect(quad.bottomRight == Quad(right).bottomRight)
    }

    @Test func aSidewaysMoveBackPointsTheOtherWay() throws {
        let flight = try #require(CursorTrailFlight(from: Quad(right), to: from, at: 0, duration: 1))
        let quad = flight.quad(at: 0.5)

        #expect(quad.topRight == quad.bottomRight)
        #expect(quad.topLeft == Quad(from).topLeft)
    }

    @Test func aVerticalMoveDrawsItsTailToAPoint() throws {
        let up = from.offsetBy(dx: 0, dy: 100)
        let rising = try #require(CursorTrailFlight(from: Quad(from), to: up, at: 0, duration: 1)).quad(at: 0.5)
        let falling = try #require(CursorTrailFlight(from: Quad(up), to: from, at: 0, duration: 1)).quad(at: 0.5)

        #expect(rising.bottomLeft == rising.bottomRight)
        #expect(rising.topLeft == Quad(up).topLeft)
        #expect(falling.topLeft == falling.topRight)
        #expect(falling.bottomLeft == Quad(from).bottomLeft)
    }

    @Test func aFlightEndsOnTheCursor() throws {
        let up = CGRect(x: 40, y: 200, width: 4, height: 30)
        let flight = try #require(CursorTrailFlight(from: Quad(from), to: up, at: 5, duration: 1))

        #expect(flight.quad(at: 5.9) != Quad(up))
        #expect(flight.quad(at: 6) == Quad(up))
    }

    @Test func aDiagonalMoveBringsTheSideCornersInBeforeTheTail() throws {
        let away = CGRect(x: 100, y: 100, width: 10, height: 20)
        let flight = try #require(CursorTrailFlight(from: Quad(from), to: away, at: 0, duration: 1))
        let quad = flight.quad(at: 0.5)

        #expect(quad.topRight == Quad(away).topRight)
        #expect(quad.topLeft == Quad(away).topLeft)
        #expect(quad.bottomRight == Quad(away).bottomRight)
        #expect(quad.bottomLeft != Quad(away).bottomLeft)
    }

    @Test func typingACharacterDrawsNoTrail_andAJumpDoes() {
        #expect(CursorTrailFlight(from: Quad(from), to: from.offsetBy(dx: 10, dy: 0), at: 0, duration: 1) == nil)
        #expect(CursorTrailFlight(from: Quad(from), to: from.offsetBy(dx: 40, dy: 0), at: 0, duration: 1) != nil)
    }

    @Test func aCursorThatStaysPutDrawsNoTrail() {
        #expect(CursorTrailFlight(from: Quad(from), to: from, at: 0, duration: 1) == nil)
    }
}
