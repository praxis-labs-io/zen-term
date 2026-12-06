import AppKit

enum ChromeMetrics {
    static var panelGap: CGFloat { GeneralConfig.current.panelGap }
    static var windowGutter: CGFloat { GeneralConfig.current.windowGutter }

    // Fixed, not the gutter: the dock's buttons overhang the tab bar, so a gutter of 0 would collide.
    static let footerGap = Spacing.s8

    enum Spacing {
        static let s2: CGFloat = 2
        static let s4: CGFloat = 4
        static let s6: CGFloat = 6
        static let s8: CGFloat = 8
        static let s10: CGFloat = 10
        static let s12: CGFloat = 12
        static let s16: CGFloat = 16
        static let s20: CGFloat = 20
        static let s24: CGFloat = 24
        static let s32: CGFloat = 32
        static let controlInset = s10
        static let modalSectionGap = s12
        static let modalInsets = NSEdgeInsets(top: s16, left: s20, bottom: s16, right: s20)
    }

    enum Height {
        static let xs: CGFloat = 20
        static let sm: CGFloat = 24
        static let control: CGFloat = 28
        static let lg: CGFloat = 32
        static let xl: CGFloat = 48
    }

    enum Icon {
        static let slot: CGFloat = 18
        static let xs: CGFloat = 10
        static let sm: CGFloat = 12
        static let md: CGFloat = 14
        static let xl: CGFloat = 24
    }

    enum ControlWidth {
        static let number: CGFloat = 64
        static let text: CGFloat = 200
        static let list: CGFloat = 220
    }

    enum Modal {
        static let compact: CGFloat = 380
        static let standard: CGFloat = 460
        static let wide: CGFloat = 640
        static let settingsHeight: CGFloat = 440
    }

    enum HostConnect {
        static let content: CGFloat = 420
        static let message: CGFloat = 360
        static let answer: CGFloat = 260
    }

    enum Radius {
        static let control: CGFloat = 6
        static let surface: CGFloat = 8
        static let tile: CGFloat = 12

        static func capsule(_ height: CGFloat) -> CGFloat { height / 2 }

        // The app-icon corner: a fixed radius rounds a 16pt chip nearly into a circle.
        static func icon(_ side: CGFloat) -> CGFloat { side * 0.225 }
    }

    enum Scroller {
        static let lane: CGFloat = 12
        static let knob: CGFloat = 5
        static let knobEngaged: CGFloat = 7
        static let endInset = Spacing.s2
    }

    enum Border {
        static let width: CGFloat = 1
        static let paneFocus: CGFloat = 2
    }
}
