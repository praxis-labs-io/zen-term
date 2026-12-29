import WebKit

// Draws one element of a page: scrolls it into view when it is out of view, draws it, then puts back every scroller
// that moved.
@MainActor
final class PageElementCapture {
    weak var page: PageSurface?

    private static let prepareSeconds = 5.0
    private static let drawSeconds = 5.0
    private static let finishSeconds = 2.0

    // `nearest` leaves an element already in view where it is, and `center` keeps one it moved clear of a sticky header.
    // Scroll offsets are whole pixels, so an element as tall as the viewport can end a fraction outside it.
    private static let prepares = """
        let element;
        try { element = document.querySelector(selector); } catch { return { refusal: 'invalidSelector' }; }
        if (!element) return { refusal: 'noMatch' };
        const before = [];
        for (let node = element; node; node = node.assignedSlot || node.parentNode || node.host) {
            if (node instanceof Element) before.push([node, node.scrollLeft, node.scrollTop]);
        }
        const offset = [scrollX, scrollY];
        const moved = () => before.filter(([node, left, top]) => node.scrollLeft !== left || node.scrollTop !== top);
        let revealed = [];
        const restore = () => {
            for (const [node, left, top] of revealed) node.scrollTo({ left, top, behavior: 'instant' });
        };
        const box = () => {
            const { x, y, width, height } = element.getBoundingClientRect();
            return [x, y, width, height];
        };
        const reveal = (block) => element.scrollIntoView({ block, inline: 'nearest', behavior: 'instant' });
        reveal('nearest');
        if (moved().length) reveal('center');
        revealed = moved();
        const [x, y, width, height] = box();
        const refuse = (refusal) => {
            restore();
            return { refusal, sizes: [width, height, innerWidth, innerHeight] };
        };
        if (width <= 0 || height <= 0) return refuse('noSize');
        if (width > innerWidth || height > innerHeight) return refuse('tooLarge');
        if (x <= -1 || y <= -1 || x + width >= innerWidth + 1 || y + height >= innerHeight + 1) {
            return refuse('unreachable');
        }
        globalThis.zenElementCapture = { box, restore, offset, before };
        return { box: [x, y, width, height] };
        """

    // Answers null in a document that prepared no capture, as one loaded since does.
    private static let finishes = """
        const capture = globalThis.zenElementCapture;
        delete globalThis.zenElementCapture;
        if (!capture) return null;
        const box = capture.box();
        capture.restore();
        return box;
        """

    func drawn(_ selector: String, beneathCover: Bool) async throws -> (image: CGImage, scale: CGFloat)? {
        guard let page, let webView = page.drawableWebView(beneathCover: beneathCover) else { return nil }
        let box: CGRect
        do {
            box = try await prepare(selector, in: webView, races: page.races)
        } catch let error as PageScriptError {
            _ = try? await finish(in: webView, races: page.races)
            throw error
        }
        let rect = PageElementBox.viewRect(of: box, in: webView.bounds.size)
        let outcome: Result<(image: CGImage, scale: CGFloat)?, any Error>
        do {
            outcome = .success(rect.isEmpty ? nil : try await draw(rect, of: page, beneathCover: beneathCover))
        } catch {
            outcome = .failure(error)
        }
        guard let ended = try await finish(in: webView, races: page.races) else { throw PageScriptError.replaced }
        guard Self.isSame(box, ended) else { throw PageElementError.moved }
        guard !rect.isEmpty else { throw PageElementError.noSize }
        guard let drawn = try outcome.get() else { return nil }
        guard let crop = PageElementBox.crop(of: box, in: rect, scale: drawn.scale),
            let image = drawn.image.cropping(to: crop)
        else { throw PageElementError.noSize }
        return (image, drawn.scale)
    }

    private func draw(
        _ rect: CGRect, of page: PageSurface, beneathCover: Bool
    ) async throws -> (image: CGImage, scale: CGFloat)? {
        let drawn: (image: CGImage, scale: CGFloat)?? = try await page.races.race(
            within: .seconds(Self.drawSeconds)
        ) { complete in
            Task { complete(.success(await page.drawn(rect, beneathCover: beneathCover))) }
        }
        guard let drawn else { throw PageScriptError.timedOut(Self.drawSeconds) }
        return drawn
    }

    private static func isSame(_ box: CGRect, _ other: CGRect) -> Bool {
        abs(box.minX - other.minX) <= 0.5 && abs(box.minY - other.minY) <= 0.5
            && abs(box.width - other.width) <= 0.5 && abs(box.height - other.height) <= 0.5
    }

    private func prepare(_ selector: String, in webView: WKWebView, races: PageScriptRaces) async throws -> CGRect {
        let answer: PageElementAnswer? = try await races.race(within: .seconds(Self.prepareSeconds)) { complete in
            webView.callAsyncJavaScript(
                Self.prepares, arguments: ["selector": selector], in: nil, in: .defaultClient
            ) { complete($0.map(PageElementAnswer.init)) }
        }
        guard let answer else { throw PageScriptError.timedOut(Self.prepareSeconds) }
        return try answer.box()
    }

    // The script runs even past the deadline, once the page answers again, so a slow page is still put back.
    private func finish(in webView: WKWebView, races: PageScriptRaces) async throws -> CGRect? {
        let sides: [Double]? = try await races.race(within: .seconds(Self.finishSeconds)) { complete in
            webView.callAsyncJavaScript(Self.finishes, arguments: [:], in: nil, in: .defaultClient) {
                complete($0.map { $0 as? [Double] ?? [] })
            }
        }
        guard let sides else { throw PageScriptError.timedOut(Self.finishSeconds) }
        return CGRect(sides: sides)
    }
}

private struct PageElementAnswer: Sendable {
    private let refusal: String?
    private let sides: [Double]
    private let sizes: [Double]

    init(_ value: Any?) {
        let answer = value as? [String: Any] ?? [:]
        refusal = answer["refusal"] as? String
        sides = answer["box"] as? [Double] ?? []
        sizes = answer["sizes"] as? [Double] ?? []
    }

    func box() throws -> CGRect {
        switch refusal {
        case "invalidSelector": throw PageElementError.invalidSelector
        case "noMatch": throw PageElementError.noMatch
        case "noSize": throw PageElementError.noSize
        case "tooLarge" where sizes.count == 4:
            throw PageElementError.tooLarge(
                element: CGSize(width: sizes[0], height: sizes[1]), viewport: CGSize(width: sizes[2], height: sizes[3]))
        case "unreachable": throw PageElementError.unreachable
        default:
            guard let box = CGRect(sides: sides) else { throw PageScriptError.threw("The page gave no box.") }
            return box
        }
    }
}

extension CGRect {
    fileprivate init?(sides: [Double]) {
        guard sides.count == 4 else { return nil }
        self.init(x: sides[0], y: sides[1], width: sides[2], height: sides[3])
    }
}
