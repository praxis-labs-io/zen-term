import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct IconGridTests {
    private static func opened(on selected: String) -> IconGrid {
        var grid = IconGrid(including: selected)
        grid.open(on: selected)
        return grid
    }

    @Test func movingAcross_neverLandsOnASectionHeading() {
        var grid = Self.opened(on: IconCatalog.defaultSymbol)
        #expect(grid.symbols.count == IconCatalog.all.count, "one cell per roster symbol, and no heading among them")

        for _ in 0..<IconCatalog.all.count + 4 {
            grid.move(1)
            let symbol = grid.highlightedSymbol
            #expect(IconCatalog.all.contains(symbol ?? ""), "landed on \(symbol ?? "nil"), not a roster symbol")
        }
    }

    @Test func movingDownFromTheLastSymbolRow_keepsTheColumnInTheBrands() {
        let columns = IconGrid.columns
        let column = 2
        let rows = (IconCatalog.symbols.count + columns - 1) / columns
        let index = (rows - 1) * columns + column
        #expect(index < IconCatalog.symbols.count, "the last row must reach this column")
        var grid = Self.opened(on: IconCatalog.symbols[index])

        grid.moveVertically(1)

        #expect(grid.highlightedSymbol == IconCatalog.brands[column])
    }

    @Test func aCustomSymbol_opensHighlighted() {
        let grid = Self.opened(on: "heart.fill")

        #expect(grid.highlightedSymbol == "heart.fill")
    }

    @Test func withACustomSection_downLandsDirectlyBelow() {
        var grid = Self.opened(on: "heart.fill")

        grid.moveVertically(1)

        #expect(grid.highlightedSymbol == IconCatalog.symbols[0], "Down from the one-cell Current row skewed")
    }

    @Test func withACustomSection_upFromAWideRowLandsOnTheShortRowsOnlyCell() {
        var grid = Self.opened(on: "heart.fill")
        grid.moveVertically(1)
        grid.move(5)
        #expect(grid.highlightedSymbol == IconCatalog.symbols[5])

        grid.moveVertically(-1)

        #expect(grid.highlightedSymbol == "heart.fill", "Up onto a one-cell row fell off it")
    }
}
