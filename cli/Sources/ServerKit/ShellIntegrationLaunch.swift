import Foundation
import ZenTermCore

extension ShellIntegrationLaunch {
    #if canImport(Darwin)
        /// The folder of the running program's executable, with links resolved, as libghostty reads it for
        /// `GHOSTTY_BIN_DIR`.
        public static var executableDirectory: String? {
            var size: UInt32 = 0
            _ = _NSGetExecutablePath(nil, &size)
            var raw = [CChar](repeating: 0, count: Int(size))
            guard _NSGetExecutablePath(&raw, &size) == 0, let real = realpath(raw, nil) else { return nil }
            defer { free(real) }
            return (String(cString: real) as NSString).deletingLastPathComponent
        }
    #endif

    /// The variables of `environment`, inherited from a ZenTerm pane, to overwrite so that no colon-separated list in
    /// it, such as `PATH` or a version manager's saved copy of it, names the binaries folder of the ZenTerm that ran
    /// the pane, and `GHOSTTY_BIN_DIR` names `own`. Empty when that folder is `own` or unset.
    public static func environmentWithoutLaunchingApp(
        in environment: [String: String], own: String?
    ) -> [String: String] {
        guard let outer = environment["GHOSTTY_BIN_DIR"], !outer.isEmpty, outer != own else { return [:] }
        var changed = environment.compactMapValues { value in
            let entries = value.split(separator: ":", omittingEmptySubsequences: false)
            let kept = entries.filter { $0 != outer }
            return kept.count == entries.count || kept.isEmpty ? nil : kept.joined(separator: ":")
        }
        changed["GHOSTTY_BIN_DIR"] = own
        return changed
    }
}
