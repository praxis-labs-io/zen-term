import Foundation
import Security

/// The bridge in the keychain, since its token gives a shell on the Mac. It never leaves this device.
enum KeptBridge {
    private static var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "bridge", kSecAttrAccount: "companion"]
    }

    static func read() -> Bridge? {
        var found: CFTypeRef?
        let query = item.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(Bridge.self, from: data)
    }

    static func write(_ bridge: Bridge?) {
        guard bridge != read() else { return }
        SecItemDelete(item as CFDictionary)
        guard let bridge, let data = try? JSONEncoder().encode(bridge) else { return }
        let kept: [CFString: Any] = [
            kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        SecItemAdd(item.merging(kept) { $1 } as CFDictionary, nil)
    }
}
