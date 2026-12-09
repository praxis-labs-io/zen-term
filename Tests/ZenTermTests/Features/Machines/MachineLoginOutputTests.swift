import XCTest

@testable import ZenTerm

final class MachineLoginOutputTests: XCTestCase {
    func test_theDetailIsSSHsLatestLine_pastWhatTheScreenAlreadySays() {
        let lines = [
            "Confirm user presence for key ED25519 SHA256:x", "Permission denied, please try again.",
            "Warning: Permanently added 'devbox' (ED25519) to the list of known hosts.",
        ]

        XCTAssertEqual(MachineLoginOutput.detail(of: lines), "Confirm user presence for key ED25519 SHA256:x")
        XCTAssertNil(MachineLoginOutput.detail(of: ["Permission denied, please try again."]))
        XCTAssertNil(MachineLoginOutput.detail(of: []))
    }

    func test_sshsDenial_isFoundAmongItsLines() {
        XCTAssertTrue(MachineLoginOutput.saysDenied(["x", "Permission denied, please try again."]))
        XCTAssertFalse(MachineLoginOutput.saysDenied(["Permission denied (publickey)."]))
    }
}
