import Foundation

// In-memory store so tests never race cfprefsd's asynchronous flush or touch disk.
public final class TemporaryDefaults: UserDefaults {
    private let lock = NSLock()
    private var values: [String: Any] = [:]

    override init?(suiteName suitename: String?) { super.init(suiteName: nil) }

    public static func make() throws -> TemporaryDefaults {
        guard let defaults = TemporaryDefaults(suiteName: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return defaults
    }

    public override func object(forKey defaultName: String) -> Any? { lock.withLock { values[defaultName] } }

    public override func set(_ value: Any?, forKey defaultName: String) {
        lock.withLock { values[defaultName] = value }
    }

    public override func removeObject(forKey defaultName: String) {
        lock.withLock { _ = values.removeValue(forKey: defaultName) }
    }

    public override func dictionaryRepresentation() -> [String: Any] { lock.withLock { values } }

    public override func synchronize() -> Bool { true }
}
