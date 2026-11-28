import AppKit

@testable import ZenTerm

extension ListRow {
    var litFillForTesting: CGColor {
        let chrome = Theme.current.chrome
        return (isCurrent || isHighlighted ? chrome.fill(.hover, over: .active) : chrome.fill(.hover)).cgColor
    }
}
