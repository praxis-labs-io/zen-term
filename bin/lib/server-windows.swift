// Prints how many WindowServer windows a process holds, and how many of them it lists on screen.
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2, let pid = Int32(CommandLine.arguments[1]) else {
    FileHandle.standardError.write(Data("usage: server-windows <pid>\n".utf8))
    exit(2)
}
guard let all = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else {
    FileHandle.standardError.write(Data("the window list could not be read\n".utf8))
    exit(1)
}
let held = all.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == pid }
let onScreen = held.filter { ($0[kCGWindowIsOnscreen as String] as? Bool) == true }
print("\(held.count) WindowServer windows, \(onScreen.count) listed on screen")
