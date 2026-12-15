import CryptoKit
import Foundation

enum PageStore {
    static func identifier(machine: String?, agentID: String?) -> UUID? {
        let key: String
        if let agentID {
            let host = machine.map { "remote:\($0)" } ?? "local"
            key = "zen.agent-page-store:\(agentID.utf8.count):\(agentID):\(host)"
        } else if let machine {
            key = "zen.page-store:\(machine)"
        } else {
            return nil
        }
        var bytes = Array(SHA256.hash(data: Data(key.utf8)).prefix(16))
        bytes[6] = bytes[6] & 0x0F | 0x80
        bytes[8] = bytes[8] & 0x3F | 0x80
        return UUID(uuid: bytes.withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) })
    }
}
