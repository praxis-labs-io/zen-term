import Foundation
import Testing
import UIKit

@testable import Companion

@MainActor @Suite struct OpenTerminalTests {
    private let terminal = OpenTerminal(address: "t1")
    private let refuses = { @Sendable (_: StandIn.Request) in
        StandIn.Response(status: 409, body: Data(#"{"message":"This agent has ended."}"#.utf8))
    }

    private func row(text: String = "message", note: String = "") throws -> Row {
        let row = """
            {"address":"t1","kind":"agent","name":"Docs","icon":{"mark":"claude"},"machineName":"air","word":"Working",
            "note":"\(note)","latest":"","offline":false,"endWarning":"","refusal":"",
            "actions":{"key":false,"text":"\(text)","picture":true,"stop":false,"end":true}}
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

    @Test func aMessageThatComesBackAfterItsScreenWasLeftIsKept() async throws {
        let companion = Companion()
        let made = try await MadeUpBridge(refuses)
        let left = companion.terminal("t1")
        left.draft.text = "Try again"
        let sending = Task { await left.send(to: try row(), on: made.bridge) }
        try await until { left.outgoing != nil }
        companion.left(left)
        #expect(try await sending.value == "This agent has ended.")
        #expect(companion.terminal("t1").draft.text == "Try again")
        left.draft.text = ""
        companion.left(left)
        #expect(companion.terminal("t1") !== left)
    }
}
