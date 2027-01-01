import SwiftUI

struct RootView: View {
    @Environment(Companion.self) private var companion
    @Environment(Alerts.self) private var alerts
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if companion.bridge == nil {
                ConnectScreen()
            } else {
                ListScreen()
            }
        }
        .moves(with: companion.bridge)
        .task(id: companion.isLive && scenePhase != .background) {
            if companion.isLive, scenePhase != .background, let bridge = companion.bridge { await alerts.check(bridge) }
        }
        .task(id: Following(bridge: companion.bridge, isOnScreen: scenePhase != .background)) {
            if scenePhase != .background { await companion.follow() }
        }
    }

    private struct Following: Equatable {
        let bridge: Bridge?
        let isOnScreen: Bool
    }
}
