import CoreGraphics

struct DrawerSizing {
    private static let minimum: CGFloat = 160
    let axis: CGFloat
    let maxFraction: CGFloat

    private var ceiling: CGFloat { max(Self.minimum, axis * maxFraction) }

    func ratio(for extent: CGFloat) -> CGFloat {
        return min(max(extent, Self.minimum), ceiling) / axis
    }

    func draggedRatio(center: CGFloat, gap: CGFloat, current: CGFloat, room: CGFloat) -> CGFloat {
        let requested = axis - center - gap / 2
        let lower = min(current, Self.minimum)
        let upper = min(max(current, ceiling), current + max(0, room))
        return min(max(requested, lower), upper) / axis
    }
}
