import CoreGraphics

// What a dragged pane's drop is drawn as. Every rect is measured from the top left of the tab's content.
struct PaneDropMark: Equatable {
    enum Shape: Equatable {
        // The part of a pane the drop changes: a half of it, or all of it.
        case area(CGRect)
        // Where the pane joins a row or a column.
        case line(CGRect)
        // A drawer, along its edge of the tab.
        case bar(CGRect, DrawerEdge)
    }

    enum Tone: Equatable { case takes, refused }

    var shape: Shape
    var label: String?
    var tone = Tone.takes

    static let noRoom = "No Room"

    var rect: CGRect {
        switch shape {
        case .area(let rect), .line(let rect), .bar(let rect, _): rect
        }
    }

    // An area holds its label. A line's label sits on its middle, and a bar's beside its middle, toward the layout.
    func tagFrame(of size: CGSize, in tab: CGRect) -> CGRect? {
        var origin = CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2)
        switch shape {
        case .area: return nil
        case .line: break
        case .bar(_, .bottom): origin.y = rect.minY - Self.tagGap - size.height
        case .bar(_, .right): origin.x = rect.minX - Self.tagGap - size.width
        }
        let room = tab.insetBy(dx: Self.tagMargin, dy: Self.tagMargin)
        origin.x = max(room.minX, min(origin.x, room.maxX - size.width))
        origin.y = max(room.minY, min(origin.y, room.maxY - size.height))
        return CGRect(origin: origin, size: size)
    }

    private static let tagGap = ChromeMetrics.Spacing.s6
    private static let tagMargin = ChromeMetrics.Spacing.s8
}
