import AppKit

// The list under a web pane's address field: what it holds when it opens, what typing keeps, and what Return picks.
final class AddressSuggestions {
    var source: (() -> PageAddressList)?
    var onPick: ((PageAddressList.Pick) -> Void)?

    private let list: SuggestionList
    private var held: PageAddressList?
    private var typed = ""

    var isOpen: Bool { list.isOpen }
    var pick: PageAddressList.Pick? { list.pick.flatMap { held?.pick(of: $0) } }

    // A click on the open field closes the list and stops there, as a picker's anchor does.
    init(anchor: NSView) {
        list = SuggestionList(anchor: anchor, anchorToggles: true, highlightsFirstMatch: false)
        list.onPick = { [weak self] suggestion in
            guard let self, let pick = held?.pick(of: suggestion) else { return }
            onPick?(pick)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(pageHistoryCleared), name: .pageHistoryDidClear, object: nil)
    }

    @objc private func pageHistoryCleared() {
        held = nil
        if isOpen { reopen() }
    }

    // The address the field holds as editing begins is not a query, so the whole list shows until a key is typed.
    func open() {
        typed = ""
        reopen()
    }

    func reopen() {
        guard let source else { return }
        let fresh = source()
        held = fresh
        list.setSections(fresh.sections)
        list.query(typed)
    }

    func type(_ text: String) {
        typed = text
        guard held != nil else { return reopen() }
        list.query(text)
    }

    func keepsArrow(_ delta: Int) -> Bool {
        guard isOpen else {
            guard delta > 0 else { return false }
            reopen()
            return isOpen
        }
        return list.keepsArrow(delta, query: typed)
    }

    func close() {
        list.close()
        held = nil
    }

    func refit() { list.refit() }

    func reapplyTheme() { list.reapplyTheme() }
}
