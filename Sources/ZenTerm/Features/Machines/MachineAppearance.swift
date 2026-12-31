import Foundation
import TerminalKit
import ZenTermCore

struct MachineAppearance: Equatable {
    static let didChange = Notification.Name("ZenTerm.machineAppearanceDidChange")
    var name: String
    var icon: String

    func title(_ fallback: String) -> String { name.isEmpty ? fallback : name }

    static func remember(_ add: MachineAdd, added: AddedMachine, defaults: UserDefaults = .standard) {
        guard let id = added.id, !id.isEmpty, let name = add.name, name != added.name else { return }
        var appearance = load(id, defaults: defaults)
        appearance.name = name
        appearance.save(id, defaults: defaults)
    }

    static func title(of machine: TerminalKit.Machine) -> String {
        GeneralConfig.current.machineTiles ? load(machine.id).title(machine.name) : machine.name
    }

    private static func key(_ id: String?) -> String { "machineAppearance." + (id ?? "this-mac") }

    static func load(_ id: String?, defaults: UserDefaults = .standard) -> Self {
        let values = defaults.dictionary(forKey: key(id))
        return Self(
            name: values?["name"] as? String ?? "",
            icon: values?["icon"] as? String ?? (id == nil ? "laptopcomputer" : "desktopcomputer"))
    }

    func save(_ id: String?, defaults: UserDefaults = .standard) {
        defaults.set(["name": name, "icon": icon], forKey: Self.key(id))
        NotificationCenter.default.post(name: Self.didChange, object: defaults)
    }
}
