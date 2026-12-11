import CoreGraphics

// Where each machine tile sits: named up to four, scaled to fill the row up to seven, then a fixed-size strip that scrolls.
struct MachineTileLayout: Equatable {
    enum Mode: Equatable {
        case named
        case scaled
        case scrolling
    }

    static let namedLimit = 4
    static let scaledLimit = 7
    static let gap = ChromeMetrics.Spacing.s2
    static let minimumSide = ChromeMetrics.Height.control
    // The current tile grows by this share in a scaled row, and the others give up the room.
    static let currentGrowth: CGFloat = 0.1
    private static let namedPadding = ChromeMetrics.Spacing.s6
    private static let emblemMargin = ChromeMetrics.Spacing.s8

    struct Tile: Equatable {
        let frame: CGRect
        let emblemSide: CGFloat
        let emblemBand: CGFloat
    }

    let mode: Mode
    let tiles: [Tile]
    let contentWidth: CGFloat
    let height: CGFloat
    // The current machine's name below the row, once the tiles no longer carry names.
    let nameFrame: CGRect?

    static func mode(for count: Int) -> Mode {
        count <= namedLimit ? .named : count <= scaledLimit ? .scaled : .scrolling
    }

    static func make(count: Int, current: Int?, width: CGFloat, nameWidth: CGFloat, nameHeight: CGFloat) -> Self {
        guard count > 0 else { return Self(mode: .named, tiles: [], contentWidth: width, height: 0, nameFrame: nil) }
        let gaps = gap * CGFloat(count - 1)
        switch mode(for: count) {
        case .named:
            let tileWidth = (width - gaps) / CGFloat(count)
            let band = namedPadding * 2 + MachineTileView.namedEmblemSide
            let height = band + nameHeight + namedPadding
            let tiles = (0..<count).map { index in
                Tile(
                    frame: CGRect(x: CGFloat(index) * (tileWidth + gap), y: 0, width: tileWidth, height: height),
                    emblemSide: MachineTileView.namedEmblemSide, emblemBand: band)
            }
            return Self(mode: .named, tiles: tiles, contentWidth: width, height: height, nameFrame: nil)
        case .scaled:
            let shares = (0..<count).map { $0 == current ? 1 + currentGrowth : 1 }
            let unit = (width - gaps) / shares.reduce(0, +)
            return strip(mode: .scaled, sides: shares.map { $0 * unit }, current: current, nameWidth, nameHeight)
        case .scrolling:
            let sides = Array(repeating: minimumSide, count: count)
            return strip(mode: .scrolling, sides: sides, current: current, nameWidth, nameHeight)
        }
    }

    private static func strip(
        mode: Mode, sides: [CGFloat], current: Int?, _ nameWidth: CGFloat, _ nameHeight: CGFloat
    ) -> Self {
        let band = sides.max() ?? minimumSide
        var x: CGFloat = 0
        var tiles: [Tile] = []
        for side in sides {
            let emblem = min(MachineTileView.largestEmblemSide, side - emblemMargin)
            tiles.append(
                Tile(
                    frame: CGRect(x: x, y: (band - side) / 2, width: side, height: side), emblemSide: emblem,
                    emblemBand: side))
            x += side + gap
        }
        let contentWidth = x - gap
        let nameFrame = current.map { index in
            let width = min(nameWidth, contentWidth)
            let centered = tiles[index].frame.midX - width / 2
            return CGRect(
                x: min(max(0, centered), contentWidth - width), y: band + MachineTileView.nameGap, width: width,
                height: nameHeight)
        }
        return Self(
            mode: mode, tiles: tiles, contentWidth: contentWidth,
            height: band + MachineTileView.nameGap + nameHeight, nameFrame: nameFrame)
    }
}
