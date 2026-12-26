import Testing
import ZenTermTestSupport

@testable import TerminalKit

@Suite(.leakChecked)
struct ShownLinkTests {
    // One cell per character, `width` columns to a row, the line soft-wrapped across them.
    private func rows(_ line: String, width: Int = 20) -> [TerminalGridRow] {
        let characters = Array(line)
        let starts = Array(stride(from: 0, to: characters.count, by: width))
        return starts.map { start in
            let texts = characters[start..<min(start + width, characters.count)].map(String.init)
            let cells = (texts + Array(repeating: "", count: width - texts.count)).map {
                TerminalGridCell(text: $0, width: 1, kind: .output)
            }
            return TerminalGridRow(cells: cells, wraps: start != starts.last, continues: start != 0, prompt: .none)
        }
    }

    private func covers(_ link: String, _ rows: [TerminalGridRow], row: Int = 0, column: Int) -> Bool {
        ShownLink.covers(link, at: TerminalGridPoint(row: row, column: column)) {
            rows.indices.contains($0) ? rows[$0] : nil
        }
    }

    @Test func aPathUnderThePointerIsShown() {
        let line = rows("see src/a.swift now")
        #expect(covers("src/a.swift", line, column: 4))
        #expect(covers("src/a.swift", line, column: 14))
        #expect(!covers("src/a.swift", line, column: 3), "the pointer is beside it")
        #expect(!covers("src/a.swift", line, column: 15))
    }

    @Test func aTargetPrintedElsewhereOnTheLineIsNotUnderThePointer() {
        #expect(!covers("/x/bad.command", rows("Docs /x/bad.command"), column: 1))
    }

    @Test func aPathIsReadAcrossSoftWraps() {
        let line = rows("open /tmp/one/two/three/four/five.txt", width: 8)
        for (row, column) in [(0, 5), (2, 0), (4, 4)] {
            #expect(covers("/tmp/one/two/three/four/five.txt", line, row: row, column: column))
        }
        #expect(!covers("/tmp/one/two/three/four/five.txt", line, row: 0, column: 2))
    }

    @Test func aWideCharactersSecondColumnCountsAsIt() {
        var cells = "./日.md".map { TerminalGridCell(text: String($0), width: 1, kind: .output) }
        cells[2].width = 2
        cells.insert(TerminalGridCell(text: "", width: 0, kind: .output), at: 3)
        let row = TerminalGridRow(cells: cells, wraps: false, continues: false, prompt: .none)
        #expect(covers("./日.md", [row], column: 3))
        #expect(!covers("日", [row], column: 4))
        #expect(covers("日", [row], column: 3))
    }

    @Test func nothingIsShownOffTheGridOrForAnEmptyLink() {
        #expect(!covers("a", [], column: 0))
        #expect(!covers("a", rows("a"), column: 40))
        #expect(!covers("", rows("a"), column: 0))
    }
}
