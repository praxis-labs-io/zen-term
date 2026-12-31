import Foundation
import PageKit
import ZenTermCore

extension PageFailureCopy {
    nonisolated init(_ failure: PageFailure) {
        self = pageFailureCopy(failure: FailedLoad(failure), platform: .mac)
    }
}

extension FailedLoad {
    nonisolated fileprivate init(_ failure: PageFailure) {
        let address = failure.url.map {
            FailedAddress(
                address: $0.absoluteString, scheme: $0.scheme ?? "", host: $0.host(percentEncoded: false),
                port: $0.port.map(Int64.init), path: $0.path(percentEncoded: false))
        }
        self.init(
            address: address, kind: failure.code.map(PageFailureKind.init), message: failure.message,
            missing: failure.missing.map(PageMissing.init))
    }
}

extension PageFailureKind {
    nonisolated fileprivate init(_ code: URLError.Code) {
        switch code {
        case .cannotFindHost, .dnsLookupFailed: self = .cannotFindHost
        case .cannotConnectToHost: self = .cannotConnect
        case .notConnectedToInternet, .internationalRoamingOff, .dataNotAllowed: self = .offline
        case .timedOut: self = .timedOut
        case .networkConnectionLost: self = .connectionLost
        case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
            .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected,
            .clientCertificateRequired:
            self = .cannotVerify
        case .fileDoesNotExist: self = .noFile
        case .badURL, .unsupportedURL: self = .badAddress
        default: self = .other
        }
    }
}

extension PageMissing {
    nonisolated fileprivate init(_ missing: PageFailure.Missing) {
        switch missing {
        case .file: self = .file
        case .folder: self = .folder
        case .machine(let name): self = .machine(name: name)
        }
    }
}
