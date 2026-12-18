import Foundation
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@Suite(.leakChecked)
struct LinkClickTests {
    private static let link = "https://example.com/a"
    private static let cell = CGSize(width: 8, height: 16)
    private static let start = CGPoint(x: 100, y: 100)

    private func pressed(clickCount: Int = 1) -> LinkClick {
        var click = LinkClick()
        click.press(Self.link, at: Self.start, clickCount: clickCount)
        return click
    }

    @Test func aClickOpensItsLinkOnce() {
        var click = pressed()
        #expect(click.release { Self.link } == .opens(Self.link))
        #expect(click.release { Self.link } == .notOurs)
    }

    @Test func aReleaseWithNoWithheldPressBelongsToTheProgramAndLooksForNoLink() {
        var click = LinkClick()
        var looked = false
        let release = click.release {
            looked = true
            return Self.link
        }
        #expect(release == .notOurs)
        #expect(!looked)
    }

    @Test(arguments: [nil, "https://example.com/b"])
    func aReleaseOverAnotherLinkOrNoneOpensNothing(_ link: String?) {
        var click = pressed()
        #expect(click.release { link } == .cancelled)
    }

    @Test func movingInsideTheCellKeepsTheClick() {
        var click = pressed()
        click.drag(to: CGPoint(x: 107, y: 115), cell: Self.cell)
        #expect(click.isPressed)
        #expect(click.release { Self.link } == .opens(Self.link))
    }

    @Test(arguments: [CGPoint(x: 108, y: 100), CGPoint(x: 92, y: 100), CGPoint(x: 100, y: 116)])
    func aDragCancelsTheClickEvenWhenItComesBack(_ away: CGPoint) {
        var click = pressed()
        click.drag(to: away, cell: Self.cell)
        click.drag(to: Self.start, cell: Self.cell)
        #expect(click.release { Self.link } == .cancelled)
    }

    @Test func anotherButtonCancelsTheClickAndItsReleaseIsStillWithheld() {
        var click = pressed()
        click.cancel()
        #expect(click.release { Self.link } == .cancelled)
    }

    @Test func cancellingWithNoPressWithholdsNothing() {
        var click = LinkClick()
        click.cancel()
        #expect(click.release { Self.link } == .notOurs)
    }

    @Test func theSecondClickOfADoubleClickOpensNothing() {
        var click = pressed(clickCount: 2)
        #expect(click.release { Self.link } == .cancelled)
    }
}
