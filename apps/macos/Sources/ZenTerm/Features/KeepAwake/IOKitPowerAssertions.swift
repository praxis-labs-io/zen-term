import AppLog
import Foundation
import IOKit.pwr_mgt

final class IOKitPowerAssertions: PowerAssertions {
    private static let reason = "ZenTerm Keep Awake" as CFString

    private var system: IOPMAssertionID?
    private var display: IOPMAssertionID?
    private let create: @MainActor (String) -> IOPMAssertionID?
    private let drop: (IOPMAssertionID) -> Void

    init(
        create: @escaping @MainActor (String) -> IOPMAssertionID? = { IOKitPowerAssertions.createAssertion($0) },
        drop: @escaping (IOPMAssertionID) -> Void = { IOPMAssertionRelease($0) }
    ) {
        self.create = create
        self.drop = drop
    }

    func hold(keepingDisplayOn: Bool) -> PowerHeld {
        if system == nil { system = create(kIOPMAssertPreventUserIdleSystemSleep) }
        guard system != nil else { return .nothing }
        if keepingDisplayOn, display == nil {
            display = create(kIOPMAssertPreventUserIdleDisplaySleep)
        } else if !keepingDisplayOn {
            drop(&display)
        }
        return display == nil ? .mac : .macAndDisplay
    }

    func release() {
        drop(&system)
        drop(&display)
    }

    isolated deinit { release() }

    private static func createAssertion(_ type: String) -> IOPMAssertionID? {
        var id = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithName(
            type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), reason, &id)
        guard result == kIOReturnSuccess else {
            Log.warning("keep awake: \(type) assertion failed (\(result))", category: .app)
            return nil
        }
        return id
    }

    private func drop(_ id: inout IOPMAssertionID?) {
        guard let held = id else { return }
        drop(held)
        id = nil
    }
}
