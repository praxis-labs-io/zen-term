import Darwin

/// The executable a process runs.
public struct RunningExecutable: Equatable, Sendable {
    /// Where macOS says the executable is, which names a newer file once an install replaced it at the same path.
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
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let path = proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
        self.init(path: path, file: Self.mappedFile(of: pid))
    }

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
}
