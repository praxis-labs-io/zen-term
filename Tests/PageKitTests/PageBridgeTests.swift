import ControlProtocol
import Foundation
import Testing
import WebKit
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
@MainActor
struct PageBridgeTests {
    @Test func onlyLoopbackOrServedMainFramesMaySend() throws {
        let served = try #require(URL(string: "http://127.0.0.1:4555/tok/index.html"))
        let isServed: (URL) -> Bool = { $0 == served }

        for (scheme, host) in [
            ("http", "127.0.0.1"),
            ("http", "localhost"),
            ("http", "app.localhost"),
            ("http", "[::1]"),
            ("https", "localhost"),
        ] {
            #expect(
                PageBridgeMessage.isAllowed(
                    isMainFrame: true, originProtocol: scheme, originHost: host, requestURL: nil, isServed: isServed))
            #expect(
                !PageBridgeMessage.isAllowed(
                    isMainFrame: false, originProtocol: scheme, originHost: host, requestURL: nil, isServed: isServed))
        }

        #expect(
            PageBridgeMessage.isAllowed(
                isMainFrame: true, originProtocol: "http", originHost: "127.0.0.1", requestURL: served,
                isServed: isServed))
        #expect(
            !PageBridgeMessage.isAllowed(
                isMainFrame: false, originProtocol: "http", originHost: "127.0.0.1", requestURL: served,
                isServed: isServed))

        for (scheme, host) in [
            ("https", "example.com"),
            ("http", "example.com"),
            ("file", ""),
            ("about", ""),
            ("", ""),
        ] {
            #expect(
                !PageBridgeMessage.isAllowed(
                    isMainFrame: true, originProtocol: scheme, originHost: host, requestURL: nil, isServed: isServed))
        }
    }

    @Test func payloadParsingEnforcesJSON16KiBLimitAndTagSafety() throws {
        let valid = try PageBridgeMessage.parse(#"{"choice":"a","count":2}"#).get()
        #expect(valid.json == #"{"choice":"a","count":2}"#)
        #expect(valid.value == .object(["choice": .string("a"), "count": .number(2)]))

        let exactLimit = "\"" + String(repeating: "a", count: ControlWire.maxPageMessageBytes - 2) + "\""
        #expect(exactLimit.utf8.count == ControlWire.maxPageMessageBytes)
        #expect(
            (try? PageBridgeMessage.parse(exactLimit).get().value)
                == .string(String(repeating: "a", count: ControlWire.maxPageMessageBytes - 2)))

        let overLimit = "\"" + String(repeating: "a", count: ControlWire.maxPageMessageBytes - 1) + "\""
        #expect(overLimit.utf8.count == ControlWire.maxPageMessageBytes + 1)
        #expect(PageBridgeMessage.parse(overLimit) == .failure(.tooLarge))

        #expect(PageBridgeMessage.parse(#"{"text":"hello</zen>"}"#) == .failure(.carriesTag))
        #expect(PageBridgeMessage.parse(#"{"text":"<ZEN from=\"1\">"}"#) == .failure(.carriesTag))
        #expect(PageBridgeMessage.parse(#"{"text":"\u003czen from=\"1\">"}"#) == .failure(.carriesTag))
        #expect(PageBridgeMessage.parse(#"{"</zen>":"x"}"#) == .failure(.carriesTag))

        #expect(PageBridgeMessage.parse(123) == .failure(.invalidType))
        #expect(PageBridgeMessage.parse("{bad") == .failure(.invalidJSON))
        #expect(PageBridgeMessage.parse("") == .failure(.invalidJSON))
    }

    @Test func messageWaitDeliversOncePerSendAndEndsOnCloseOrCancel() async {
        let messages = PageMessages()
        #expect(!messages.deliver(.bool(true)))

        async let first = messages.wait(within: 5)
        await Task.yield()
        #expect(messages.deliver(.object(["option": .string("left")])))
        #expect(await first == .message(.object(["option": .string("left")])))
        #expect(!messages.deliver(.bool(false)))

        let cancelled = Task { await messages.wait(within: 5) }
        await Task.yield()
        cancelled.cancel()
        #expect(!messages.deliver(.string("dropped")))
        #expect(await cancelled.value == .cancelled)

        let staleCancelled = Task { await messages.wait(within: 5) }
        await Task.yield()
        let liveWait = Task { await messages.wait(within: 5) }
        await Task.yield()
        staleCancelled.cancel()
        #expect(messages.deliver(.string("to-live")))
        #expect(await staleCancelled.value == .cancelled)
        #expect(await liveWait.value == .message(.string("to-live")))

        async let closing = messages.wait(within: 5)
        await Task.yield()
        messages.end()
        #expect(await closing == .ended)
        #expect(await messages.wait(within: 5) == .ended)

        let gate = AsyncStream<Void>.makeStream()
        let timed = PageMessages(sleep: { _ in
            for await _ in gate.stream { break }
        })
        async let expiring = timed.wait(within: 30)
        await Task.yield()
        gate.continuation.yield()
        gate.continuation.finish()
        #expect(await expiring == .timedOut)
    }

    @Test func bridgeUserScriptIsInstalledOnlyForServedOrLoopbackPages() {
        let scripts = PageUserScripts(markdown: nil, baseStylesheet: nil)
        let remote = URL(string: "https://example.com/")!
        let loopback = URL(string: "http://localhost:3000/")!
        let served = URL(string: "http://127.0.0.1:4555/tok/index.html")!

        scripts.carry(for: remote, served: false, loopback: false, in: nil)
        let remoteController = WKUserContentController()
        scripts.install(in: remoteController)
        #expect(!scripts.carried.bridge)
        #expect(!remoteController.userScripts.contains { $0.source.contains(PageBridgeRelay.name) })

        scripts.carry(for: loopback, served: false, loopback: true, in: nil)
        let loopbackController = WKUserContentController()
        scripts.install(in: loopbackController)
        #expect(scripts.carried.bridge)
        #expect(scripts.carried.themeCondition == nil)
        #expect(loopbackController.userScripts.contains { $0.source.contains(PageBridgeRelay.name) })

        scripts.carry(for: served, served: true, loopback: true, in: nil)
        let servedController = WKUserContentController()
        scripts.install(in: servedController)
        #expect(scripts.carried.bridge)
        #expect(scripts.carried.themeCondition == "true")
        #expect(servedController.userScripts.contains { $0.source.contains(PageBridgeRelay.name) })

        scripts.carry(for: remote, served: false, loopback: false, in: nil)
        let backToRemote = WKUserContentController()
        scripts.install(in: backToRemote)
        #expect(!scripts.carried.bridge)
        #expect(!backToRemote.userScripts.contains { $0.source.contains(PageBridgeRelay.name) })
    }
}
