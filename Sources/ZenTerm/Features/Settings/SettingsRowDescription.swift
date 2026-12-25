import Foundation

enum SettingsRowAvailability: Equatable {
    case always
    case conditional
}

struct SettingsRowDescription: Equatable {
    let name: String
    let description: String?
    let group: String
    let settingKey: String?
    let focusKey: String
    let availability: SettingsRowAvailability

    init(
        name: String, description: String? = nil, group: String, settingKey: String? = nil, focusKey: String,
        availability: SettingsRowAvailability = .always
    ) {
        self.name = name
        self.description = description
        self.group = group
        self.settingKey = settingKey
        self.focusKey = focusKey
        self.availability = availability
    }

    var controlKey: String { focusKey }
}

typealias SettingsRow = SettingsRowDescription
