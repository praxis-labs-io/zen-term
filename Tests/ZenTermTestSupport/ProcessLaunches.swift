import Foundation

// Reports every Process this test process launches to LeakLedger, from the two methods Foundation launches through.
enum ProcessLaunches {
    static let observe: Void = {
        guard let task = NSClassFromString("NSConcreteTask") else { return }
        typealias Launch = @convention(c) (AnyObject, Selector) -> Void
        typealias Run = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool

        let launch = NSSelectorFromString("launch")
        if let method = class_getInstanceMethod(task, launch) {
            let original = unsafeBitCast(method_getImplementation(method), to: Launch.self)
            let observed: @convention(block) (AnyObject) -> Void = { process in
                original(process, launch)
                record(process)
            }
            method_setImplementation(method, imp_implementationWithBlock(observed))
        }
        let run = NSSelectorFromString("launchAndReturnError:")
        if let method = class_getInstanceMethod(task, run) {
            let original = unsafeBitCast(method_getImplementation(method), to: Run.self)
            let observed: @convention(block) (AnyObject, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool = {
                process, error in
                let launched = original(process, run, error)
                if launched { record(process) }
                return launched
            }
            method_setImplementation(method, imp_implementationWithBlock(observed))
        }
    }()

    private static func record(_ launched: AnyObject) {
        guard let process = launched as? Process, process.processIdentifier > 1 else { return }
        let command = ([process.executableURL?.lastPathComponent ?? ""] + (process.arguments ?? []).prefix(3))
            .joined(separator: " ")
        LeakLedger.shared.record(process: process.processIdentifier, command: command)
    }
}
