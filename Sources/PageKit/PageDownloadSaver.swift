import WebKit

// Decides which of a page's loads become downloads, asks the person before saving one the page started, and saves
// each into the page's downloads folder.
@MainActor
final class PageDownloadSaver {
    private(set) var downloads = PageDownloads()
    // The page a download left in place, which stays the page shown until the next commit.
    private(set) var keptPageURL: URL?
    var navigationPolicy = PageDownloadPolicy.confirm
    private let folder: URL
    private var committedURL: URL?
    private var appRequest: (url: URL, policy: PageDownloadPolicy)?
    private var automaticResponse: URL?
    private var requests: [ObjectIdentifier: (url: URL?, policy: PageDownloadPolicy, fromMenu: Bool)] = [:]
    private var confirmations: [ObjectIdentifier: CheckedContinuation<Bool, Never>] = [:]
    private var saving: [(download: WKDownload, id: Int, destination: PageDownloadDestinations.Reservation)] = []
    private var hasEnded = false
    weak var page: PageSurface?

    init(into folder: URL) {
        self.folder = folder
    }

    /// The URLs of the downloads not yet saved, so the folders that serve them stay served.
    var pendingURLs: [URL] { requests.values.compactMap(\.url) }

    func requested(_ url: URL, policy: PageDownloadPolicy) { appRequest = (url, policy) }

    func forgetRequest() { appRequest = nil }

    /// The policy for what `action` loads, and whether the app itself asked for it.
    func policy(
        for action: WKNavigationAction, from sourceFrame: WKFrameInfo?, mainFrame: Bool
    ) -> (policy: PageDownloadPolicy, byApp: Bool) {
        let native = appRequest.flatMap { $0.url == action.request.url ? $0.policy : nil }
        let remainsBlocked = navigationPolicy == .block && action.navigationType == .other
        let policy = PageDownloadPolicy(
            sourceIsMain: (sourceFrame?.isMainFrame ?? (native != nil)) && native != .block
                && (native != nil || !remainsBlocked),
            targetIsMain: mainFrame, requestedByApp: native == .automatic)
        if mainFrame { appRequest = nil }
        return (policy, native != nil)
    }

    func policy(for navigationResponse: WKNavigationResponse) -> WKNavigationResponsePolicy {
        let disposition = (navigationResponse.response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Disposition")
        let attachment = disposition?.lowercased().hasPrefix("attachment") == true
        guard !navigationResponse.canShowMIMEType || attachment else { return .allow }
        guard navigationResponse.isForMainFrame else { return .cancel }
        guard navigationPolicy != .block else {
            navigationPolicy = .confirm
            keepPage()
            return .cancel
        }
        automaticResponse = navigationPolicy == .automatic ? navigationResponse.response.url : nil
        return .download
    }

    func committed(at url: URL?) {
        keptPageURL = nil
        appRequest = nil
        navigationPolicy = .confirm
        automaticResponse = nil
        committedURL = url
    }

    func adopt(_ download: WKDownload, from navigationResponse: WKNavigationResponse) {
        let automatic = automaticResponse != nil && navigationResponse.response.url == automaticResponse
        automaticResponse = nil
        adopt(download, policy: automatic ? .automatic : .confirm)
    }

    func adopt(_ download: WKDownload, policy: PageDownloadPolicy) {
        guard !hasEnded, let page else { return download.cancel(nil) }
        requests[ObjectIdentifier(download)] = (download.originalRequest?.url, policy, false)
        download.delegate = page.navigationEvents
        keepPage()
    }

    // The person chose this download in the page's menu, so nothing asks again.
    func save(_ request: URLRequest, in webView: WKWebView) {
        guard let url = request.url, let tunnel = page?.tunnel, PageAddress.isLoopback(url) else {
            return start(request, in: webView)
        }
        Task { [weak self, weak webView] in
            do {
                var forwarded = request
                forwarded.url = try await tunnel.open(tunnel.remote(url))
                guard let self, let webView, !self.hasEnded else { return }
                self.start(forwarded, in: webView)
            } catch {
                self?.failedToStart(url, reason: error.localizedDescription)
            }
        }
    }

    private func start(_ request: URLRequest, in webView: WKWebView) {
        webView.startDownload(using: request) { [weak self] download in
            guard let self, !self.hasEnded, let page = self.page else { return download.cancel(nil) }
            self.requests[ObjectIdentifier(download)] = (request.url, .automatic, true)
            download.delegate = page.navigationEvents
        }
    }

    private func failedToStart(_ url: URL?, reason: String) {
        guard !hasEnded else { return }
        let name = PageDownloads.fileName(url?.scheme == "data" ? "" : url?.lastPathComponent ?? "")
        if let item = downloads.end(downloads.start(folder.appending(path: name)), failure: reason) { ended(item) }
    }

    func destination(for download: WKDownload, from response: URLResponse, named suggestedFilename: String) async
        -> URL?
    {
        let id = ObjectIdentifier(download)
        guard let request = requests[id], !hasEnded else { return nil }
        if request.fromMenu, let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            _ = release(download)
            failedToStart(request.url, reason: "The site answered with status \(status).")
            return nil
        }
        if request.policy == .confirm {
            let site = response.url?.host() ?? committedURL?.host() ?? "this Mac"
            let confirmed = await confirm(id, name: PageDownloads.fileName(suggestedFilename), from: site)
            guard confirmed, !hasEnded else {
                _ = release(download)
                return nil
            }
        }
        let destinations = PageDownloadDestinations.shared
        switch await destinations.reserve(suggestedFilename, in: folder, downloads: downloads) {
        case .success(let reservation):
            guard !hasEnded else {
                await destinations.release(reservation)
                return nil
            }
            saving.append((download, downloads.start(reservation.file), reservation))
            return reservation.file
        case .failure(let refusal):
            guard !hasEnded else { return nil }
            _ = release(download)
            let id = downloads.start(refusal.file)
            if let item = downloads.end(id, failure: refusal.reason) { ended(item) }
            return nil
        }
    }

