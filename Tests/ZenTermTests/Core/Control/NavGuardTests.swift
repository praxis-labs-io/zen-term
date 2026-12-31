import XCTest
import ZenTermCore

@testable import ZenTerm

final class NavGuardTests: XCTestCase {
    func test_ctrlNavOverVimPane_passesThrough() {
        for action in [KeyAction.command(.navLeft), .command(.navRight), .command(.navUp), .command(.navDown)] {
            XCTAssertTrue(
                NavGuard.shouldPassThrough(
                    chord: KeyChord(control: true, key: "h"), action: action, focusedPaneIsVim: true,
                    toolFloatIsOpen: false),
                "Ctrl-nav over an nvim pane should pass through for \(action)")
        }
    }

    func test_ctrlNavOverNonVimPane_consumed() {
        XCTAssertFalse(
            NavGuard.shouldPassThrough(
                chord: KeyChord(control: true, key: "h"), action: .command(.navLeft), focusedPaneIsVim: false,
                toolFloatIsOpen: false))
    }

    func test_cmdNavOverVimPane_consumed() {
        XCTAssertFalse(
            NavGuard.shouldPassThrough(
                chord: KeyChord(command: true, key: "h"), action: .command(.navLeft), focusedPaneIsVim: true,
                toolFloatIsOpen: false))
    }

    func test_ctrlCmdNav_consumed() {
        XCTAssertFalse(
            NavGuard.shouldPassThrough(
                chord: KeyChord(command: true, control: true, key: "h"), action: .command(.navLeft),
                focusedPaneIsVim: true, toolFloatIsOpen: false))
    }

    func test_ctrlNonNavOverVimPane_consumed() {
        XCTAssertFalse(
            NavGuard.shouldPassThrough(
                chord: KeyChord(control: true, key: "w"), action: .command(.closePane), focusedPaneIsVim: true,
                toolFloatIsOpen: false))
    }

    func test_ctrlNavOverToolFloat_passesThrough() {
        for action in [KeyAction.command(.navLeft), .command(.navRight), .command(.navUp), .command(.navDown)] {
            XCTAssertTrue(
                NavGuard.shouldPassThrough(
                    chord: KeyChord(control: true, key: "h"), action: action, focusedPaneIsVim: false,
                    toolFloatIsOpen: true),
                "Ctrl-nav over an open tool float should pass through for \(action)")
        }
    }

    func test_cmdNavOverToolFloat_consumed() {
        XCTAssertFalse(
            NavGuard.shouldPassThrough(
                chord: KeyChord(command: true, key: "h"), action: .command(.navLeft), focusedPaneIsVim: false,
                toolFloatIsOpen: true))
    }

    func test_ctrlNonNavOverToolFloat_consumed() {
        XCTAssertFalse(
            NavGuard.shouldPassThrough(
                chord: KeyChord(control: true, key: "w"), action: .command(.closePane), focusedPaneIsVim: false,
                toolFloatIsOpen: true))
    }
}

final class KeyInterceptorResolveTests: XCTestCase {
    private func interceptor(guard g: ((KeyChord, KeyAction) -> Bool)? = nil)
        -> KeyInterceptor
    {
        let interceptor = KeyInterceptor()
        interceptor.setKeymap([
            KeyChord(control: true, key: "h"): .command(.navLeft),
            KeyChord(command: true, key: "h"): .command(.navLeft),
        ])
        interceptor.passThroughGuard = g
        return interceptor
    }

    func test_unboundChord_passesThrough() {
        XCTAssertEqual(interceptor().resolve(KeyChord(control: true, key: "x")), .passThrough)
    }

    func test_nilChord_passesThrough() {
        XCTAssertEqual(interceptor().resolve(nil), .passThrough)
    }

    func test_boundChord_noGuard_consumes() {
        XCTAssertEqual(interceptor().resolve(KeyChord(control: true, key: "h")), .consume(.command(.navLeft)))
    }

    func test_guardVeto_passesThrough() {
        let interceptor = interceptor { chord, action in
            NavGuard.shouldPassThrough(
                chord: chord, action: action, focusedPaneIsVim: true, toolFloatIsOpen: false)
        }
        XCTAssertEqual(interceptor.resolve(KeyChord(control: true, key: "h")), .deferToTerminal)
        XCTAssertEqual(interceptor.resolve(KeyChord(command: true, key: "h")), .consume(.command(.navLeft)))
    }
}
