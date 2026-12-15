import WebKit

extension PageSurface: WKNavigationDelegate {
    // WebKit can pass a nil source frame or request despite nonnull, and bridging that nil to URLRequest traps.
    private static func sourceFrame(of navigationAction: WKNavigationAction) -> WKFrameInfo? {
        navigationAction.value(forKey: "sourceFrame") as? WKFrameInfo
    }

    private static func sourceURL(of navigationAction: WKNavigationAction) -> URL? {
        navigationAction.value(forKeyPath: "sourceFrame.request.URL") as? URL
    }

    public func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        let mainFrame = navigationAction.targetFrame?.isMainFrame != false
        let url = navigationAction.request.url
        let sourceFrame = Self.sourceFrame(of: navigationAction)
        let (policy, byApp) = downloadSaver.policy(for: navigationAction, from: sourceFrame, mainFrame: mainFrame)
        if navigationAction.shouldPerformDownload { return policy == .block ? .cancel : .download }
        if mainFrame {
            downloadSaver.navigationPolicy = policy
            userScripts.carry(for: url, in: made)
        }
        guard let tunnel, mainFrame, let url, PageAddress.isLoopback(url), !byApp else { return .allow }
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
        sessionRestore.hold(nil)
        clearFailure()
        pendingURL = url
        isNavigating = true
        start(navigationAction.request, in: webView, downloadPolicy: policy)
        return .cancel
    }

    public func webView(
        _ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse
    ) async -> WKNavigationResponsePolicy {
        if navigationResponse.isForMainFrame {
            records.received(navigationResponse.response)
            userScripts.carry(for: navigationResponse.response.url, in: made)
        }
        return downloadSaver.policy(for: navigationResponse)
    }

    public func webView(
        _ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload
    ) {
        downloadSaver.adopt(download, policy: .confirm)
    }

    public func webView(
        _ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload
    ) {
        downloadSaver.adopt(download, from: navigationResponse)
    }

    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation?) {
        guard !tunnelLoads.isOpening else { return }
        if isNavigating, let navigation, let awaited, navigation !== awaited { return }
        folderReload.committed(navigation, in: webView)
        downloadSaver.committed(at: webView.url)
        clearFailure()
        cover.committed()
        races.endAll()
        records.committed(in: webView)
        keepServedInHistory()
        if faviconFinder.show(faviconFinder.cached(for: faviconSite)) { delegate?.pageDidChange(self) }
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        guard !servedFolderSet.isServing, !tunnelLoads.isOpening else { return }
        if isNavigating, let navigation, let awaited, navigation !== awaited { return }
        folderReload.finished(navigation, in: webView)
        failure = nil
        if cover.view != nil, webView.window?.isVisible == true {
            cover.holdFinish { [weak self] in self?.uncover() }
        } else {
            uncover()
            delegate?.pageDidFinishLoad(self)
        }
        faviconFinder.find(shownAt: webView.url) { [weak self] in await self?.reads.iconLinks() ?? [] }
        delegate?.pageDidChange(self)
        resumeWaiters()
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: Error) {
        failed(error, in: navigation, beforeCommit: false)
    }

    public func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: Error
    ) {
        failed(error, in: navigation)
    }
}

extension PageSurface: WKDownloadDelegate {
    public func download(
        _ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String
    ) async -> URL? {
        await downloadSaver.destination(for: download, from: response, named: suggestedFilename)
    }

    public func downloadDidFinish(_ download: WKDownload) {
        downloadSaver.finished(download)
    }

    public func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloadSaver.failed(download, reason: error.localizedDescription)
    }
}

extension PageSurface: WKUIDelegate {
    // A link that asks for a new window loads here, since a web pane has no windows of its own.
    public func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            let policy: PageDownloadPolicy = navigationAction.sourceFrame.isMainFrame ? .confirm : .block
            loadRequest(navigationAction.request, in: webView, downloadPolicy: policy)
        }
        return nil
    }
}
