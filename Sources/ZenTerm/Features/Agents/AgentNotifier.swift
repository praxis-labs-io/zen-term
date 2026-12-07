import AppKit
import TabKit
import UserNotifications

/// Keyed by `(windowID, tabID)` because a `TabID` is unique only within its window. An agent that asks while no window
/// is open is keyed by its server terminal's address instead, which outlasts every window.
final class AgentNotifier: NSObject {
    static let shared = AgentNotifier()

    enum Target: Equatable {
        case tab(windowID: Int, tabID: TabID)
        case terminal(String)
    }

    var onActivate: ((Target) -> Void)?

    /// A `.app` check, not a bundle id: `UNUserNotificationCenter.current()` throws in the xctest host.
    private let isBundled = Bundle.main.bundleURL.pathExtension == "app"

    private var isAuthorized = false

    #if DEBUG
        enum Request: Equatable {
            case notify(Target)
            case clear(Target)
        }

        var recordForTesting: ((Request) -> Void)?
    #endif

    private override init() { super.init() }

    static func shouldPushNotification(appActive: Bool, enabled: Bool) -> Bool {
        !appActive && enabled
    }

    func installDelegate() {
        guard isBundled else { return }
        UNUserNotificationCenter.current().delegate = self
    }

    func notify(windowID: Int, tabID: TabID, title: String, body: String) {
        notify(.tab(windowID: windowID, tabID: tabID), title: title, body: body)
    }

    func clear(windowID: Int, tabID: TabID) {
        clear(.tab(windowID: windowID, tabID: tabID))
    }

    func notify(_ target: Target, title: String, body: String) {
        #if DEBUG
            recordForTesting?(.notify(target))
        #endif
        guard isBundled else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = target.userInfo
        let request = UNNotificationRequest(identifier: target.identifier, content: content, trigger: nil)
        withAuthorization { granted in
            guard granted, !NSApp.isActive else { return }
            UNUserNotificationCenter.current().add(request)
        }
    }

    func clear(_ target: Target) {
        #if DEBUG
            recordForTesting?(.clear(target))
        #endif
        guard isBundled else { return }
        let id = [target.identifier]
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: id)
        center.removePendingNotificationRequests(withIdentifiers: id)
    }

    private func withAuthorization(_ completion: @escaping (Bool) -> Void) {
        if isAuthorized {
            completion(true)
            return
        }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            let resolve: (Bool) -> Void = { granted in
                DispatchQueue.main.async {
                    if granted { self.isAuthorized = true }
                    completion(granted)
                }
            }
            switch settings.authorizationStatus {
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in resolve(granted) }
            case .authorized, .provisional, .ephemeral:
                resolve(true)
            case .denied:
                resolve(false)
            @unknown default:
                resolve(false)
            }
        }
    }
}

extension AgentNotifier: UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
            let target = Target(userInfo: response.notification.request.content.userInfo)
        {
            DispatchQueue.main.async { [weak self] in self?.onActivate?(target) }
        }
        completionHandler()
    }
}

extension AgentNotifier.Target {
    init?(userInfo: [AnyHashable: Any]) {
        if let address = userInfo["terminal"] as? String {
            self = .terminal(address)
        } else if let windowID = userInfo["windowID"] as? Int, let raw = userInfo["tabID"] as? Int {
            self = .tab(windowID: windowID, tabID: TabID(raw))
        } else {
            return nil
        }
    }

    var userInfo: [AnyHashable: Any] {
        switch self {
        case .tab(let windowID, let tabID): return ["windowID": windowID, "tabID": tabID.raw]
        case .terminal(let address): return ["terminal": address]
        }
    }

    var identifier: String {
        switch self {
        case .tab(let windowID, let tabID): return "\(windowID).\(tabID.raw)"
        case .terminal(let address): return "terminal.\(address)"
        }
    }
}
