import WebKit

// The scripts an agent's reads run in a page, each raced against its deadline.
@MainActor
struct PageScriptReads {
    // A page a script holds in a loop never answers, so its title falls back to the one WebKit last reported.
    static let titleWait = Duration.seconds(2)

    let webView: WKWebView
    let races: PageScriptRaces
    let tunnel: PageTunnel?

    // Runs in the client world, so a page that patches the DOM's prototypes cannot change the list.
    private static let collectsLinks = """
        const loads = ['http:', 'https:', 'file:'];
        const links = [];
        for (const link of document.links) {
            if (!link.checkVisibility({ visibilityProperty: true })) continue;
            let url;
            try { url = new URL(link.href); } catch { continue; }
            if (!loads.includes(url.protocol)) continue;
            const image = link.querySelector('img[alt]');
            const text = (link.innerText || '').trim()
                || link.getAttribute('aria-label') || link.title || (image ? image.alt : '') || '';
            links.push({ text: text.replace(/\\s+/g, ' ').trim(), url: url.href });
        }
        return links;
        """

    private static let collectsIconLinks = """
        return Array.from(document.querySelectorAll('link[rel][href]'), (link) => ({
            rel: link.getAttribute('rel'),
            url: link.href,
            sizes: link.getAttribute('sizes') || '',
            type: link.getAttribute('type') || '',
        }));
        """

    // The scrolling element is the root in standards mode and the body in quirks mode; each reads the viewport's width.
    private static let measuresWidths = """
        const scroller = document.scrollingElement || document.documentElement;
        return [scroller.scrollWidth, scroller.clientWidth];
        """

    // Read in one script, since a resize can reach a page's sizes one at a time.
    private static let measuresInnerSize = "return [innerWidth, innerHeight];"

    // An element capture in flight has scrolled the page, and keeps the offset it will put back.
    private static let readsScrollOffset = "return globalThis.zenElementCapture?.offset ?? [scrollX, scrollY];"

    private static let showsText = """
        const body = document.body;
        if (!body || !document.documentElement.checkVisibility()) return false;
        if (!body.checkVisibility() && getComputedStyle(body).display !== 'contents') return false;
        return body.innerText.includes(target);
        """

    // Follows the script's function, so a value that JSON cannot encode throws rather than answering null.
    private static let returnsJSON = """
        if (value === undefined) return 'null';
        let json;
        try { json = JSON.stringify(value); } catch (error) { return { unencodable: String(error.message) }; }
        if (json === undefined) return { unencodable: `it is a ${typeof value}.` };
        return json;
        """

    func title() async -> String? {
        try? await races.race(within: Self.titleWait) { complete in
            webView.evaluateJavaScript("document.title", in: nil, in: .page) {
                complete($0.map { $0 as? String ?? "" })
            }
        }
    }

    // False only at the deadline: a load that replaced the document ended its drawing.
    func diagramsDrawn(within limit: Duration) async -> Bool {
        do {
            return try await races.race(within: limit) { complete in
                webView.callAsyncJavaScript(
                    PageMarkdown.awaitsDiagrams, arguments: [:], in: nil, in: PageMarkdown.world
                ) {
                    complete($0.map { _ in true })
                }
            } ?? false
        } catch {
            return true
        }
    }

    func text(within seconds: Double) async throws -> String {
        let value: String? = try await races.race(within: .seconds(seconds)) { complete in
            webView.evaluateJavaScript("document.body ? document.body.innerText : ''", in: nil, in: .page) {
                complete($0.map { $0 as? String ?? "" })
            }
        }
        guard let value else { throw PageScriptError.timedOut(seconds) }
        return value
    }

    func evaluate(_ script: String, within seconds: Double) async throws -> String {
        let body = "const value = await (async () => {\n\(script)\n})();\n" + Self.returnsJSON
        do {
            let answer: PageEvalAnswer? = try await races.race(within: .seconds(seconds)) { complete in
                webView.callAsyncJavaScript(body, arguments: [:], in: nil, in: .page) {
                    complete($0.map(PageEvalAnswer.init))
                }
            }
            switch answer {
            case nil: throw PageScriptError.timedOut(seconds)
            case .json(let json): return json
            case .unencodable(let reason): throw PageScriptError.unencodable(reason)
            }
        } catch let error as PageScriptError {
            throw error
        } catch {
            let error = error as NSError
            throw PageScriptError.threw(
                error.userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription)
        }
    }

