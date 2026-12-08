import Foundation
import os.activity

// An os_activity id rides the voucher libdispatch copies with each block, so it names a test across a GCD hop.
struct TestActivity {
    private static let none = unsafeBitCast(
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_os_activity_none"), to: os_activity_t.self)
    private static let current = unsafeBitCast(
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_os_activity_current"), to: os_activity_t.self)

    static var currentID: os_activity_id_t { os_activity_get_identifier(current, nil) }

    private let activity = _os_activity_create(
        UnsafeMutableRawPointer(mutating: #dsohandle), "test", TestActivity.none, OS_ACTIVITY_FLAG_DETACHED)

    var id: os_activity_id_t { os_activity_get_identifier(activity, nil) }

    func run<Result>(_ body: () -> Result) -> Result {
        var result: Result?
        os_activity_apply(activity) { result = body() }
        guard let result else { return body() }
        return result
    }
}
