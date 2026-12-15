import Foundation
import Testing
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
struct PageSavedHistoryTests {
    private let version = Data([0, 0, 0, 2])

    private let old = "http://127.0.0.1:4000/a/"
    private let new = "http://127.0.0.1:5000/b/"
    private let visitor = "https://example.org/?from=http://127.0.0.1:4000/a/"

    @Test func aStateMovesTheURLsUnderAFormerBaseAndNoOthers() throws {
        let moved = try #require(
            PageSavedHistory.moved(
                try state([old + "one.html", visitor], loading: visitor), addresses: [old: new], keepingLoad: true))
        #expect(moved.prefix(4) == version)
        #expect(try list(moved) == list(try state([new + "one.html", visitor], loading: visitor)))
    }

    @Test func aStateRestoredNowLeavesOutItsLoadInFlight() throws {
        let moved = try #require(
            PageSavedHistory.moved(
                try state([old], loading: old), addresses: [old: new], keepingLoad: false))
        #expect(try list(moved) == list(try state([new])))
    }

    @Test func aStateItCannotEditAnswersNil() throws {
        let longer = "http://127.0.0.1:50000/b/"
        #expect(PageSavedHistory.moved(try state([old]), addresses: [old: longer], keepingLoad: true) == nil)
        #expect(PageSavedHistory.moved(Data("other".utf8), addresses: [:], keepingLoad: true) == nil)
        #expect(PageSavedHistory.moved(Data(), addresses: [:], keepingLoad: true) == nil)
    }

    private func state(_ urls: [String], loading: String? = nil) throws -> Data {
        let entries = urls.map { url -> [String: Any] in
            let text = url.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
            let length = withUnsafeBytes(of: UInt64(text.count).littleEndian) { Data($0) }
            return [
                "SessionHistoryEntryURL": url, "SessionHistoryEntryTitle": old,
                "SessionHistoryEntryData": length + text,
            ]
        }
        var root: [String: Any] = [
            "IsAppInitiated": true,
            "SessionHistory": ["SessionHistoryCurrentIndex": 0, "SessionHistoryEntries": entries],
        ]
        root["ProvisionalURL"] = loading
        return version + (try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0))
    }

    private func list(_ state: Data) throws -> NSDictionary? {
        try PropertyListSerialization.propertyList(from: state.dropFirst(4), format: nil) as? NSDictionary
    }
}
