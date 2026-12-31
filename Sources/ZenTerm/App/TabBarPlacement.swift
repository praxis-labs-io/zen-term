import AppKit
import ZenTermCore

// Pins the tab bar and toolbar under or over the panes, and the area floats, modals and toasts share with them.
@MainActor
final class TabBarPlacement {
    let floatArea = NSLayoutGuide()

    private let container: NSView
    private let canvasHost: NSView
    private let tabBar: TabBarView
    private var pins: [NSLayoutConstraint] = []

    // `sidebar` is installed in `container` first, since the panes start from its edge.
    init(container: NSView, canvasHost: NSView, tabBar: TabBarView, dock: ToggleDock, sidebar: SidebarController) {
        self.container = container
        self.canvasHost = canvasHost
        self.tabBar = tabBar
        container.addLayoutGuide(floatArea)
        let gutter = ChromeMetrics.windowGutter
        let tabRoom = tabBar.widthAnchor.constraint(greaterThanOrEqualToConstant: TabChip.minWidth)
        tabRoom.priority = SidebarController.leadWidthPriority + 1
        NSLayoutConstraint.activate([
            canvasHost.leadingAnchor.constraint(equalTo: sidebar.edgeAnchor),
            canvasHost.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            tabRoom,
            dock.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -gutter),
            dock.centerYAnchor.constraint(equalTo: tabBar.chipBandCenterYAnchor),
            tabBar.trailingAnchor.constraint(equalTo: dock.leadingAnchor, constant: -ChromeMetrics.Spacing.s8),
            floatArea.leadingAnchor.constraint(equalTo: sidebar.canvasLeadingAnchor, constant: gutter),
            floatArea.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -gutter),
            floatArea.topAnchor.constraint(equalTo: canvasHost.topAnchor, constant: gutter),
            floatArea.bottomAnchor.constraint(equalTo: canvasHost.bottomAnchor, constant: -ChromeMetrics.footerGap),
        ])
        apply(GeneralConfig.current.tabBarPosition)
    }

    func apply(_ position: TabBarPosition) {
        NSLayoutConstraint.deactivate(pins)
        tabBar.position = position
        switch position {
        case .bottom:
            pins = [
                canvasHost.topAnchor.constraint(equalTo: container.topAnchor),
                canvasHost.bottomAnchor.constraint(equalTo: tabBar.topAnchor),
                tabBar.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                tabBar.heightAnchor.constraint(equalToConstant: TabBarView.height),
            ]
        case .top:
            pins = [
                tabBar.topAnchor.constraint(equalTo: container.topAnchor),
                tabBar.chipBandCenterYAnchor.constraint(
                    equalTo: container.topAnchor, constant: TabBarView.chipBandInset
                ),
                canvasHost.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
                canvasHost.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ]
        }
        NSLayoutConstraint.activate(pins)
    }
}
