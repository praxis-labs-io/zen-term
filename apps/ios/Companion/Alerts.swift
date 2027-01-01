import CryptoKit
import UIKit
import UserNotifications

/// Alerts for this phone: whether to offer them, and the agent a tapped one is about.
@MainActor @Observable
final class Alerts: NSObject {
    static let shared = Alerts()

    private(set) var isOffered = false
    /// Whether this phone's settings keep an alert from showing when it comes.
    private(set) var isHidden = false
    /// Why alerts are not on, after a person asked for them.
    private(set) var refusal: String?
    /// The agent of the alert that was tapped, until its screen opens.
    private(set) var tapped: AlertedAgent?
    /// The agent on screen, which needs no alert.
    var watched: String?

    private var bridge: Bridge?
    private let readSettings: () async -> AlertSettings
    private static let keptName = "nameAtApple"

    init(readSettings: @escaping () async -> AlertSettings = AlertSettings.ofThisPhone) {
        self.readSettings = readSettings
    }

    /// Run each time the app comes to the screen and the bridge answers. Apple can give a phone another name, and a person
    /// can change the phone's settings meanwhile.
    func check(_ bridge: Bridge) async {
        self.bridge = bridge
        guard let isOn = try? await bridge.sendsAppAlerts() else { return }
        guard isOn else {
            isOffered = false
            isHidden = false
            return
        }
        let settings = await readSettings()
        isOffered = settings.status == .notDetermined
        isHidden = settings.hidesAlerts
        if !isOffered, settings.status != .denied {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    func allow() async {
        do {
            let isAllowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            isOffered = false
            isHidden = !isAllowed
            if isAllowed { UIApplication.shared.registerForRemoteNotifications() }
        } catch {
            refusal = "Alerts did not turn on. \(error.localizedDescription)"
        }
    }

    func named(_ device: Data) async {
        let name = device.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(name, forKey: Self.keptName)
        do {
            try await bridge?.allowAlerts(on: name)
            refusal = nil
        } catch {
            refusal = "Your Mac did not take this phone for alerts. Open ZenTerm again to retry."
        }
    }

    /// Ends this phone's alerts at Apple, which works while the Mac is away, and has the bridge forget the phone when it
    /// answers.
    func end(on bridge: Bridge) async {
        self.bridge = nil
        isOffered = false
        isHidden = false
        refusal = nil
        UIApplication.shared.unregisterForRemoteNotifications()
        guard let name = UserDefaults.standard.string(forKey: Self.keptName) else { return }
        try? await bridge.endAlerts(on: name)
    }

    func failed(_ error: Error) {
        refusal = "Apple did not turn on alerts. \(error.localizedDescription)"
    }

    /// The row a tapped alert is about, once, when the list `bridge` sent holds it.
    func opened(in list: RunningList?, from bridge: Bridge?) -> Row? {
        guard let tapped, let bridge else { return nil }
        guard let row = list?.rows.first(where: { tapped.isAbout($0.address, bridge) }) else { return nil }
        self.tapped = nil
        return row
    }

    private func isWatching(_ agent: AlertedAgent) -> Bool {
        guard let bridge, let watched else { return false }
        return agent.isAbout(watched, bridge)
    }
}

// The async forms of these answer off the main thread, and UIKit stops the app for it.
extension Alerts: @MainActor UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler show: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        show(AlertedAgent(notification).map(isWatching) == true ? [] : [.banner, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler done: @escaping () -> Void
    ) {
        tapped = AlertedAgent(response.notification)
        done()
    }
}

struct AlertSettings {
    let status: UNAuthorizationStatus
    /// Whether an alert is turned off, goes to Notification Center alone, or waits for a summary.
    let hidesAlerts: Bool

    static func ofThisPhone() async -> Self {
        let now = await UNUserNotificationCenter.current().notificationSettings()
        let isQuiet = now.alertStyle == .none && now.lockScreenSetting != .enabled
        return .init(
            status: now.authorizationStatus,
            hidesAlerts: now.authorizationStatus == .denied || now.scheduledDeliverySetting == .enabled
                || (now.authorizationStatus == .authorized && isQuiet))
    }
}

/// Which agent an alert is about. Apple can read an alert, so it holds a keyed hash of the address and not the address.
struct AlertedAgent: Equatable, Sendable {
    private let id: String

    init?(_ notification: UNNotification) {
        guard let id = notification.request.content.userInfo["agent"] as? String else { return nil }
        self.id = id
    }

    func isAbout(_ address: String, _ bridge: Bridge) -> Bool {
        let key = SymmetricKey(data: Data(bridge.token.utf8))
        let hash = HMAC<SHA256>.authenticationCode(for: Data(address.utf8), using: key)
        return hash.map { String(format: "%02x", $0) }.joined() == id
    }
}
