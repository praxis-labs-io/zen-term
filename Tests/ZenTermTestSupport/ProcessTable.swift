import Darwin

enum ProcessTable {
    static func isRunning(_ pid: pid_t) -> Bool { !running(matching: KERN_PROC_PID, pid).isEmpty }

    static func running(inGroup group: pid_t) -> [pid_t] { running(matching: KERN_PROC_PGRP, group) }

    static func running(inSession session: pid_t) -> [pid_t] { running(matching: KERN_PROC_SESSION, session) }

    private static func running(matching filter: Int32, _ value: pid_t) -> [pid_t] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, filter, value]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        let count = (size + size / 4) / MemoryLayout<kinfo_proc>.stride + 1
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: count)
        var fetched = count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &procs, &fetched, nil, 0) == 0 else { return [] }
        return procs.prefix(fetched / MemoryLayout<kinfo_proc>.stride)
            .filter { $0.kp_proc.p_stat != SZOMB && $0.kp_proc.p_pid > 1 }.map(\.kp_proc.p_pid)
    }
}
