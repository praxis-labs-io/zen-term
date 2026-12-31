#if DEBUG
    import AppKit

    enum GalleryRowMenu {
        static func section() -> GallerySection {
            let header = GalleryPaneHeaders.header(
                PaneHeader.Content(process: .shell, name: "Right-click or ⌃-click", path: nil))
            let long = GalleryPaneHeaders.header(
                PaneHeader.Content(process: .shell, name: "Right-click or ⌃-click", path: nil))
            let row = ListRow(ListRow.Content(title: "Right-click or ⌃-click")) {}
            NSLayoutConstraint.activate([
                row.widthAnchor.constraint(equalToConstant: ChromeMetrics.ControlWidth.list),
                row.heightAnchor.constraint(equalToConstant: ChromeMetrics.Height.control),
            ])
            return GallerySection(
                title: "RowMenu",
                rows: [
                    GallerySection.Row(
                        label: "At the pointer", samples: [opening(from: header) { .atPointer($0) }]),
                    GallerySection.Row(
                        label: "At the pointer, long title",
                        samples: [opening(titled: longTitle, from: long) { .atPointer($0) }]),
                    GallerySection.Row(
                        label: "Beside its row", samples: [opening(from: row) { _ in .besideAnchor }]),
                ])
        }

        private static let longTitle = "Switch to a workspace whose name runs past the widest a menu grows"

        private static func opening(
            titled title: String = "New Worktree…", from control: ControlView,
            at placement: @escaping (NSPoint) -> ListPopover.Placement
        ) -> ControlView {
            let menu = RowMenu()
            control.onSecondaryClick = { [weak control] point in
                guard let control else { return }
                menu.open(groups(first: title), from: control, placement: placement(point))
            }
            return control
        }

        private static func groups(first title: String) -> [[RowMenu.Item]] {
            [
                [
                    RowMenu.Item(title: title, shortcut: .command(.command(.createWorktree))) {},
                    RowMenu.Item(title: "Rename Workspace", shortcut: nil) {},
                ],
                [RowMenu.Item(title: "Close Workspace", shortcut: .command(.command(.closeWorkspace))) {}],
            ]
        }
    }
#endif
