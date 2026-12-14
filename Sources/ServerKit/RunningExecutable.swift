import Foundation

#if canImport(Darwin)
    import Darwin
#endif

/// The executable a process runs.
public struct RunningExecutable: Equatable, Sendable {
    /// Where the kernel says the executable is, which names a newer file once an install replaced it at the same path.
    /// Nil when the file was deleted or the process cannot be read.
    public let path: String?
    /// The file the process runs, deleted or not; nil when the process cannot be read.
    public let file: FileIdentity?

    init(path: String?, file: FileIdentity?) {
        self.path = path
        self.file = file
    }

    /// The executable of process `pid`.
    public init(of pid: Int32) {
        self.init(path: Self.path(of: pid), file: Self.mappedFile(of: pid))
    }

    /// Where the kernel says process `pid`'s executable is; nil when the file was deleted or the process cannot be read.
    public static func path(of pid: Int32) -> String? {
        #if canImport(Darwin)
            var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
        #else
            guard let path = try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/\(pid)/exe"),
                !path.hasSuffix(" (deleted)")
            else { return nil }
            return path
        #endif
    }

    #if canImport(Darwin)
        // The kernel maps the executable below dyld and every later mapping, so it backs the lowest file-backed region.
        private static func mappedFile(of pid: Int32) -> FileIdentity? {
            let size = Int32(MemoryLayout<proc_regionwithpathinfo>.size)
            var address: UInt64 = 0
            for _ in 0..<64 {
                var region = proc_regionwithpathinfo()
                guard proc_pidinfo(pid, PROC_PIDREGIONPATHINFO, address, &region, size) == size else { return nil }
                let file = region.prp_vip.vip_vi.vi_stat
                if file.vst_ino != 0 {
                    return FileIdentity(device: UInt64(file.vst_dev), inode: file.vst_ino)
                }
                address = region.prp_prinfo.pri_address + region.prp_prinfo.pri_size
            }
            return nil
        }
    #else
        // `stat` follows `/proc/<pid>/exe` to the file the process runs, even once it is deleted.
        private static func mappedFile(of pid: Int32) -> FileIdentity? {
            FileIdentity(path: "/proc/\(pid)/exe")
        }
    #endif
}