    func links(within seconds: Double) async throws -> [PageLink] {
        let found: [[String: String]]? = try await races.race(within: .seconds(seconds)) { complete in
            webView.callAsyncJavaScript(
                Self.collectsLinks, arguments: [:], in: nil, in: .defaultClient
            ) {
                complete($0.map { $0 as? [[String: String]] ?? [] })
            }
        }
        guard let found else { throw PageScriptError.timedOut(seconds) }
        return found.compactMap { link in
            guard let text = link["text"], let url = link["url"] else { return nil }
            let remote = URL(string: url).flatMap { local in tunnel?.remote(local).absoluteString } ?? url
            return PageLink(text: text, url: remote)
        }
    }

    func sidewaysOverflow(within seconds: Double) async throws -> PageOverflow? {
        let measured: [Int]? = try await races.race(within: .seconds(seconds)) { complete in
            webView.callAsyncJavaScript(
                Self.measuresWidths, arguments: [:], in: nil, in: .defaultClient
            ) {
                complete($0.map { $0 as? [Int] ?? [] })
            }
        }
        guard let measured else { throw PageScriptError.timedOut(seconds) }
        guard measured.count == 2, measured[0] > measured[1] else { return nil }
        return PageOverflow(documentWidth: measured[0], viewportWidth: measured[1])
    }

    func innerSize(within limit: Duration) async throws -> CGSize? {
        let sides: [Double]? = try await races.race(within: limit) { complete in
            webView.callAsyncJavaScript(Self.measuresInnerSize, arguments: [:], in: nil, in: .defaultClient) {
                complete($0.map { $0 as? [Double] ?? [] })
            }
        }
        guard let sides, sides.count == 2 else { return nil }
        return CGSize(width: sides[0], height: sides[1])
    }

    func waitForText(
        _ text: String, within seconds: Double, isNavigating: () -> Bool, hasFailed: () -> Bool,
        pause: (Duration) async throws -> Void
    ) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < deadline, !Task.isCancelled, !hasFailed() {
            if !isNavigating(), !webView.isLoading {
                do {
                    let shown = try await shows(text, within: ContinuousClock.now.duration(to: deadline))
                    if shown != false { return shown == true && !hasFailed() }
                } catch PageScriptError.replaced {
                    continue
                } catch {
                    guard isNavigating() || webView.isLoading else { return false }
                }
            }
            let wait = min(.milliseconds(100), ContinuousClock.now.duration(to: deadline))
            guard wait > .zero else { return false }
            do { try await pause(wait) } catch { return false }
        }
        return false
    }

    private func shows(_ text: String, within limit: Duration) async throws -> Bool? {
        try await races.race(within: limit) { complete in
            webView.callAsyncJavaScript(
                Self.showsText, arguments: ["target": text], in: nil, in: .defaultClient
            ) {
                complete($0.map { $0 as? Bool == true })
            }
        }
    }

    func iconLinks() async -> [PageIconLink] {
        let found: [[String: String]]? = try? await races.race(within: Self.titleWait) { complete in
            webView.callAsyncJavaScript(Self.collectsIconLinks, arguments: [:], in: nil, in: .defaultClient) {
                complete($0.map { $0 as? [[String: String]] ?? [] })
            }
        }
        return (found ?? []).compactMap { link in
            guard let rel = link["rel"], let url = link["url"].flatMap(URL.init(string:)) else { return nil }
            return PageIconLink(rel: rel, url: url, sizes: link["sizes"] ?? "", type: link["type"] ?? "")
        }
    }

    func scrollOffset() async throws -> CGPoint? {
        let coordinates =
            try await races.race(within: .milliseconds(250)) { complete in
                webView.callAsyncJavaScript(
                    Self.readsScrollOffset, arguments: [:], in: nil, in: .defaultClient
                ) {
                    complete($0.map { $0 as? [Double] ?? [] })
                }
            } ?? []
        return coordinates.count == 2 ? CGPoint(x: coordinates[0], y: coordinates[1]) : nil
    }
}

private enum PageEvalAnswer: Sendable {
    case json(String)
    case unencodable(String)

    init(_ result: Any?) {
        if let reason = (result as? [String: Any])?["unencodable"] as? String {
            self = .unencodable(reason)
        } else {
            self = .json(result as? String ?? "null")
        }
    }
}
