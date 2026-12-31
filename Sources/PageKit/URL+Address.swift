import Foundation
import ZenTermCore

extension URL {
    /// Whether this is http or https to a loopback host: a page on another machine reaches it through a forward.
    public var isLoopback: Bool {
        isLoopbackPage(scheme: scheme ?? "", host: host(percentEncoded: false) ?? "")
    }

    // WebKit reports a navigation in this form, so the app's own load matches what the delegate sees. URLComponents
    // decodes a host such as %41 only once a web scheme is set, and traps on some others, so the host is read second.
    var webKitForm: URL {
        guard var parts = URLComponents(url: self, resolvingAgainstBaseURL: true),
            let web = webkitForm(address: WebAddress(scheme: scheme ?? "", parts))
        else { return self }
        parts.scheme = web.scheme
        guard let form = webkitForm(address: WebAddress(scheme: web.scheme, parts)) else { return self }
        parts.percentEncodedHost = form.host
        if parts.port != nil { parts.port = form.port.map(Int.init) }
        parts.percentEncodedPath = form.path
        return parts.url ?? self
    }
}

extension WebAddress {
    fileprivate init(scheme: String, _ parts: URLComponents) {
        self.init(
            scheme: scheme, host: parts.percentEncodedHost, port: parts.port.map(Int64.init),
            path: parts.percentEncodedPath)
    }
}
