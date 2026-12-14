import AppKit

/// The favicons of the sites pages show, one per site, kept for the app's run.
@MainActor
public final class PageFavicons {
    private let side: CGFloat
    private let pixels: Int
    private let fetch: (@Sendable (URL) async -> Data?)?
    // A site looked up and found to have no usable icon holds nil, so it is not fetched again until a reload.
    private var found: [String: NSImage?] = [:]
    private var lookups: [String: Task<Void, Never>] = [:]

    private nonisolated static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        return URLSession(configuration: configuration)
    }()
    private nonisolated static let fetchLimit: TimeInterval = 10
    private nonisolated static let largestIcon = 1 << 20

    /// Favicons drawn `side` points wide at `scale` pixels a point. `fetch` answers a URL's bytes, nil when it has
    /// none.
    public init(
        side: CGFloat, scale: CGFloat = 2, fetch: (@Sendable (URL) async -> Data?)? = nil
    ) {
        self.side = side
        pixels = Int((side * scale).rounded(.up))
        self.fetch = fetch
    }

    /// The name a page's site is kept under, nil for a page that takes no favicon: one showing `source`, a file, or
    /// one not loaded over http. `url` is the page's address on `machine`, the machine its loopback ports are on.
    public nonisolated static func site(of url: URL, showing source: URL?, on machine: String?) -> String? {
        guard source == nil, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
            let host = url.host(percentEncoded: false)?.lowercased()
        else { return nil }
        let origin = "\(scheme)://\(host)" + (url.port.map { ":\($0)" } ?? "")
        guard PageAddress.isLoopback(url), let machine else { return origin }
        return "\(origin) on \(machine)"
    }

    /// The favicon already found for `site`, nil for a site not looked up yet or one with none.
    public func cached(for site: String) -> NSImage? { found[site] ?? nil }

    /// Lets `site` be looked up again when it was found to have no favicon, as a reload does. A favicon already found
    /// is kept.
    public func forgetMiss(for site: String) {
        if case .some(.none) = found[site] { found[site] = nil }
    }

    // `page` is the URL this Mac loads, so a page on another machine fetches through its forward.
    func icon(
        for site: String, at page: URL, isCurrent: @escaping @MainActor () -> Bool = { true },
        resolve: @escaping @MainActor (URL) async -> URL? = { $0 },
        links: @escaping @MainActor () async -> [PageIconLink]
    ) async -> NSImage? {
        if let known = found[site] { return known }
        while let lookup = lookups[site] {
            await lookup.value
            if let known = found[site] { return known }
            guard !Task.isCancelled, isCurrent() else { return nil }
        }
        let lookup = Task { [pixels, fetch, side] in
            defer { lookups[site] = nil }
            let candidates = PageIconLink.candidates(among: await links(), at: page, pixels: pixels)
            let drawn = await Self.firstIcon(among: candidates, pixels: pixels, resolve: resolve, fetch: fetch)
            guard isCurrent() else { return }
            found[site] = .some(drawn.map { NSImage(cgImage: $0, size: NSSize(width: side, height: side)) })
        }
        lookups[site] = lookup
        await lookup.value
        return cached(for: site)
    }

    @concurrent
    private nonisolated static func firstIcon(
        among candidates: [URL], pixels: Int, resolve: @escaping @MainActor (URL) async -> URL?,
        fetch: (@Sendable (URL) async -> Data?)?
    ) async -> CGImage? {
        for url in candidates {
            guard let address = await resolve(url) else { continue }
            let data = if let fetch { await fetch(address) } else { await download(address, resolve: resolve) }
            if let data, let icon = decode(data, pixels: pixels) { return icon }
        }
        return nil
    }

    private final class Redirects: NSObject, URLSessionTaskDelegate {
        let resolve: @MainActor (URL) async -> URL?

        init(resolve: @escaping @MainActor (URL) async -> URL?) { self.resolve = resolve }

        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            Task {
                guard let url = request.url, let scheme = url.scheme?.lowercased(),
                    scheme == "http" || scheme == "https", let destination = await resolve(url)
                else { return completionHandler(nil) }
                var redirected = request
                redirected.url = destination
                completionHandler(redirected)
            }
        }
    }

    private nonisolated static func download(
        _ url: URL, resolve: @escaping @MainActor (URL) async -> URL?
    ) async -> Data? {
        let request = URLRequest(url: url, timeoutInterval: fetchLimit)
        let redirects = Redirects(resolve: resolve)
        guard let (bytes, response) = try? await session.bytes(for: request, delegate: redirects) else { return nil }
        defer { bytes.task.cancel() }
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) { return nil }
        guard response.expectedContentLength <= largestIcon else { return nil }
        var data = Data()
        do {
            for try await byte in bytes {
                guard data.count < largestIcon else { return nil }
                data.append(byte)
            }
        } catch {
            return nil
        }
        return data
    }

    // Draws once into a bitmap, so a chip never decodes on the main thread and bytes that are no image draw nothing.
    nonisolated static func decode(_ data: Data, pixels: Int) -> CGImage? {
        guard let image = NSImage(data: data), image.isValid, image.size.width > 0, image.size.height > 0,
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let bitmap = CGContext(
                data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let box = CGFloat(pixels)
        let fit = min(box / image.size.width, box / image.size.height)
        let drawn = CGSize(width: image.size.width * fit, height: image.size.height * fit)
        var proposed = CGRect(
            x: (box - drawn.width) / 2, y: (box - drawn.height) / 2, width: drawn.width, height: drawn.height)
        let target = proposed
        guard let source = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else { return nil }
        bitmap.interpolationQuality = .high
        bitmap.draw(source, in: target)
        return bitmap.makeImage()
    }
}
