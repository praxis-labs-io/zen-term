import Foundation
import Synchronization
import Testing
import UIKit

@testable import Companion

@MainActor @Suite struct OpenTerminalTests {
    private let terminal = OpenTerminal(address: "t1")
    private let refuses = { @Sendable (_: StandIn.Request) in
        StandIn.Response(status: 409, body: Data(#"{"message":"This agent has ended."}"#.utf8))
    }

    private func row(text: String? = "message", note: String = "", stops: Bool = false) throws -> Row {
        let text = text.map { "\"\($0)\"" } ?? "null"
        let row = """
            {"address":"t1","kind":"agent","name":"Docs","icon":{"mark":"claude"},"machineName":"air","word":"Working",
            "note":"\(note)","latest":"","offline":false,"endWarning":"","refusal":"",
            "actions":{"key":false,"text":\(text),"picture":true,"stop":\(stops),"end":true}}
            """
        return try JSONDecoder().decode(Row.self, from: Data(row.utf8))
    }

    private func picture() async -> Picture? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2), format: format).image { _ in }
        return await Picture(from: image.pngData() ?? Data())
    }

    @Test func aMessageWaitsForThePicturesPickedForIt() async throws {
        let made = try await MadeUpBridge { request in
            .init(body: Data((request.path == "/api/pictures" ? #"{"name":"a.jpg"}"# : #"{"said":"Sent."}"#).utf8))
        }
        let (fetched, photos) = AsyncStream<Void>.makeStream()
        terminal.draft.text = "Look at this"
        let adding = Task {
            await terminal.add([
                {
                    for await _ in fetched { break }
                    return await self.picture()
                }
            ])
        }
        try await until { !terminal.draft.awaited.isEmpty }
        await terminal.send(to: try row(), on: made.bridge)
        #expect(terminal.draft.text == "Look at this")
        #expect(made.program.heard.isEmpty)
        photos.yield()
        await adding.value
        await terminal.send(to: try row(), on: made.bridge)
        let sent = try #require(made.program.heard.last { $0.path == "/api/act" })
        #expect(sent.text.contains("a.jpg"))
    }

    @Test func aPictureStillOnItsWayFollowsAMessageThatCameBack() async throws {
        let made = try await MadeUpBridge(refuses)
        let (fetched, photos) = AsyncStream<Void>.makeStream()
        terminal.draft.text = "First"
        let sending = Task { await terminal.send(to: try row(), on: made.bridge) }
        try await until { terminal.outgoing != nil }
        let adding = Task {
            await terminal.add([
                {
                    for await _ in fetched { break }
                    return await self.picture()
                }
            ])
        }
        #expect(try await sending.value == "This agent has ended.")
        #expect(terminal.draft.text == "First")
        photos.yield()
        await adding.value
        #expect(terminal.draft.pictures.count == 1)
    }

    @Test func aPictureThePhoneCannotReadIsNamedAndOneTakenOutStaysOut() async throws {
        await terminal.add([{ nil }, { await self.picture() }])
        #expect(!terminal.pictureRefusal.isEmpty)
        #expect(terminal.draft.pictures.count == 1)
        await terminal.add([
            {
                self.terminal.draft.awaited = []
                return await self.picture()
            }
        ])
        #expect(terminal.pictureRefusal.isEmpty)
        #expect(terminal.draft.pictures.count == 1)
    }

    @Test func aPictureThatIsSlowHoldsUpNoOtherAndKeepsItsPlace() async throws {
        let (fetched, photos) = AsyncStream<Void>.makeStream()
        let (slow, quick) = (try #require(await picture()), try #require(await picture()))
        let adding = Task {
            await terminal.add([
                {
                    for await _ in fetched { break }
                    return slow
                }, { quick },
            ])
        }
        try await until { terminal.draft.pictures.count == 1 }
        #expect(terminal.draft.pictures.first?.jpeg == quick.jpeg)
        #expect(terminal.draft.awaited.count == 1)
        photos.yield()
        await adding.value
        #expect(terminal.draft.pictures.map(\.preview) == [slow.preview, quick.preview])
    }

    @Test func aPictureOfALaterPickStaysBehindOneThatIsSlow() async throws {
        let (fetched, photos) = AsyncStream<Void>.makeStream()
        let (slow, quick) = (try #require(await picture()), try #require(await picture()))
        let adding = Task {
            await terminal.add([
                {
                    for await _ in fetched { break }
                    return slow
                }
            ])
        }
        try await until { !terminal.draft.awaited.isEmpty }
        await terminal.add([{ quick }])
        photos.yield()
        await adding.value
        #expect(terminal.draft.pictures.map(\.preview) == [slow.preview, quick.preview])
    }

    @Test func stopKeepsItsPlaceWhileAPictureIsOnItsWay() throws {
        let working = try row(stops: true)
        #expect(terminal.job(for: working, isDictating: false) == .stop)
        terminal.draft.expect([UUID()])
        #expect(terminal.job(for: working, isDictating: false) == .stop)
        terminal.draft.text = "Look"
        #expect(terminal.job(for: working, isDictating: false) == .send)
    }

    @Test func aReplyGoesAtTheFirstSendOnceItsPromptWasSeenAndNotToOneThatCameSince() async throws {
        let made = try await MadeUpBridge { _ in .init(body: Data(#"{"said":"Sent."}"#.utf8)) }
        terminal.beganTyping(at: try row(text: "reply", note: "Red or blue?"))
        terminal.draft.text = "Green"
        #expect(try await terminal.send(to: row(text: "reply", note: "Run this?"), on: made.bridge) == nil)
        #expect(terminal.draft.text == "Green")
        #expect(made.program.heard.isEmpty)
        try await terminal.send(to: row(text: "reply", note: "Run this?"), on: made.bridge)
        #expect(terminal.draft.isBlank)
    }

    @Test func aQueuedMessageComesBackWhenNobodySaysWhatBecameOfIt() async throws {
        let made = try await MadeUpBridge { _ in .init(hangsUp: true) }
        let queued = #"{"id":"m","kind":"mine","text":"Use blue","status":"Queued","canTakeBack":true}"#
        terminal.draft.text = "And red"
        await terminal.takeBack(
            try JSONDecoder().decode(Conversation.Item.self, from: Data(queued.utf8)), on: made.bridge)
        #expect(terminal.draft.text == "Use blue\nAnd red")
        #expect(terminal.said.contains("No answer came back"))
    }

    @Test(arguments: [0, 2]) func aMessageTheQueueHasStaysThereAlone(from read: Int) async throws {
        let queued = #"{"id":"m","kind":"mine","text":"Use blue","status":"Queued","canTakeBack":true}"#
        let again = queued.replacingOccurrences(of: #""m""#, with: #""n""#)
        let reads = Mutex(0)
        let made = try await MadeUpBridge { request in
            guard request.path == "/api/read" else { return .init(hangsUp: true) }
            let isBack = reads.withLock { count in
                defer { count += 1 }
                return count >= read
            }
            let conversation = #"{"version":"\#(isBack)","items":[\#(isBack ? again : "")]}"#
            return .init(
                body: Data(
                    #"{"mark":"a","lines":[],"isFitted":false,"needsTerminal":false,"conversation":\#(conversation)}"#
                        .utf8))
        }
        await terminal.takeBack(
            try JSONDecoder().decode(Conversation.Item.self, from: Data(queued.utf8)), on: made.bridge)
        #expect(terminal.conversation?.items?.count == 1)
        #expect(terminal.draft.isBlank)
    }

    @Test func aMessageThatComesBackAfterItsScreenWasLeftIsKept() async throws {
        let companion = Companion()
        let made = try await MadeUpBridge(refuses)
        let left = companion.terminal("t1")
        left.draft.text = "Try again"
        let sending = Task { await left.send(to: try row(), on: made.bridge) }
        try await until { left.outgoing != nil }
        companion.open = []
        #expect(try await sending.value == "This agent has ended.")
        #expect(companion.terminal("t1").draft.text == "Try again")
        left.draft.text = ""
        companion.open = []
        #expect(companion.terminal("t1") !== left)
    }

    @Test func whatIsWrittenAfterAnotherAgentWasOpenOverThisOneIsKept() {
        let companion = Companion()
        companion.open = ["t1"]
        let first = companion.terminal("t1")
        companion.open = ["t1", "t2"]
        companion.open = ["t1"]
        first.draft.text = "Later"
        companion.open = []
        #expect(companion.terminal("t1").draft.text == "Later")
    }

    @Test func everyMessageThatComesBackIsToldOfUnlessItsScreenIsInSight() {
        let companion = Companion()
        for address in ["t1", "t2", "t3"] { companion.terminal(address).draft.text = "Hello" }
        companion.open = ["t3"]
        for address in ["t1", "t2", "t3", "t2"] {
            companion.cameBack(to: companion.terminal(address), named: address, because: "It has ended.")
        }
        #expect(companion.returned.map(\.address) == ["t1", "t2"])
        companion.toldOfReturned()
        #expect(companion.returned.map(\.name) == ["t2"])
    }

    @Test func whatIsWrittenShowsWhereItsAgentTakesNoMessage() async throws {
        let picture = try #require(await picture())
        #expect(!terminal.isStranded(at: nil))
        terminal.draft.pictures = [picture]
        #expect(terminal.isStranded(at: nil))
        #expect(terminal.isStranded(at: try row(text: nil)))
        #expect(!terminal.isStranded(at: try row()))
    }
}
