import Foundation

// One `[Title]` section of `~/.config/zen-term/workspaces`.
public nonisolated struct Workspace: Equatable, Sendable {
    public enum Region: String, CaseIterable, Sendable { case main, right, bottom }

    public struct Tab: Equatable, Sendable {
        public var name: String?
        public var main: String?
        public var right: String?
        public var bottom: String?

        public init(name: String? = nil, main: String? = nil, right: String? = nil, bottom: String? = nil) {
            self.name = name
            self.main = main
            self.right = right
            self.bottom = bottom
        }

        public func command(in region: Region) -> String? {
            switch region {
            case .main: return main
            case .right: return right
            case .bottom: return bottom
            }
        }
    }

    public struct LaunchFocus: Equatable, Sendable {
        public var tab: Int
        public var region: Region

        public init(tab: Int, region: Region) {
            self.tab = tab
            self.region = region
        }

        public static let start = LaunchFocus(tab: 0, region: .main)
    }

    public let title: String
    public let path: URL
    public let tabs: [Tab]
    public let focus: LaunchFocus
    public let env: [String: String]
    public let carry: [String]

    public init(
        title: String, path: URL, tabs: [Tab], focus: LaunchFocus = .start, env: [String: String],
        carry: [String] = []
    ) {
        self.title = title
        self.path = path
        self.tabs = tabs.isEmpty ? [Tab()] : tabs
        self.focus = LaunchFocus(tab: min(max(focus.tab, 0), self.tabs.count - 1), region: focus.region)
        self.env = env
        self.carry = carry
    }
}
