import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct LastWindowCloseTests {
    private final class Window {}

    private func keepsWork(
        closing window: Window, open: [Window], isQuitting: Bool = false, owns: Bool = true, recording: Bool = true
    ) -> Bool {
        LastWindowClose.keepsWork(
            closing: window, open: open, isQuitting: isQuitting, ownsServerTerminals: owns,
            isRecordingLayout: recording)
    }

    @Test func theLastWindowsCloseKeepsItsWork() {
        let only = Window()
        #expect(keepsWork(closing: only, open: [only]))
    }

    @Test func aWindowClosedWhileAnotherIsOpen_endsItsWork() {
        let closing = Window()
        let other = Window()
        #expect(!keepsWork(closing: closing, open: [closing, other]))
        #expect(!keepsWork(closing: closing, open: [other, closing]))
    }

    @Test func aWindowThatIsNotTheOneOpen_endsItsWork() {
        #expect(!keepsWork(closing: Window(), open: [Window()]))
    }

    @Test func theLastWindowEndsItsWork_whenQuittingOrNothingCanBringItBack() {
        let only = Window()
        #expect(!keepsWork(closing: only, open: [only], isQuitting: true))
        #expect(!keepsWork(closing: only, open: [only], owns: false))
        #expect(!keepsWork(closing: only, open: [only], recording: false))
    }
}
