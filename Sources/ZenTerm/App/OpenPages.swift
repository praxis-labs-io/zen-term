import AppKit

// The web panes open across the app's windows, as a web pane's address list offers them.
@MainActor
enum OpenPages {
    static func outside(_ tab: TabController?, in windows: [WindowController]) -> [PageAddressList.OpenPage] {
        windows.flatMap { window in
            window.pages().compactMap { place -> PageAddressList.OpenPage? in
                guard let controller = window.controller(place.tab), controller !== tab else { return nil }
                let workspace = window.workspaceID(of: place.tab).flatMap { window.listing(of: $0) }
                let page = place.page.page
                return PageAddressList.OpenPage(
                    token: place.page.token, title: page.title, url: page.url, file: page.source,
                    contentType: page.contentType, favicon: page.favicon,
                    workspace: workspace?.title ?? "", folder: controller.openedCWD)
            }
        }
    }

    static func focus(_ token: Int, in windows: [WindowController]) {
        for window in windows {
            guard let place = window.page(token: token) else { continue }
            window.focusPage(token, in: place.tab)
            if !window.window.isKeyWindow { window.window.makeKeyAndOrderFront(nil) }
            return
        }
    }
}
