import Foundation

extension URL {
    func withPlace(of other: URL) -> URL {
        guard var parts = URLComponents(url: self, resolvingAgainstBaseURL: true),
            let place = URLComponents(url: other, resolvingAgainstBaseURL: true)
        else { return self }
        parts.percentEncodedQuery = place.percentEncodedQuery
        parts.percentEncodedFragment = place.percentEncodedFragment
        return parts.url ?? self
    }
}
