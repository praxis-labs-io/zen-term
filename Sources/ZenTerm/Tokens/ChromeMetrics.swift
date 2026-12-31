import AppKit
import ZenTermCore

enum ChromeMetrics {
    static var panelGap: CGFloat { GeneralConfig.current.paneGap }
    static let windowGutter = Spacing.s8
    static let footerGap = Spacing.s8
    static let toastInset = windowGutter + Spacing.s12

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
        static let navSectionGap = s24
        static let settingsNavSectionGap = s16
        static let modalInsets = NSEdgeInsets(top: s16, left: s20, bottom: s16, right: s20)
    }

    enum Brand {
        // The app icon's 430-unit mark in its 512px rendition, on the SVG's 18-unit grid.
        static let markScale: CGFloat = 215 / 18
        static let markWidth = markScale * 1.5
        static let traceGlow: CGFloat = 19
        static let haloLimit: CGFloat = 1150
        static let iconRange: ClosedRange<CGFloat> = 126...190
        static let compactHeight: CGFloat = 460
        static let actionGap: CGFloat = 36
        static let compactActionGap: CGFloat = 18
        static let copyGap: CGFloat = 9
        static let titleInset: CGFloat = 20
    }

    // The light several pieces of glass share: its glow on the fill, its glint on the rim, and how much of it each piece shows.
    enum GlassLight {
        static let pool = CGSize(width: 520, height: 440)
        static let shine = CGSize(width: 680, height: 520)
        static let core = CGSize(width: 180, height: 140)
        static let cardScale: CGFloat = 0.7
        static let tileScale: CGFloat = 0.45
    }

    // The two cards of an onboarding step, which grow with the window up to a size that still reads as one pair.
    enum ShowcaseWindow {
        static let initialSize = CGSize(width: 1200, height: 800)
        static let minimumSize = CGSize(width: 900, height: 600)
    }

    enum StepCards {
        static let width: ClosedRange<CGFloat> = 900...1040
        static let height: ClosedRange<CGFloat> = 408...450
        static let sideRoom: CGFloat = 140
        static let heightRoom: CGFloat = 360
        static let gap = Spacing.s12
        // The left card's part of the width the two share.
        static let ideaShare: CGFloat = 352.0 / 888
        static let ideaPadding: CGFloat = 28
        static let pieceInsets = NSEdgeInsets(top: 26, left: Spacing.s24, bottom: 22, right: Spacing.s24)
        static let tile: CGFloat = 64
        static let icon: CGFloat = 28
        static let iconWeight: CGFloat = 1.6
        static let row: CGFloat = 52
        static let shortcutRow: CGFloat = 34
        static let titleLine: CGFloat = 1.14
        static let textLine: CGFloat = 22
        static let footer: CGFloat = 78
        static let footerInset: CGFloat = 40
    }

    enum ShowcaseAction {
        case welcome, footer, sidebar

        var height: CGFloat {
            switch self {
            case .welcome: 45
            case .footer: 39
            case .sidebar: Height.lg
            }
        }

        var padding: CGFloat {
            switch self {
            case .welcome: 29
            case .footer: 23
            case .sidebar: Spacing.s16
            }
        }

        var radius: CGFloat {
            switch self {
            case .welcome: 13
            case .footer: 11
            case .sidebar: Radius.control
            }
        }

        static let depth: CGFloat = 3
        static let lift: CGFloat = 1
        static let travel: CGFloat = 2
        static let glowReach: CGFloat = 72
        static let restBlur: CGFloat = 32
        static let hoverBlur: CGFloat = 40
        static let pressBlur: CGFloat = 18
    }

    enum Height {
        static let xs: CGFloat = 20
        static let sm: CGFloat = 24
        static let control: CGFloat = 28
        static let lg: CGFloat = 32
        static let xl: CGFloat = 48
        static let settingsRow: CGFloat = 40
        static let settingsPreview: CGFloat = 48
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
        static let stepperValue: CGFloat = 56
        static let stepperMax: CGFloat = 112
        static let text: CGFloat = 200
        static let list: CGFloat = 220
        static let fontFamily: CGFloat = 260
        static let emptyStateMessage: CGFloat = 300
        static let paneTitleMin: CGFloat = 48
        static let paneTitleMax: CGFloat = 160
        static let paneAddressMin: CGFloat = 120
    }

    enum PaneState {
        static let messageWidth: CGFloat = 280
    }

    enum Modal {
        static let compact: CGFloat = 380
        static let standard: CGFloat = 460
        static let palette: CGFloat = 560
        static let wide: CGFloat = 640
        static let settingsHeight: CGFloat = 440
    }

    enum Reading {
        static let column: CGFloat = 700
        static let diagram: CGFloat = 1040
        static let sectionGap: CGFloat = 40
        static let cell: CGFloat = 160
    }

    enum Radius {
        static let inline: CGFloat = 4
        static let control: CGFloat = 8
        static let surface: CGFloat = 12
        static let tile: CGFloat = 16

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
