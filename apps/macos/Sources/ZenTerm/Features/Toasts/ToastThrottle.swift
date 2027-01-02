import Foundation
import ZenTermCore

struct ToastThrottle<Key: Equatable> {
    private var last: (key: Key, at: Date)?

    mutating func allows(_ key: Key, at now: Date = Date()) -> Bool {
        if let last, noticeRepeats(same: last.key == key, seconds: now.timeIntervalSince(last.at)) { return false }
        last = (key, now)
        return true
    }
}

extension ToastThrottle where Key == Bool {
    mutating func allows(at now: Date = Date()) -> Bool { allows(true, at: now) }
}
