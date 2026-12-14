import ControlProtocol
import Foundation
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct UnixSocketLineReaderTests {
    @Test(arguments: [["abcde\nnext\n"], ["abcd", "e", "next\n"]])
    func rejectsAnOverlongLine(_ chunks: [String]) {
        var reader = reader(maxLength: 4, chunks: chunks)

        #expect(throws: UnixSocket.LineReader.ReadError.lineTooLong) { try reader.next(from: -1) }
        #expect(throws: UnixSocket.LineReader.ReadError.lineTooLong) { try reader.next(from: -1) }
    }

    @Test func keepsTheNextLineAndIgnoresAnUnterminatedTail() throws {
        var reader = reader(maxLength: 4, chunks: ["abcd", "\n\nxy", "\nz"])

        #expect(try reader.next(from: -1) == Data("abcd".utf8))
        #expect(try reader.next(from: -1) == Data())
        #expect(try reader.next(from: -1) == Data("xy".utf8))
        #expect(try reader.next(from: -1) == nil)
    }

    @Test func retriesAnInterruptedReadWithinTheNextNavCommand() throws {
        let held = #"{"cmd":"setvim","pane":9,"vim":true,"hold":true}"#
        let focus = #"{"cmd":"focus","dir":"left","pane":9}"#
        let split = focus.index(focus.startIndex, offsetBy: 20)
        var reader = reader(
            maxLength: ControlWire.maxLineLength,
            chunks: [held + "\n" + focus[..<split], nil, focus[split...] + "\n"])

        #expect(try reader.next(from: -1) == Data(held.utf8))
        #expect(try reader.next(from: -1) == Data(focus.utf8))
        #expect(try reader.next(from: -1) == nil)
    }

    private func reader(maxLength: Int, chunks: [String?]) -> UnixSocket.LineReader {
        var chunks = chunks.makeIterator()
        return UnixSocket.LineReader(maxLength: maxLength) { _, buffer, capacity in
            guard let event = chunks.next() else { return 0 }
            guard let chunk = event else {
                errno = EINTR
                return -1
            }
            return Data(chunk.utf8).copyBytes(to: UnsafeMutableRawBufferPointer(start: buffer, count: capacity))
        }
    }
}
