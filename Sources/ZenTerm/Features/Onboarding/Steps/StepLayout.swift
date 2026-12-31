import AppKit

// Where a step's two cards sit, centered in the space above the footer. Flipped, from the top left.
struct StepLayout: Equatable {
    private typealias Size = ChromeMetrics.StepCards
    // For a stage that has no size yet. Cards of no size would break the constraints of what they hold.
    static let smallest: StepLayout = {
        let size = CGSize(
            width: Size.width.lowerBound + ChromeMetrics.Spacing.s32,
            height: Size.height.lowerBound + ChromeMetrics.Spacing.s32)
        return StepLayout(stage: size, window: size)
    }()

    let idea: CGRect
    let piece: CGRect

    // The light rests where the right card begins, at the top of the gap.
    var light: CGPoint { piece.origin }

    init(stage: CGSize, window: CGSize) {
        func fit(_ length: CGFloat, _ range: ClosedRange<CGFloat>, within room: CGFloat) -> CGFloat {
            max(0, min(max(range.lowerBound, min(range.upperBound, length)), room - ChromeMetrics.Spacing.s32))
        }
        let across = fit(window.width - Size.sideRoom, Size.width, within: stage.width)
        let down = fit(window.height - Size.heightRoom, Size.height, within: stage.height)
        let left = ((stage.width - across) / 2).rounded()
        let top = ((stage.height - down) / 2).rounded()
        let first = max(0, ((across - Size.gap) * Size.ideaShare).rounded())
        let second = first + Size.gap
        idea = CGRect(x: left, y: top, width: first, height: down)
        piece = CGRect(x: left + second, y: top, width: max(0, across - second), height: down)
    }
}
