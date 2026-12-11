#if DEBUG
    import AppKit

    enum GalleryMachineTiles {
        private static let names = [
            "omakase-pro", "omakase-air", "build-box", "studio", "nightly-sync", "pi-lab", "staging", "test-box",
            "render-farm", "archive",
        ]
        private static let badges: [Int: StateDot.State] = [1: .blocked, 3: .done]

        static func sections() -> [GallerySection] {
            let cases: [(label: String, count: Int, current: Int)] = [
                ("2 machines", 2, 0), ("3 machines", 3, 1), ("4 machines", 4, 3), ("5 machines", 5, 1),
                ("7 machines, on the first", 7, 0), ("8 machines", 8, 1), ("10 machines, on the last", 10, 9),
            ]
            return [
                GallerySection(
                    title: "MachineTileRow",
                    rows: cases.map {
                        GallerySection.Row(label: $0.label, samples: [row($0.count, current: $0.current)])
                    })
            ]
        }

        // Clicking a tile moves the current one, so each sample shows the switch as the sidebar does.
        private static func row(_ count: Int, current: Int) -> NSView {
            let all = MachineTileRow.Tile(
                choice: .all, name: MachineTileRow.allTitle, signature: "", badge: nil, isOffline: false)
            let tiles =
                [all]
                + names.prefix(count).enumerated().map { index, name in
                    MachineTileRow.Tile(
                        choice: .machine(name), name: name, signature: name, badge: badges[index], isOffline: false)
                }
            let row = MachineTileRow()
            row.render(tiles, current: tiles[current + 1].choice)
            row.onSelect = { [weak row] choice in row?.render(tiles, current: choice) }
            row.widthAnchor.constraint(equalToConstant: SidebarView.width - SidebarView.padding * 2).isActive = true
            return row
        }
    }
#endif
