import Foundation

/// The size a phone asks a full-screen program to draw for.
struct GridSize: Encodable, Equatable, Sendable {
    let columns: Int
    let rows: Int
}

/// A full-screen program's screen, as rows of text that each start at a column.
struct ScreenGrid: Decodable, Equatable, Sendable {
    let columns: Int
    let rows: [[Run]]

    struct Run: Decodable, Equatable, Sendable {
        let column: Int
        /// Each character fills one column. The last can fill two.
        let text: String
        let width: Int
        let ink: String
        let fill: String?
        let isBold: Bool?
        let isUnderlined: Bool?
    }
}
