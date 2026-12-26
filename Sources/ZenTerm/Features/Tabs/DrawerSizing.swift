import CoreGraphics

struct DrawerSizing {
    private static let minimum: CGFloat = 160
    let axis: CGFloat
    let maxFraction: CGFloat

    func ratio(for extent: CGFloat) -> CGFloat {
        let ceiling = max(Self.minimum, axis * maxFraction)
        return min(max(extent, Self.minimum), ceiling) / axis
    }

    func draggedRatio(center: CGFloat, gap: CGFloat, current: CGFloat, room: CGFloat) -> CGFloat {
        let requested = ratio(for: axis - center - gap / 2)
        return min(requested, (current + max(0, room)) / axis)
    }
}
