internal import ZenTermCore

/// Tab order and the active tab for one workspace. Discard it once `close` returns false.
public struct TabList {
    public private(set) var order: [TabID]
    public private(set) var activeIndex: Int

    public init(first: TabID) {
        order = [first]
        activeIndex = 0
    }

    /// Traps on an emptied list.
    public var activeID: TabID {
        precondition(
            !order.isEmpty,
            "activeID read on an empty TabList — the window should have been closed when close(_:) returned false")
        return order[activeIndex]
    }

    /// Appends `id`. The active tab stays active.
    public mutating func append(_ id: TabID) {
        apply(tabListAppend(state: coreState, id: Int64(id.raw)))
    }

    public mutating func select(_ id: TabID) {
        apply(tabListSelect(state: coreState, id: Int64(id.raw)))
    }

    /// Makes the tab at `index` active, clamped into range.
    public mutating func select(index: Int) {
        apply(tabListSelectIndex(state: coreState, index: Int64(index)))
    }

    /// Returns false when the list is now empty. Closing the active tab activates its right neighbor.
    @discardableResult
    public mutating func close(_ id: TabID) -> Bool {
        let result = tabListClose(state: coreState, id: Int64(id.raw))
        apply(result.state)
        return result.hasRemaining
    }

    /// Moves `id` by `delta` slots, clamped. Returns false when nothing moved. The active tab stays active.
    @discardableResult
    public mutating func move(_ id: TabID, by delta: Int) -> Bool {
        let result = tabListMove(state: coreState, id: Int64(id.raw), delta: Int64(delta))
        apply(result.state)
        return result.moved
    }

    private var coreState: TabListState {
        TabListState(order: order.map { Int64($0.raw) }, activeIndex: UInt64(max(activeIndex, 0)))
    }

    private mutating func apply(_ state: TabListState) {
        order = state.order.map { TabID(Int($0)) }
        activeIndex = Int(state.activeIndex)
    }
}
