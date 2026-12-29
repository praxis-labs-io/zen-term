import CoreGraphics
internal import ZenTermCore

extension Direction {
    var coreDirection: ZenTermCore.Direction {
        switch self {
        case .left: .left
        case .right: .right
        case .up: .up
        case .down: .down
        }
    }
}

extension ZenTermCore.Direction {
    var paneDirection: Direction {
        switch self {
        case .left: .left
        case .right: .right
        case .up: .up
        case .down: .down
        }
    }
}

extension SplitAxis {
    var coreAxis: ZenTermCore.SplitAxis {
        switch self {
        case .vertical: .vertical
        case .horizontal: .horizontal
        }
    }
}

extension ZenTermCore.SplitAxis {
    var paneAxis: SplitAxis {
        switch self {
        case .vertical: .vertical
        case .horizontal: .horizontal
        }
    }
}

extension CGPoint {
    var corePoint: PanePoint {
        PanePoint(x: Double(x), y: Double(y))
    }
}

extension CGSize {
    var coreSize: PaneSize {
        PaneSize(width: Double(width), height: Double(height))
    }
}

extension CGRect {
    var coreRect: PaneRect {
        let rect = standardized
        return PaneRect(
            x: Double(rect.origin.x), y: Double(rect.origin.y),
            width: Double(rect.size.width), height: Double(rect.size.height))
    }
}

extension PaneRect {
    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

extension PaneSlot {
    var coreSlot: ZenTermCore.PaneSlot {
        switch self {
        case .edge(let pane, let side): .edge(pane: Int64(pane.raw), side: side.coreDirection)
        case .divider(let split): .divider(split: Int64(split.raw))
        case .rootEdge(let side): .rootEdge(side: side.coreDirection)
        case .swap(let other): .swap(with: Int64(other.raw))
        case .rootEnd: .rootEnd
        }
    }
}

extension ZenTermCore.PaneSlot {
    var paneSlot: PaneSlot {
        switch self {
        case .edge(let pane, let side): .edge(of: PaneID(Int(pane)), side.paneDirection)
        case .divider(let split): .divider(SplitID(Int(split)))
        case .rootEdge(let side): .rootEdge(side.paneDirection)
        case .swap(let other): .swap(with: PaneID(Int(other)))
        case .rootEnd: .rootEnd
        }
    }
}

extension ZenTermCore.PaneDrop {
    var paneDrop: PaneDrop {
        switch self {
        case .lands(let frame): .lands(frame.cgRect)
        case .refused: .refused
        }
    }
}

extension ZenTermCore.ShownSplit {
    var paneShownSplit: ShownSplit {
        ShownSplit(ratio: ratio, extent: extent, leastA: leastA, leastB: leastB)
    }
}

extension ZenTermCore.PaneDiff {
    var paneDiffValue: PaneDiff {
        PaneDiff(
            created: created.map { PaneID(Int($0)) },
            removed: removed.map { PaneID(Int($0)) },
            retained: retained.map { PaneID(Int($0)) })
    }
}

extension PaneNode {
    var flatNodes: [FlatPaneNode] {
        var out: [FlatPaneNode] = []
        var stack: [PaneNode] = [self]
        while let node = stack.popLast() {
            switch node {
            case .leaf(let id):
                out.append(.leaf(paneId: Int64(id.raw)))
            case .split(let id, let axis, let ratio, let a, let b):
                out.append(.split(splitId: Int64(id.raw), axis: axis.coreAxis, ratio: ratio))
                stack.append(b)
                stack.append(a)
            }
        }
        return out
    }

    static func fromFlat(_ nodes: [FlatPaneNode], replacing replacements: [Int64: SplitID] = [:]) -> PaneNode {
        var stack: [PaneNode] = []
        stack.reserveCapacity(nodes.count)
        for item in nodes.reversed() {
            switch item {
            case .leaf(let paneId):
                stack.append(.leaf(PaneID(Int(paneId))))
            case .split(let splitId, let axis, let ratio):
                let a = stack.removeLast()
                let b = stack.removeLast()
                let id = replacements[splitId] ?? SplitID(Int(splitId))
                stack.append(.split(id: id, axis: axis.paneAxis, ratio: ratio, a: a, b: b))
            }
        }
        return stack[0]
    }

    func collectSplitExtents(_ extentOf: (SplitID) -> Double?) -> [SplitExtentEntry] {
        var out: [SplitExtentEntry] = []
        var stack: [PaneNode] = [self]
        while let node = stack.popLast() {
            guard case .split(let id, _, _, let a, let b) = node else { continue }
            if let extent = extentOf(id) {
                out.append(SplitExtentEntry(splitId: Int64(id.raw), extent: extent))
            }
            stack.append(b)
            stack.append(a)
        }
        return out
    }
}

extension PaneTree {
    var flatTree: FlatPaneTree {
        FlatPaneTree(nodes: root.flatNodes, focusedLeaf: Int64(focusedLeaf.raw))
    }

    static func fromFlat(_ flat: FlatPaneTree, replacing replacements: [Int64: SplitID] = [:]) -> PaneTree {
        PaneTree(
            root: PaneNode.fromFlat(flat.nodes, replacing: replacements),
            focusedLeaf: PaneID(Int(flat.focusedLeaf)))
    }

    static func fromMinted(_ minted: MintedPaneTree, newSplit: () -> SplitID) -> PaneTree {
        var replacements: [Int64: SplitID] = [:]
        replacements.reserveCapacity(minted.mintedSplitIds.count)
        for sentinel in minted.mintedSplitIds {
            replacements[sentinel] = newSplit()
        }
        return fromFlat(minted.tree, replacing: replacements)
    }
}

enum PaneCoreBridge {
    static func frameEntries(_ frames: [PaneID: CGRect]) -> [PaneFrameEntry] {
        frames.map { PaneFrameEntry(paneId: Int64($0.key.raw), rect: $0.value.coreRect) }
    }
}
