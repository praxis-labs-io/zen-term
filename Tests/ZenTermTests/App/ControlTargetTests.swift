import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ControlTargetTests {
    private final class Shown {}

    private struct Terminal {
        let window = Shown()
    }

    @Test func withNoKeyWindow_theFrontmostTerminalIsTheTarget() {
        let first = Terminal()
        let second = Terminal()

        #expect(
            AppDelegate.frontmost(of: [first, second], in: [second.window, first.window], window: \.window)?.window
                === second.window)
        #expect(AppDelegate.frontmost(of: [first, second], in: [Shown](), window: \.window)?.window === first.window)
    }

    @Test func aKeyWindowThatIsNotATerminal_leavesTheFrontmostTerminalAsTheTarget() {
        let first = Terminal()
        let second = Terminal()
        let settings = Shown()

        let target = AppDelegate.controlTarget(
            of: [first, second], key: settings, in: [settings, second.window, first.window], window: \.window)

        #expect(target?.window === second.window)
        #expect(
            AppDelegate.controlTarget(of: [first, second], key: first.window, in: [second.window], window: \.window)?
                .window === first.window)
    }

    @Test func anAppToast_reachesTheFrontmostTerminal_whileANonTerminalWindowIsKey() {
        let first = Terminal()
        let second = Terminal()
        let settings = Shown()
        let toast = ToastContent(variant: .info, title: "Keep Awake Ended", message: "a")
        var shown: [(Shown, String)] = []

        AppDelegate.announce(
            toast, among: [first, second], key: settings, in: [settings, second.window, first.window],
            window: \.window
        ) { shown.append(($0.window, $1.title)) }

        #expect(shown.count == 1)
        #expect(shown.first?.0 === second.window)
        #expect(shown.first?.1 == "Keep Awake Ended")
    }
}
