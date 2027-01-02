import Foundation
import ZenTermCore

enum SupportLinks {
    /// Encodes "+" as %2B: GitHub form-decodes the query, where a bare "+" is a space.
    static func newIssueURL(title: String, body: String) -> URL {
        var components = URLComponents(string: newIssueAddress()) ?? URLComponents()
        components.queryItems = [
            URLQueryItem(name: "title", value: title),
            URLQueryItem(name: "body", value: body),
        ]
        components.percentEncodedQuery = components.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
        return components.url ?? URL(fileURLWithPath: "/")
    }
}
