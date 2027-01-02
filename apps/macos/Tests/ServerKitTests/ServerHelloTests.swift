import XCTest

@testable import ServerKit

final class ServerHelloTests: XCTestCase {
    func test_theHelloAsksForQuietLoss_soNoLineLostTextReachesAPane() throws {
        let params = try XCTUnwrap(ServerLink.hello(generation: 1)["params"] as? [String: Any])

        XCTAssertEqual(params["quiet_loss"] as? Bool, true)
        XCTAssertEqual(params["framed"] as? Bool, true)
        XCTAssertEqual(params["generation"] as? UInt32, 1)
    }

    func test_aHelloReplyNamingAnotherGenerationIsRefused() {
        let reply = Data(#"{"jsonrpc":"2.0","id":0,"result":{"generation":2,"framed":true}}"#.utf8)
        XCTAssertThrowsError(try ServerLink.helloResult(reply, generation: 1)) {
            XCTAssertEqual($0 as? ServerError, .unsupportedGeneration(app: 1, server: 2))
        }
    }

    func test_aHelloRefusedForItsGenerationReadsTheServersGenerationFromTheHint() {
        let reply = Data(
            #"{"jsonrpc":"2.0","id":0,"error":{"code":-32000,"message":"protocol generation 2 not supported","data":{"kind":"unsupported_generation","hint":"this core speaks generation 1"}}}"#
                .utf8)
        XCTAssertThrowsError(try ServerLink.helloResult(reply, generation: 2)) {
            XCTAssertEqual($0 as? ServerError, .unsupportedGeneration(app: 2, server: 1))
        }
    }

    func test_aHelloThatStaysInPlainModeIsRefused() {
        let reply = Data(#"{"jsonrpc":"2.0","id":0,"result":{"generation":1,"framed":false}}"#.utf8)
        XCTAssertThrowsError(try ServerLink.helloResult(reply, generation: 1))
    }

    func test_aHelloCarriesTheMachinesFacts_andAnOlderServerSaysNone() throws {
        let hello = try XCTUnwrap(
            JSONSerialization.jsonObject(
                with: Data(
                    #"{"generation":1,"home":"/home/deploy","shell":["/usr/bin/zsh"],"configured_shell":["fish","-i"],"os":"linux","integration":null,"bin":"/A/Contents/MacOS","terminfo":"/home/deploy/.terminfo"}"#
                        .utf8)) as? [String: Any])

        XCTAssertEqual(
            ServerMachineFacts(json: hello),
            ServerMachineFacts(
                home: "/home/deploy", shell: ["/usr/bin/zsh"], integration: nil, bin: "/A/Contents/MacOS",
                configuredShell: ["fish", "-i"], os: "linux", terminfo: "/home/deploy/.terminfo"))
        XCTAssertEqual(
            ServerMachineFacts(json: ["generation": 1]), ServerMachineFacts(home: nil, shell: nil, integration: nil))
    }

    func test_onlyAHelloNamingHeldInputHoldsKeysAcrossAMachineDrop() {
        XCTAssertTrue(ServerConnection.holdsInput(hello: ["features": ["quiet_loss", "held_input"]]))
        XCTAssertFalse(ServerConnection.holdsInput(hello: ["features": ["quiet_loss"]]))
        XCTAssertFalse(ServerConnection.holdsInput(hello: ["generation": 1]))
    }
}
