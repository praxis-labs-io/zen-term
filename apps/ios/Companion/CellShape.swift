import CoreGraphics

/// Draws the characters programs build lines, bars and graphs from, so they meet across cells in any font.
enum CellShape {
    /// Edges are not smoothed, which would leave a seam between two cells. Draws `character` over `cell` in the context's fill color, or answers that it is not one of these.
    static func draw(_ character: Character, in cell: CGRect, _ context: CGContext) -> Bool {
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else { return false }
        let isDot = scalar.value >= 0x2800
        context.setShouldAntialias(isDot)
        defer { context.setShouldAntialias(true) }
        switch scalar.value {
        case 0x2500...0x257f:
            guard let arms = arms[character] else { return false }
            drawLine(arms, in: cell, context)
        case 0x2580...0x259f: drawBlock(Int(scalar.value), in: cell, context)
        case 0x2800...0x28ff: drawDots(Int(scalar.value) - 0x2800, in: cell, context)
        default: return false
        }
        return true
    }

    private struct Arms: OptionSet {
        let rawValue: Int
        static let left = Arms(rawValue: 1)
        static let right = Arms(rawValue: 2)
        static let up = Arms(rawValue: 4)
        static let down = Arms(rawValue: 8)
    }

    private static let arms: [Character: Arms] = {
        let shapes: [(String, Arms)] = [
            ("─━═╌┄┈╍┅┉", [.left, .right]), ("│┃║╎┆┊╏┇┋", [.up, .down]), ("┌┏╔╭", [.right, .down]),
            ("┐┓╗╮", [.left, .down]),
            ("└┗╚╰", [.right, .up]), ("┘┛╝╯", [.left, .up]), ("├┣╠", [.right, .up, .down]),
            ("┤┫╣", [.left, .up, .down]),
            ("┬┳╦", [.left, .right, .down]), ("┴┻╩", [.left, .right, .up]), ("┼╋╬", [.left, .right, .up, .down]),
            ("╴╸", [.left]), ("╶╺", [.right]), ("╵╹", [.up]), ("╷╻", [.down]),
        ]
        return Dictionary(uniqueKeysWithValues: shapes.flatMap { names, arms in names.map { ($0, arms) } })
    }()

    private static func drawLine(_ arms: Arms, in cell: CGRect, _ context: CGContext) {
        let weight = max(cell.width * 0.13, 1 / context.ctm.a)
        let middle = CGRect(x: cell.midX - weight / 2, y: cell.midY - weight / 2, width: weight, height: weight)
        if !arms.isDisjoint(with: [.left, .right]) {
            let start = arms.contains(.left) ? cell.minX : middle.minX
            let end = arms.contains(.right) ? cell.maxX : middle.maxX
            context.fill(CGRect(x: start, y: middle.minY, width: end - start, height: weight))
        }
        if !arms.isDisjoint(with: [.up, .down]) {
            let start = arms.contains(.up) ? cell.minY : middle.minY
            let end = arms.contains(.down) ? cell.maxY : middle.maxY
            context.fill(CGRect(x: middle.minX, y: start, width: weight, height: end - start))
        }
    }

    private static func drawBlock(_ value: Int, in cell: CGRect, _ context: CGContext) {
        func fill(x: CGFloat = 0, y: CGFloat = 0, width: CGFloat = 1, height: CGFloat = 1) {
            context.fill(
                CGRect(
                    x: cell.minX + x * cell.width, y: cell.minY + y * cell.height, width: width * cell.width,
                    height: height * cell.height))
        }
        switch value {
        case 0x2580: fill(height: 0.5)
        case 0x2581...0x2588:
            let height = CGFloat(value - 0x2580) / 8
            fill(y: 1 - height, height: height)
        case 0x2589...0x258f: fill(width: CGFloat(0x2590 - value) / 8)
        case 0x2590: fill(x: 0.5, width: 0.5)
        case 0x2591...0x2593:
            context.saveGState()
            context.setAlpha(CGFloat(value - 0x2590) / 4)
            fill()
            context.restoreGState()
        case 0x2594: fill(height: 1 / 8)
        case 0x2595: fill(x: 7 / 8, width: 1 / 8)
        default:
            let quarters = [0b0100, 0b1000, 0b0001, 0b1101, 0b1001, 0b0111, 0b1011, 0b0010, 0b0110, 0b1110][
                value - 0x2596]
            for quarter in 0..<4 where quarters & (1 << quarter) != 0 {
                fill(x: CGFloat(quarter % 2) / 2, y: CGFloat(quarter / 2) / 2, width: 0.5, height: 0.5)
            }
        }
    }

    private static let dotPlaces = [(0, 0), (0, 1), (0, 2), (1, 0), (1, 1), (1, 2), (0, 3), (1, 3)]

    private static func drawDots(_ dots: Int, in cell: CGRect, _ context: CGContext) {
        let side = cell.width * 0.28
        for (bit, place) in dotPlaces.enumerated() where dots & (1 << bit) != 0 {
            context.fill(
                CGRect(
                    x: cell.minX + (CGFloat(place.0) + 0.5) * cell.width / 2 - side / 2,
                    y: cell.minY + (CGFloat(place.1) + 0.5) * cell.height / 4 - side / 2, width: side, height: side))
        }
    }
}
