#if DEBUG
    import Foundation

    // ZENTERM_FAKE_MACHINES=n adds n machines to the sidebar alone, so a dev build shows its tile row with none connected.
    enum SidebarFakeMachines {
        private static let names = [
            "omakase-air", "build-box", "studio", "nightly-sync", "pi-lab", "staging", "test-box", "render-farm",
            "archive",
        ]
        private static let badges: [StateDot.State?] = [.blocked, nil, .done]

        static var requested: Int {
            Int(ProcessInfo.processInfo.environment["ZENTERM_FAKE_MACHINES"] ?? "").map { min(max(0, $0), names.count) }
                ?? 0
        }

        static func adding(to heads: [SidebarSectionItem]) -> [SidebarSectionItem] {
            guard requested > 0 else { return heads }
            let real =
                heads.count == 1 && heads[0].machine == nil
                ? [
                    SidebarSectionItem(
                        machine: nil, title: SidebarSectionItem.thisMacName, foldKey: nil, isFolded: false,
                        state: nil, addsWorkspace: true, notice: nil, action: nil, rows: [])
                ] : heads
            return real
                + names.prefix(requested).map { name in
                    SidebarSectionItem(
                        machine: "fake-\(name)", title: name, foldKey: nil, isFolded: false, state: nil,
                        addsWorkspace: false, notice: nil, action: nil, rows: [])
                }
        }

        static func badge(of machine: String?) -> StateDot.State? {
            guard let machine, let index = names.firstIndex(where: { "fake-\($0)" == machine }) else { return nil }
            return badges[index % badges.count]
        }
    }
#endif
