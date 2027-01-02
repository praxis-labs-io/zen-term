import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(Alerts.self) private var alerts
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if model.bridge == nil {
                ConnectScreen()
            } else {
                ListScreen()
            }
        }
        .moves(with: model.bridge)
        .task(id: model.isLive && scenePhase != .background) {
            if model.isLive, scenePhase != .background, let bridge = model.bridge { await alerts.check(bridge) }
        }
        .task(id: Following(bridge: model.bridge, isOnScreen: scenePhase != .background)) {
            if scenePhase != .background { await model.follow() }
        }
    }

    private struct Following: Equatable {
        let bridge: Bridge?
        let isOnScreen: Bool
    }
}
