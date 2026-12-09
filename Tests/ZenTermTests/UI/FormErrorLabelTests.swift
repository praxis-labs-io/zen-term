import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct FormErrorLabelTests {
    @Test func reshowingTheSameMessage_announcesItOnce() {
        let label = FormErrorLabel()
        label.isOnScreen = { true }
        var announced: [String] = []
        label.onAnnounceForTesting = { announced.append($0) }

        label.show("That name is taken.")
        label.show("That name is taken.")
        #expect(announced == ["That name is taken."], "a refresh that re-shows the same text stays silent")

        label.show("The path can't contain a quote.")
        #expect(announced.count == 2, "new text is announced")

        label.clear()
        label.show("The path can't contain a quote.")
        #expect(announced.count == 3, "text shown again after a clear is announced")
    }

    @Test func aMessageShownBeforeTheLabelIsOnScreen_isNotAnnounced() {
        let label = FormErrorLabel()
        var announced: [String] = []
        label.onAnnounceForTesting = { announced.append($0) }

        label.show("Unknown key: tabz.")

        #expect(announced.isEmpty, "a row built off screen with a diagnostic stays silent")
    }
}
