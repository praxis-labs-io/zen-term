import AppKit

func serverWindowCount() -> Int {
    let all = (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]]) ?? []
    return all.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() }.count
}

final class Progress: @unchecked Sendable {
    let lock = NSLock()
    var made = 0
    var callStarted: Date?
}

let target = Int(CommandLine.arguments[1])!
let progress = Progress()
let started = Date()

Thread.detachNewThread {
    while true {
        Thread.sleep(forTimeInterval: 1)
        progress.lock.lock()
        let made = progress.made
        let since = progress.callStarted.map { Date().timeIntervalSince($0) } ?? 0
        progress.lock.unlock()
        if since > 30 {
            print("BLOCKED: window create \(made + 1) has not returned after \(Int(since))s, server windows \(serverWindowCount())")
            fflush(stdout)
            exit(2)
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
print("count serverWindows batchSeconds worstCallMs medianCallMs")
var open: [NSWindow] = []
var calls: [Double] = []
var batchStart = Date()
Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { _ in
    open.forEach { $0.close() }
    open = []
    for _ in 0..<10 {
        progress.lock.lock(); progress.callStarted = Date(); progress.lock.unlock()
        let t0 = Date()
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: -3000, width: 900, height: 600),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        calls.append(Date().timeIntervalSince(t0) * 1000)
        progress.lock.lock(); progress.callStarted = nil; progress.made += 1; progress.lock.unlock()
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        open.append(window)
    }
    if progress.made % 250 == 0 {
        let sorted = calls.sorted()
        print(String(format: "%d %d %.2f %.1f %.1f", progress.made, serverWindowCount(),
            Date().timeIntervalSince(batchStart), sorted.last ?? 0, sorted[sorted.count / 2]))
        fflush(stdout)
        calls = []
        batchStart = Date()
    }
    if progress.made >= target {
        print(String(format: "done in %.1fs", Date().timeIntervalSince(started)))
        exit(0)
    }
}
app.run()
