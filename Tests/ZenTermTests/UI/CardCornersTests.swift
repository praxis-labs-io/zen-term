import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class CardCornersTests {
    private let originalConfig = GeneralConfig.current
    private let window = CGRect(x: 0, y: 0, width: 1000, height: 700)
    private let gutter: CGFloat = 8
    private let band: CGFloat = 40
    private let sidebar: CGFloat = 240

    init() {
        var config = GeneralConfig.builtIn
        config.windowGutter = 64
        GeneralConfig.setCurrentForTesting(config)
    }

    isolated deinit {
        GeneralConfig.setCurrentForTesting(originalConfig)
    }

    private func corners(of card: CGRect) -> CardCorners.Mask {
        CardCorners.inWindowCorners(of: card, in: window, gutter: gutter)
    }

    @Test func aLonePaneAboveTheBand_withTheSidebarHidden_takesBothTopCorners() {
        let pane = CGRect(x: gutter, y: band, width: 1000 - 2 * gutter, height: 700 - band - gutter)
        #expect(corners(of: pane) == [.topLeft, .topRight])
    }

    @Test func aLonePaneBesideTheSidebar_takesOnlyItsTopRight() {
        let pane = CGRect(x: sidebar, y: band, width: 1000 - sidebar - gutter, height: 700 - band - gutter)
        #expect(corners(of: pane) == [.topRight])
    }

    @Test func splitPanes_takeOnlyTheCornersTheyHold() {
        let left = CGRect(x: gutter, y: band, width: 490, height: 700 - band - gutter)
        let topRight = CGRect(x: 504, y: 360, width: 1000 - 504 - gutter, height: 700 - 360 - gutter)
        let bottomRight = CGRect(x: 504, y: band, width: 1000 - 504 - gutter, height: 310)
        #expect(corners(of: left) == [.topLeft])
        #expect(corners(of: topRight) == [.topRight])
        #expect(corners(of: bottomRight) == [])
    }

    @Test func aCardOneGutterFromEveryEdge_takesAllFour() {
        #expect(corners(of: window.insetBy(dx: gutter, dy: gutter)) == .all)
    }

    @Test func aHalfPointOff_stillTouches() {
        let pane = CGRect(x: gutter + 0.5, y: band, width: 1000 - 2 * gutter - 0.5, height: 700 - band - gutter + 0.5)
        #expect(corners(of: pane) == [.topLeft, .topRight])
    }

    @Test func aZeroGutter_touchesAtTheWindowEdge() {
        let pane = CGRect(x: 0, y: band, width: 1000, height: 700 - band)
        #expect(CardCorners.inWindowCorners(of: pane, in: window, gutter: 0) == [.topLeft, .topRight])
        #expect(CardCorners.inWindowCorners(of: pane, in: window, gutter: gutter) == [])
    }

    @Test func aCornerInAWindowCorner_staysConcentric_andTheRestTakeTheSurfaceRadius() {
        let corners = CardCorners(inWindowCorner: [.topRight])
        #expect(corners.radius(at: .topRight) == CardCorners.windowCornerRadius)
        #expect(corners.radius(at: .topLeft) == ChromeMetrics.Radius.surface)
        #expect(CardCorners.windowCornerRadius == ChromeMetrics.Radius.control, "a 64pt gutter hits the floor")
    }

    @Test(arguments: [false, true])
    func thePath_roundsTheWindowCornerOnTheCornerItNames(flipped: Bool) {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 100)
        let path = CardCorners(inWindowCorner: [.topLeft]).path(in: rect, flipped: flipped)
        let nearTop: CGFloat = flipped ? 3 : 97
        let nearBottom: CGFloat = flipped ? 97 : 3
        #expect(path.contains(CGPoint(x: 3, y: nearTop)), "the window corner's smaller radius keeps this point")
        #expect(!path.contains(CGPoint(x: 3, y: nearBottom)), "the surface radius cuts this point away")
    }
}
