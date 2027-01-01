import WebKit

// Takes WebKit's navigation, download and window requests for a page, so the page's public type carries no WebKit
// delegate conformance.
@MainActor
final class PageNavigationEvents: NSObject {
    weak var page: PageSurface?
}

extension PageNavigationEvents: WKNavigationDelegate {
    // WebKit can pass a nil source frame or request despite nonnull, and bridging that nil to URLRequest traps.
    private static func sourceFrame(of navigationAction: WKNavigationAction) -> WKFrameInfo? {
        navigationAction.value(forKey: "sourceFrame") as? WKFrameInfo
    }

    private static func sourceURL(of navigationAction: WKNavigationAction) -> URL? {
        navigationAction.value(forKeyPath: "sourceFrame.request.URL") as? URL
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard let page else { return .cancel }
        let mainFrame = navigationAction.targetFrame?.isMainFrame != false
        let url = navigationAction.request.url
        if mainFrame, navigationAction.navigationType == .backForward, let url,
            page.servedHistory.redirect(url, in: webView)
        {
            return .cancel
        }
        let sourceFrame = Self.sourceFrame(of: navigationAction)
        let (policy, byApp) = page.downloadSaver.policy(for: navigationAction, from: sourceFrame, mainFrame: mainFrame)
        if navigationAction.shouldPerformDownload { return policy == .block ? .cancel : .download }
        if mainFrame {
            page.downloadSaver.navigationPolicy = policy
            page.carryScripts(for: url)
        }
        guard let tunnel = page.tunnel, mainFrame, let url, url.isLoopback, !byApp else { return .allow }
        let source = Self.sourceURL(of: navigationAction) ?? (sourceFrame?.isMainFrame == true ? webView.url : nil)
        let defaultPort = url.scheme == "https" ? 443 : 80
        let sameOrigin =
            source?.scheme == url.scheme && source?.host() == url.host()
            && (source?.port ?? defaultPort) == (url.port ?? defaultPort)
        if tunnel.carries(url),
            sameOrigin || navigationAction.navigationType == .backForward || navigationAction.navigationType == .reload
        {
            return .allow
        }
        page.sessionRestore.hold(nil)
        page.clearFailure()
        page.pendingURL = url
        page.isNavigating = true
        page.start(navigationAction.request, in: webView, downloadPolicy: policy)
        return .cancel
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse
    ) async -> WKNavigationResponsePolicy {
        guard let page else { return .cancel }
        if navigationResponse.isForMainFrame {
            page.records.received(navigationResponse.response)
            page.carryScripts(for: navigationResponse.response.url)
        }
        let policy = page.downloadSaver.policy(for: navigationResponse)
        if navigationResponse.isForMainFrame, policy == .allow {
            await page.reloadScroll.responded(in: webView, races: page.races)
        }
        return policy
    }

    func webView(
        _ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload
    ) {
        guard let page else { return download.cancel(nil) }
        page.downloadSaver.adopt(download, policy: .confirm)
    }

    func webView(
        _ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload
    ) {
        guard let page else { return download.cancel(nil) }
        page.downloadSaver.adopt(download, from: navigationResponse)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation?) {
        guard let page, !page.tunnelLoads.isOpening else { return }
        if page.isNavigating, let navigation, let awaited = page.awaited, navigation !== awaited { return }
        page.contextMenu.forgetChoice()
        page.reloadScroll.committed(navigation, in: webView)
        page.downloadSaver.committed(at: webView.url)
        page.clearFailure()
        page.cover.committed()
        page.races.endAll()
        page.records.committed(in: webView)
        page.servedHistory.committed(navigation, in: webView)
        page.showMissingServedFile()
        page.keepServedInHistory()
        page.userScripts.reapply(in: webView)
        if page.faviconFinder.show(page.faviconFinder.cached(for: page.faviconSite)) {
            page.delegate?.pageDidChange(page)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        guard let page, !page.servedFolderSet.isServing, !page.tunnelLoads.isOpening,
            !page.servedHistory.replaced(navigation)
        else { return }
        if page.isNavigating, let navigation, let awaited = page.awaited, navigation !== awaited { return }
        page.reloadScroll.finished(navigation, in: webView)
        page.failure = page.missingServedFile
        if page.cover.view != nil, webView.window?.isVisible == true {
            page.cover.holdFinish { [weak page] in page?.uncover() }
        } else {
            page.uncover()
            page.delegate?.pageDidFinishLoad(page)
        }
        page.faviconFinder.find(shownAt: webView.url) { [weak page] in await page?.reads.iconLinks() ?? [] }
        page.delegate?.pageDidChange(page)
        page.resumeWaiters()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: Error) {
        guard let page else { return }
        page.failed(error, in: navigation, beforeCommit: false)
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: Error
    ) {
        guard let page else { return }
        page.failed(error, in: navigation)
    }
}

extension PageNavigationEvents: WKDownloadDelegate {
    func download(
        _ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String
    ) async -> URL? {
        guard let page else { return nil }
        return await page.downloadSaver.destination(for: download, from: response, named: suggestedFilename)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let page else { return }
        page.downloadSaver.finished(download)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let page else { return }
        page.downloadSaver.failed(download, reason: error.localizedDescription)
    }
}

extension PageNavigationEvents: WKUIDelegate {
    // A link that asks for a new window loads here, since a page has no windows of its own.
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let page, !page.contextMenu.take(navigationAction, in: webView) else { return nil }
        if navigationAction.targetFrame == nil {
            let policy: PageDownloadPolicy = navigationAction.sourceFrame.isMainFrame ? .confirm : .block
            page.loadRequest(navigationAction.request, in: webView, downloadPolicy: policy)
        }
        return nil
    }
}
