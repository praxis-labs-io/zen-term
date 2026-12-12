import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct QuitOriginTests {
    private static func cmdQ(postedBy pid: Int64) throws -> NSEvent {
        let key = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 12, keyDown: true))
        key.flags = .maskCommand
        key.setIntegerValueField(.eventSourceUnixProcessID, value: pid)
        return try #require(NSEvent(cgEvent: key))
    }

    private static func click(postedBy pid: Int64) throws -> NSEvent {
        let click = try #require(
            CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: .zero, mouseButton: .left))
        click.setIntegerValueField(.eventSourceUnixProcessID, value: pid)
        return try #require(NSEvent(cgEvent: click))
    }

    @Test func aHardwareKeyOrClick_isAPersons() throws {
        #expect(QuitOrigin(of: try Self.cmdQ(postedBy: QuitOrigin.hardwareSourcePID)) == .person)
        #expect(QuitOrigin(of: try Self.click(postedBy: QuitOrigin.hardwareSourcePID)) == .person)
    }

    @Test func aPostedKeyOrClick_isCodes() throws {
        let own = Int64(getpid())
        #expect(QuitOrigin(of: try Self.cmdQ(postedBy: own)) == .code, "the app's own posted Cmd-Q")
        #expect(QuitOrigin(of: try Self.cmdQ(postedBy: 4242)) == .code, "System Events' Cmd-Q, as zt-drive posts it")
        #expect(QuitOrigin(of: try Self.click(postedBy: 4242)) == .code)
    }

    @Test func noEvent_isCodes() {
        #expect(QuitOrigin(of: nil as NSEvent?) == .code, "NSApp.terminate(nil) and performActionForItem")
    }

    @Test func aQuitAppleEvent_isAPersonsOnlyFromTheDock() {
        let named: (pid_t) -> String? = {
            [1: QuitOrigin.dockBundleIdentifier, 2: "com.apple.ScriptEditor.id.osascript"][$0]
        }

        #expect(QuitOrigin(quitSentBy: 1, bundleIdentifierOf: named) == .person)
        #expect(QuitOrigin(quitSentBy: 2, bundleIdentifierOf: named) == .code, "osascript")
        #expect(QuitOrigin(quitSentBy: 3, bundleIdentifierOf: named) == .code, "a sender that has exited")
        #expect(QuitOrigin(quitSentBy: nil, bundleIdentifierOf: named) == .code, "no sender")
    }

    @Test func noAppleEvent_orAnotherOne_isCodes() {
        let reopen = NSAppleEventDescriptor(
            eventClass: kCoreEventClass, eventID: kAEReopenApplication, targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))

        #expect(QuitOrigin(of: nil as NSAppleEventDescriptor?) == .code, "NSApp.terminate(nil) from code")
        #expect(QuitOrigin(of: reopen) == .code)
    }
}