    func finished(_ download: WKDownload) {
        guard let (id, destination) = release(download) else { return }
        let origin = download.originalRequest?.url
        Task { [weak self] in
            await PageDownloadDestinations.shared.finish(destination, from: origin)
            guard let self, let item = self.downloads.end(id) else { return }
            self.ended(item)
        }
    }

    func failed(_ download: WKDownload, reason: String) {
        let request = requests[ObjectIdentifier(download)]
        guard let (id, destination) = release(download) else {
            if let request { failedToStart(request.url, reason: reason) }
            return
        }
        Task { await PageDownloadDestinations.shared.release(destination) }
        if let item = downloads.end(id, failure: reason) { ended(item) }
    }

    func end() {
        hasEnded = true
        for (download, _, destination) in saving {
            download.delegate = nil
            download.cancel { _ in
                Task { await PageDownloadDestinations.shared.release(destination) }
            }
        }
        saving.removeAll()
        requests.removeAll()
        for confirmation in confirmations.values { confirmation.resume(returning: false) }
        confirmations.removeAll()
    }

    private func keepPage() {
        keptPageURL = committedURL
        page?.keptForDownload()
    }

    private func ended(_ item: PageDownloads.Item) {
        guard let page else { return }
        page.delegate?.page(page, ended: item)
    }

    private func confirm(_ id: ObjectIdentifier, name: String, from site: String) async -> Bool {
        guard let page, let delegate = page.delegate else { return false }
        return await withCheckedContinuation { answer in
            confirmations[id] = answer
            delegate.page(page, confirmDownload: name, from: site) { [weak self] confirmed in
                self?.confirmations.removeValue(forKey: id)?.resume(returning: confirmed)
            }
        }
    }

    private func release(_ download: WKDownload) -> (Int, PageDownloadDestinations.Reservation)? {
        let id = ObjectIdentifier(download)
        requests.removeValue(forKey: id)
        confirmations.removeValue(forKey: id)?.resume(returning: false)
        page?.keepServedInHistory()
        guard let index = saving.firstIndex(where: { $0.download === download }) else { return nil }
        let record = saving.remove(at: index)
        return (record.id, record.destination)
    }
}
