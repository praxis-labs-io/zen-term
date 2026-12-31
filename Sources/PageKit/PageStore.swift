import CryptoKit
import Foundation
import ZenTermCore

enum PageStore {
    static func identifier(machine: String?, agentID: String?) -> UUID? {
        guard let key = pageStoreKey(machine: machine, agentId: agentID) else { return nil }
        var bytes = Array(SHA256.hash(data: Data(key.utf8)).prefix(16))
        bytes[6] = bytes[6] & 0x0F | 0x80
        bytes[8] = bytes[8] & 0x3F | 0x80
        return UUID(uuid: bytes.withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) })
    }
}
