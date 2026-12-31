#if DEBUG
    import AppKit

    enum GalleryPickers {
        static let width: CGFloat = 220

        static func sections() -> [GallerySection] {
            [
                listRows(), focusRows(), dropdowns(), segmentedControls(), toggleSwitches(), colorSwatches(),
                GalleryPopoverForm.section(),
            ]
        }

        static func liveDropdown() -> Dropdown {
            let chrome = Theme.current.chrome
            let selected = 2
            let roles: [(String, NSColor, String?)] = [
                ("Accent", chrome.accent.nsColor, "Swatch"),
                ("Info", chrome.info.nsColor, nil),
                ("Positive", chrome.positive.nsColor, "Selected"),
                ("Warning", chrome.warning.nsColor, nil),
            ]
            var items = roles.enumerated().map { index, role in
                DropdownItem(
                    title: role.0, group: "With swatch", note: role.2, isSelected: index == selected,
                    leading: .swatch(role.1))
            }
            items += [
                DropdownItem(title: "With note", group: "Plain", note: "Note", isSelected: false),
                DropdownItem(title: "No note", group: "Plain", note: nil, isSelected: false),
            ]
            return sized(Dropdown(items: items, selectedIndex: selected) { _ in })
        }

        static func liveCheckboxDropdown() -> CheckboxDropdown {
            sized(CheckboxDropdown(title: "3 of 5 shown", items: checkboxItems()) { _ in })
        }

        private static func checkboxItems() -> [CheckboxDropdownItem] {
            [
                CheckboxDropdownItem(title: "Checked", isChecked: true),
                CheckboxDropdownItem(title: "Unchecked", isChecked: false),
                CheckboxDropdownItem(title: "With note", isChecked: true, note: "Note"),
                CheckboxDropdownItem(title: "Unchecked with note", isChecked: false, note: "Note"),
            ]
        }

        private static func listRows() -> GallerySection {
            let row = { (content: ListRow.Content) in sized(ListRow(content) {}) }
            let highlighted = row(ListRow.Content(title: "Keyboard cursor"))
            highlighted.isHighlighted = true
            let focused = row(ListRow.Content(title: "Focused"))
            focused.setKeyboardFocus(true)
            let current = row(ListRow.Content(title: "Workspaces"))
            current.isCurrent = true
            return GallerySection(
                title: "ListRow",
                rows: [
                    GallerySection.Row(label: "Rest", samples: [row(ListRow.Content(title: "Title"))]),
                    GallerySection.Row(label: "Keyboard cursor", samples: [highlighted]),
                    GallerySection.Row(label: "Focused", samples: [focused]),
                    GallerySection.Row(
                        label: "Current", samples: [row(ListRow.Content(title: "Selected", trailing: .check)), current]),
                    GallerySection.Row(
                        label: "Subtitle",
                        samples: [
                            row(ListRow.Content(title: "zen-term", subtitle: "~/Dev/zen-term")),
                            row(
                                ListRow.Content(
                                    title: "Claude Code", subtitle: "Can't write to ~/.claude", subtitleIsWarning: true)
                            ),
                        ]),
                    GallerySection.Row(
                        label: "Icon on the title line",
                        samples: [
                            row(
                                ListRow.Content(
                                    title: "Review x.swift", subtitle: "zen-term", leading: .symbol("terminal"),
                                    leadingOnTitleLine: true))
                        ]),
                    GallerySection.Row(
                        label: "Nested",
                        samples: [
                            row(
                                ListRow.Content(
                                    title: "feature/zen-677", leading: .symbol("arrow.branch"), nesting: .indented)
                            )
                        ]),
                    GallerySection.Row(
                        label: "Icon and note",
                        samples: [row(ListRow.Content(title: "main", note: "Note", leading: .symbol("arrow.branch")))]),
                    GallerySection.Row(
                        label: "Title suffix",
                        samples: [
                            row(ListRow.Content(title: "zen-term", titleSuffix: "Current", leading: .symbol("folder")))
                        ]),
                    GallerySection.Row(
                        label: "Title accessory",
                        samples: [
                            sized(
                                ListRow(
                                    ListRow.Content(
                                        title: "zen-term", titleSuffix: "Current", leading: .symbol("folder")),
                                    titleAccessory: AppButton(variant: .quietLink, arrow: .folded)
                                ) {})
                        ]),
                    GallerySection.Row(
                        label: "Swatch",
                        samples: [
                            row(ListRow.Content(title: "Accent", leading: .swatch(Theme.current.chrome.accent.nsColor)))
                        ]),
                    GallerySection.Row(
                        label: "Keycap", samples: [row(ListRow.Content(title: "Close", trailing: .keycap("⌘⌃W")))]),
                    GallerySection.Row(
                        label: "Destructive",
                        samples: [row(ListRow.Content(title: "Remove", trailing: .keycap("⌘⇧⌫"), isDestructive: true))]),
                    GallerySection.Row(
                        label: "Receding",
                        samples: [row(ListRow.Content(title: "Unchecked", leading: .symbol("terminal"), ink: .muted))]
                    ),
                ])
        }

        private static func focusRows() -> GallerySection {
            let nav = { sized(NavRow(title: "General") {}) }
            let waiting = { (state: AttentionTone) -> ListRow in
                let row = NavRow(title: "zen-term", variant: .leading(.workspace)) {}
                row.setAgentState(state)
                return sized(row)
            }
            let settings = { sized(SettingsFocusRow(ListRow.Content(title: "api-server", subtitle: "~/Dev/api"))) }
            let jump = { sized(SidebarJumpRow(ListRow.Content(title: "zen-term"), tooltip: "Jump") {}) }
            let focused = { (row: ListRow) -> ListRow in
                row.setKeyboardFocus(true)
                return row
            }
            return GallerySection(
                title: "NavRow, SettingsFocusRow and SidebarJumpRow",
                rows: [
                    GallerySection.Row(label: "NavRow", samples: [nav(), focused(nav())]),
                    GallerySection.Row(label: "Agent waiting, done", samples: [waiting(.blocked), waiting(.done)]),
                    GallerySection.Row(label: "SettingsFocusRow", samples: [settings(), focused(settings())]),
                    GallerySection.Row(label: "SidebarJumpRow", samples: [jump(), focused(jump())]),
                ])
        }

        private static func dropdowns() -> GallerySection {
            let plain = Dropdown(
                items: [
                    DropdownItem(title: "Rosé Pine", group: nil, note: nil, isSelected: true),
                    DropdownItem(title: "Nord", group: nil, note: nil, isSelected: false),
                ],
                selectedIndex: 0
            ) { _ in }
            let swatch = Dropdown(
                items: [
                    DropdownItem(
                        title: "Accent", group: nil, note: nil, isSelected: true,
                        leading: .swatch(Theme.current.chrome.accent.nsColor))
                ],
                selectedIndex: 0
            ) { _ in }
            let focused = Dropdown(
                items: [DropdownItem(title: "Rosé Pine", group: nil, note: nil, isSelected: true)], selectedIndex: 0
            ) { _ in }
            focused.forceFocusForGallery()
            let checkbox = CheckboxDropdown(title: "3 of 5 shown", items: checkboxItems()) { _ in }
            let focusedCheckbox = CheckboxDropdown(title: "3 of 5 shown", items: checkboxItems()) { _ in }
            focusedCheckbox.forceFocusForGallery()
            let lead = { (worktree: String?) -> CollapsedSidebarLead in
                let lead = CollapsedSidebarLead()
                lead.setWorkspaceName("zen-term", worktree: worktree)
                lead.setItems([
                    SidebarRowItem(
                        id: .ghost("zen-term"), variant: .leading(.workspace), name: "zen-term", detail: nil,
                        number: 1, isActive: true, actions: [[.newWorktree]]),
                    SidebarRowItem(
                        id: .ghost("polish-pass"), variant: .nested(.workspaceWorktree), name: "polish-pass",
                        detail: nil, number: 2, isActive: false, actions: []),
                ])
                lead.widthAnchor.constraint(equalToConstant: lead.contentWidth).isActive = true
                return lead
            }
            let hoveredLead = lead(nil)
            hoveredLead.setHovered(true)
            return GallerySection(
                title: "Dropdown, CheckboxDropdown and the plain anchor",
                rows: [
                    GallerySection.Row(label: "Dropdown rest", samples: [sized(plain)]),
                    GallerySection.Row(label: "Dropdown swatch", samples: [sized(swatch)]),
                    GallerySection.Row(label: "Dropdown focused", samples: [sized(focused)]),
                    GallerySection.Row(label: "Checkbox rest", samples: [sized(checkbox)]),
                    GallerySection.Row(label: "Checkbox focused", samples: [sized(focusedCheckbox)]),
                    GallerySection.Row(label: "Plain anchor", samples: [lead(nil), lead("polish-pass")]),
                    GallerySection.Row(label: "Plain anchor hover", samples: [hoveredLead]),
                ])
        }

        private static func segmentedControls() -> GallerySection {
            let options = ["Off", "Auto", "On"]
            let hover = SegmentedControl(options: options) { _ in }
            hover.forceHoverForGallery(segment: 2)
            let selected = SegmentedControl(options: options) { _ in }
            selected.setSelection(1)
            let focused = SegmentedControl(options: options) { _ in }
            focused.forceFocusForGallery()
            let disabled = SegmentedControl(options: options) { _ in }
            disabled.isEnabled = false
            let filling = sized(SegmentedControl(options: ["This Mac", "Mac and Display"], fillsWidth: true) { _ in })
            return GallerySection(
                title: "SegmentedControl",
                rows: [
                    GallerySection.Row(label: "Rest", samples: [SegmentedControl(options: options) { _ in }]),
                    GallerySection.Row(label: "Hover", samples: [hover]),
                    GallerySection.Row(label: "Selected", samples: [selected]),
                    GallerySection.Row(label: "Focused", samples: [focused]),
                    GallerySection.Row(label: "Disabled", samples: [disabled]),
                    GallerySection.Row(label: "Fills width", samples: [filling]),
                ])
        }

        private static func colorSwatches() -> GallerySection {
            let chrome = Theme.current.chrome
            let colors = [
                ColorSwatch(name: "Accent", color: chrome.accent.nsColor),
                ColorSwatch(name: "Info", color: chrome.info.nsColor),
                ColorSwatch(name: "Positive", color: chrome.positive.nsColor),
                ColorSwatch(name: "Warning", color: chrome.warning.nsColor),
                ColorSwatch(name: "Foreground", color: chrome.foreground.nsColor),
            ]
            let visible = ColorSwatchPicker(
                swatches: colors, selectedName: "Positive", hiddenNames: ["Warning", "Foreground"]
            ) { _ in }
            let hidden = ColorSwatchPicker(
                swatches: colors, selectedName: "Foreground", hiddenNames: ["Warning", "Foreground"]
            ) { _ in }
            return GallerySection(
                title: "ColorSwatchPicker",
                rows: [
                    GallerySection.Row(label: "Visible selection", samples: [visible]),
                    GallerySection.Row(label: "Selection behind More", samples: [hidden]),
                ])
        }

        private static func toggleSwitches() -> GallerySection {
            let hover = ToggleSwitch { _ in }
            hover.forceHoverForGallery()
            let focusedOff = ToggleSwitch { _ in }
            focusedOff.forceFocusForGallery()
            let focusedOn = ToggleSwitch(isOn: true) { _ in }
            focusedOn.forceFocusForGallery()
            let disabledOff = ToggleSwitch { _ in }
            disabledOff.isEnabled = false
            let disabledOn = ToggleSwitch(isOn: true) { _ in }
            disabledOn.isEnabled = false
            return GallerySection(
                title: "ToggleSwitch",
                rows: [
                    GallerySection.Row(label: "Off", samples: [ToggleSwitch { _ in }]),
                    GallerySection.Row(label: "On", samples: [ToggleSwitch(isOn: true) { _ in }]),
                    GallerySection.Row(label: "Hover", samples: [hover]),
                    GallerySection.Row(label: "Focused", samples: [focusedOff, focusedOn]),
                    GallerySection.Row(label: "Disabled", samples: [disabledOff, disabledOn]),
                ])
        }

        private static func sized<View: NSView>(_ view: View) -> View {
            view.widthAnchor.constraint(equalToConstant: width).isActive = true
            return view
        }
    }
#endif
