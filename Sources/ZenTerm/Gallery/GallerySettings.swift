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
            return [
                GallerySection(
                    title: "SettingsGroup",
                    rows: [GallerySection.Row(label: "Grouped rows", samples: [group])])
            ]
        }
    }
#endif
