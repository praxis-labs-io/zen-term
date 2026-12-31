import Foundation
import PageKit
import ZenTermCore

extension AddressGlyph {
    var symbol: String {
        switch self {
        case .secure: return "lock.fill"
        case .loopback: return "server.rack"
        }
    }
}

extension AddressLabel {
    static func of(
        _ url: URL?, file: URL?, workspace: URL?,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> AddressLabel {
        if let file { return self.file(file, workspace: workspace, home: home) }
        return url.map { site($0) } ?? AddressLabel()
    }

    static func site(_ url: URL) -> AddressLabel {
        siteLabel(
            address: url.absoluteString, scheme: url.scheme ?? "", host: url.host(percentEncoded: false),
            port: url.port.map(Int64.init))
    }

    private static func file(_ file: URL, workspace: URL?, home: URL) -> AddressLabel {
        let path = file.standardizedFileURL.path
        let spelled = { (folder: URL) in HomeFolder.spelled(folder.standardizedFileURL.path, in: path) }
        return fileLabel(path: path, workspace: workspace.map(spelled), home: spelled(home))
    }

    func fitted(within width: CGFloat, measure: (String) -> CGFloat) -> AddressLabel {
        guard measure(shown()) > width else { return self }
        let shorter = shorter()
        return shorter.first { measure($0.shown()) <= width } ?? shorter.last ?? self
    }
}
