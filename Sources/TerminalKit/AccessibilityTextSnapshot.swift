import Foundation

// The accessibility value with its line starts indexed once, so a line lookup never rescans the text.
struct AccessibilityTextSnapshot {
    let value: String
    let length: Int
    private let lineStarts: [Int]

    init(_ value: String) {
        self.value = value
        var starts = [0]
        var offset = 0
        for unit in value.utf16 {
            offset += 1
            if unit == 0x0A { starts.append(offset) }
        }
        length = offset
        lineStarts = starts
    }

    func line(containing index: Int) -> Int {
        let clamped = min(max(index, 0), length)
        var low = 0
        var high = lineStarts.count
        while low < high {
            let mid = (low + high) / 2
            if lineStarts[mid] <= clamped { low = mid + 1 } else { high = mid }
        }
        return low - 1
    }

    func range(ofLine line: Int) -> NSRange? {
        guard lineStarts.indices.contains(line) else { return nil }
        let start = lineStarts[line]
        let end = line + 1 < lineStarts.count ? lineStarts[line + 1] : length
        return NSRange(location: start, length: end - start)
    }
}
