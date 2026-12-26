import CoreGraphics

extension ChromeMetrics {
    // The room an onboarding example takes, holding real components at their own size.
    enum Sample {
        static let maxWidth: CGFloat = 1040
        static let minHeight: CGFloat = 480
        // The tool selector needs room below the example even on shorter displays.
        static let minToolsHeight: CGFloat = 440
        static let maxHeight: CGFloat = 590
        // Below this the sidebar moves above the panes, which keep a readable line.
        static let reflowWidth: CGFloat = 640
    }
}
