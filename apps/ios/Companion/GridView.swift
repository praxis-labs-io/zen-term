import SwiftUI
import UIKit

/// A full-screen program as it stands on the Mac, whole at first. A pinch or a double tap makes it large enough to read.
struct GridScreen: UIViewRepresentable {
    let grid: ScreenGrid
    let name: String

    /// The size that fills `space` with the 80 columns nearly every program has room in.
    static func size(filling space: CGSize) -> GridSize {
        let width = space.width / 80
        return GridSize(
            columns: 80, rows: max(5, Int(space.height / (width * GridView.cell.height / GridView.cell.width))))
    }

    func makeUIView(context: Context) -> ZoomView<GridView> { ZoomView(content: GridView()) { $0.sharpen(at: $1) } }

    func updateUIView(_ view: ZoomView<GridView>, context: Context) {
        view.content.grid = grid
        view.content.accessibilityLabel = "\(name), Full Screen"
        view.size = view.content.ownSize
        view.closeUp = { max(1.6, $0.ownSize.width / $1) }
    }
}

/// Draws a grid at the size its zoom needs, so text stays sharp.
final class GridView: UIView {
    var grid = ScreenGrid(columns: 1, rows: []) {
        didSet { if grid != oldValue { setNeedsDisplay() } }
    }

    static let cell = CGSize(width: 6, height: 12.5)
    /// A sharper one would take over 100 MB.
    private static let mostScale: CGFloat = 8

    var ownSize: CGSize {
        CGSize(
            width: CGFloat(grid.columns) * Self.cell.width, height: CGFloat(max(grid.rows.count, 1)) * Self.cell.height)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityTraits = .image
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func sharpen(at zoom: CGFloat) {
        contentScaleFactor = min(traitCollection.displayScale * zoom, Self.mostScale)
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let width = bounds.width / CGFloat(grid.columns)
        let pen = Pen(context: context, cell: CGSize(width: width, height: width * Self.cell.height / Self.cell.width))
        for (index, row) in grid.rows.enumerated() { for run in row { pen.fill(run, at: index) } }
        for (index, row) in grid.rows.enumerated() { for run in row { pen.write(run, at: index) } }
    }
}

@MainActor private struct Pen {
    let context: CGContext
    let cell: CGSize
    private let font: UIFont
    private let boldFont: UIFont
    private let drop: CGFloat

    init(context: CGContext, cell: CGSize) {
        self.context = context
        self.cell = cell
        let advance = ("M" as NSString).size(withAttributes: [
            .font: UIFont.monospacedSystemFont(ofSize: 100, weight: .regular)
        ]).width
        let size = cell.width / advance * 100
        font = .monospacedSystemFont(ofSize: size, weight: .regular)
        boldFont = .monospacedSystemFont(ofSize: size, weight: .bold)
        drop = (cell.height - font.lineHeight) / 2
    }

    func fill(_ run: ScreenGrid.Run, at row: Int) {
        guard let fill = run.fill else { return }
        context.setFillColor(UIColor(Color(hex: fill)).cgColor)
        context.setShouldAntialias(false)
        defer { context.setShouldAntialias(true) }
        context.fill(place(run.column, row, columns: run.width))
    }

    func write(_ run: ScreenGrid.Run, at row: Int) {
        let ink = UIColor(Color(hex: run.ink))
        context.setFillColor(ink.cgColor)
        if run.isUnderlined == true {
            let line = place(run.column, row, columns: run.width)
            context.fill(
                CGRect(x: line.minX, y: line.maxY - cell.width * 0.2, width: line.width, height: cell.width * 0.12))
        }
        let look: [NSAttributedString.Key: Any] = [.font: run.isBold == true ? boldFont : font, .foregroundColor: ink]
        var words = ""
        var start = run.column
        func flush() {
            if !words.allSatisfy(\.isWhitespace) {
                (words as NSString).draw(
                    at: CGPoint(x: CGFloat(start) * cell.width, y: CGFloat(row) * cell.height + drop),
                    withAttributes: look)
            }
            words = ""
        }
        for (offset, character) in run.text.enumerated() {
            let column = run.column + offset
            if character.isASCII {
                if words.isEmpty { start = column }
                words.append(character)
                continue
            }
            flush()
            if CellShape.draw(character, in: place(column, row), context) { continue }
            start = column
            words = String(character)
            flush()
        }
        flush()
    }

    private func place(_ column: Int, _ row: Int, columns: Int = 1) -> CGRect {
        CGRect(
            x: CGFloat(column) * cell.width, y: CGFloat(row) * cell.height, width: CGFloat(columns) * cell.width,
            height: cell.height)
    }
}
