import Foundation
import PageKit

// One page a web pane showed: the file or URL it loads from again, and the id of the machine it loads through, nil
// for this Mac.
nonisolated struct RecentPage: Codable, Equatable, Identifiable, Sendable {
    let address: URL
    let machine: String?
    let title: String
    let contentType: String?

    var id: String { Self.id(of: address, on: machine) }
    var file: URL? { address.isFileURL ? address : nil }

    static func id(of address: URL, on machine: String?) -> String {
        "\(machine ?? "")\n\(address.absoluteString)"
    }

    // Nil for a page with no address a later launch can load.
    init?(url: URL, file: URL? = nil, title: String, contentType: String? = nil, machine: String? = nil) {
        let address = (file ?? url).absoluteURL
        guard let scheme = address.scheme?.lowercased(), ["http", "https", "file"].contains(scheme),
            !Self.isServedFolder(address)
        else { return nil }
        self.address = address
        self.machine = machine
        self.title = title
        self.contentType = contentType
    }

    @MainActor
    init?(showing page: PageSurface) {
        guard !page.isLoading, page.failure == nil, let shown = page.history.first(where: { $0.offset == 0 })
        else { return nil }
        self.init(
            url: shown.url, file: shown.file, title: page.title, contentType: shown.contentType,
            machine: page.tunnel?.machine)
    }

    // ZenTerm Server serves a folder under a random 32 digit hex token, which ends with that server run.
    private static func isServedFolder(_ url: URL) -> Bool {
        guard url.host() == "127.0.0.1", let token = url.pathComponents.dropFirst().first else { return false }
        return token.count == 32 && token.allSatisfy { $0.isASCII && $0.isHexDigit }
    }
}
