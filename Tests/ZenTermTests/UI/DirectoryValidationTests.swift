import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct DirectoryValidationTests {
    private let temporary = URL(fileURLWithPath: NSTemporaryDirectory())

    @Test func anExistingFolderIsADirectory() {
        #expect(DirectoryValidation.isDirectory(temporary))
    }

    @Test func aFileIsNoDirectory() throws {
        let file = temporary.appendingPathComponent("directory-validation-\(UUID().uuidString).tmp")
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        #expect(!DirectoryValidation.isDirectory(file))
    }

    @Test func aMissingPathIsNoDirectory() {
        #expect(!DirectoryValidation.isDirectory(temporary.appendingPathComponent("missing-\(UUID().uuidString)")))
    }
}
