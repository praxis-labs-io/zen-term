import CoreServices
import Foundation

actor PageDownloadDestinations {
    static let shared = PageDownloadDestinations()

    struct Reservation: Sendable {
        let file: URL
        fileprivate let identity: URL
    }

    struct Refusal: Error {
        let file: URL
        let reason: String
    }

    private var reserved: Set<URL> = []

    func reserve(
        _ suggested: String, in folder: URL, downloads: PageDownloads
    ) -> Result<Reservation, Refusal> {
        let directory = folder.resolvingSymlinksInPath().standardizedFileURL
        let file = downloads.destination(for: suggested, in: folder) { file in
            reserved.contains(directory.appending(component: file.lastPathComponent))
                || FileManager.default.fileExists(atPath: file.path)
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return .failure(Refusal(file: file, reason: error.localizedDescription))
        }
        let identity = directory.appending(component: file.lastPathComponent)
        reserved.insert(identity)
        return .success(Reservation(file: file, identity: identity))
    }

    func release(_ reservation: Reservation) {
        reserved.remove(reservation.identity)
    }

    // Gatekeeper uses Safari's quarantine type to check a downloaded file before it first runs.
    func finish(_ reservation: Reservation, from origin: URL?) {
        var file = reservation.file
        var values = URLResourceValues()
        var properties: [String: Any] = [
            kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload,
            kLSQuarantineAgentNameKey as String: "ZenTerm",
        ]
        if let origin { properties[kLSQuarantineDataURLKey as String] = origin }
        values.quarantineProperties = properties
        try? file.setResourceValues(values)
        release(reservation)
    }
}
