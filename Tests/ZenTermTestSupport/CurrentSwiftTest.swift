import Foundation
import Testing

/// The running Swift Testing test's file and name, which `LiveTestRecorder.m` reads to say which test started a process.
@_cdecl("zen_current_swift_test")
public func currentSwiftTest() -> UnsafeMutablePointer<CChar>? {
    guard let test = Test.current else { return nil }
    return strdup("\(test.sourceLocation.fileID)\t\(test.name)")
}
