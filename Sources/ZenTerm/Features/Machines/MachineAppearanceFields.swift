import AppKit

final class MachineAppearanceFields {
    private let original: MachineAppearance
    private let id: String?
    let display = FieldBox(placeholder: "")
    let icon: IconPickerField
    private lazy var iconGroup = LabeledField(caption: SectionCaption("Icon"), control: icon)
    private lazy var displayGroup = LabeledField(caption: SectionCaption("Display Name"), control: display)
    var fields: [NSView] { [displayGroup, iconGroup] }
    var stops: [NSView] { [display.field, icon] }
    private var value: MachineAppearance {
        MachineAppearance(name: display.text.trimmingCharacters(in: .whitespacesAndNewlines), icon: icon.selected)
    }
    var isEdited: Bool { value != original }

    init(id: String?, name: String) {
        self.id = id
        original = MachineAppearance.load(id)
        let devices = IconCatalog.Section(
            title: "Machines",
            symbols: [
                "desktopcomputer", "laptopcomputer", "server.rack", "macmini",
                "display", "network", "briefcase", "house",
            ])
        icon = IconPickerField(selected: original.icon, leading: devices)
        display.setPlaceholder(name)
        display.setText(original.name)
        display.field.setAccessibilityLabel("Display Name")
        icon.setAccessibilityLabel("Icon")

    }

    func wire(move: @escaping (NSView, Int) -> Void, save: @escaping () -> Void) {
        display.onSubmit = save
        display.onEnter = save
        display.onTab = { [weak self] in if let self { move(display.field, 1) } }
        display.onBacktab = { [weak self] in if let self { move(display.field, -1) } }
        display.onArrowUp = display.onBacktab
        display.onArrowDown = display.onTab
        icon.onTab = { [weak self] in if let self { move(icon, 1) } }
        icon.onBacktab = { [weak self] in if let self { move(icon, -1) } }
        icon.onArrowUp = icon.onBacktab
        icon.onArrowDown = icon.onTab
    }

    func save() {
        if isEdited { value.save(id) }
    }
}
