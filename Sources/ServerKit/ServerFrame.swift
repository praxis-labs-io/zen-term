import Foundation

// One framed-mode message: `u32le channel | u8 kind | u32le length | payload`.
package struct ServerFrame: Equatable {
    enum Kind: UInt8 {
        case data = 0
        case credit = 1
        case close = 2
        case resize = 3
        case focus = 4
        case facts = 5
        case automaticInput = 6
        case shown = 7
        case sizedBy = 8
    }

    static let headerLength = 9
    package static let maxPayload = 16 << 20

    let channel: UInt32
    let kind: UInt8
    let payload: Data

    init(channel: UInt32, kind: Kind, payload: Data = Data()) {
        self.channel = channel
        self.kind = kind.rawValue
        self.payload = payload
    }

    init(channel: UInt32, rawKind: UInt8, payload: Data) {
        self.channel = channel
        self.kind = rawKind
        self.payload = payload
    }

    static func credit(_ channel: UInt32, bytes: Int) -> ServerFrame {
        ServerFrame(channel: channel, kind: .credit, payload: littleEndian(UInt32(clamping: bytes)))
    }

    static func resize(_ channel: UInt32, columns: Int, rows: Int) -> ServerFrame {
        let payload = littleEndian(UInt16(clamping: columns)) + littleEndian(UInt16(clamping: rows))
        return ServerFrame(channel: channel, kind: .resize, payload: payload)
    }

    var encoded: Data {
        var out = Data(capacity: Self.headerLength + payload.count)
        out.append(Self.littleEndian(channel))
        out.append(kind)
        out.append(Self.littleEndian(UInt32(payload.count)))
        out.append(payload)
        return out
    }

    static func decode(_ buffer: Data, at offset: Int) throws -> (frame: ServerFrame, end: Int)? {
        let start = buffer.startIndex + offset
        guard buffer.endIndex - start >= headerLength else { return nil }
        let channel = readUInt32(buffer, at: start)
        let kind = buffer[start + 4]
        let length = Int(readUInt32(buffer, at: start + 5))
        guard length <= maxPayload else { throw ServerError.malformedReply("frame of \(length) bytes") }
        let payloadStart = start + headerLength
        guard buffer.endIndex - payloadStart >= length else { return nil }
        let payload = Data(buffer[payloadStart..<payloadStart + length])
        let frame = ServerFrame(channel: channel, rawKind: kind, payload: payload)
        return (frame, payloadStart + length - buffer.startIndex)
    }

    private static func readUInt32(_ data: Data, at index: Int) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { $0 | UInt32(data[index + $1]) << (8 * $1) }
    }

    private static func littleEndian<T: FixedWidthInteger>(_ value: T) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }
}
