#if DEBUG
    import AppKit

    enum GallerySettings {
        static func sections() -> [GallerySection] {
            let group = SettingsGroup(title: "Appearance")
            let toggle = ToggleSwitch(isOn: true, onChange: { _ in })
            let row = LayoutRow(
                caption: "Window buttons", description: "Show controls in the title bar", control: toggle,
                controlWidth: nil, minimumControlHeight: ChromeMetrics.Height.settingsRow)
            group.contentStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: group.contentStack.widthAnchor).isActive = true
            group.widthAnchor.constraint(
                equalToConstant: ChromeMetrics.Modal.standard
                    - ChromeMetrics.Spacing.modalInsets.left - ChromeMetrics.Spacing.modalInsets.right
            ).isActive = true
            let empty = SettingsEmptyState(
                symbol: "folder",
                title: "Add your first workspace",
                message: "Add a folder with its own layout for quick access.",
                onAdd: {})
            let width = ChromeMetrics.ControlWidth.text + ChromeMetrics.Spacing.s32
            empty.widthAnchor.constraint(equalToConstant: width).isActive = true
            return [
                GallerySection(
                    title: "SettingsGroup",
                    rows: [GallerySection.Row(label: "Grouped rows", samples: [group])]),
                GallerySection(
                    title: "SettingsEmptyState",
                    rows: [GallerySection.Row(label: "Empty list", samples: [empty])]),
            ]
        }
    }
#endif
