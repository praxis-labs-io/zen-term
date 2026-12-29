import AppKit
import TerminalKit

final class SettingsTerminalSection: SettingsFormSection {
    override var landing: SettingsLanding { .terminal }
    override var rows: [SettingsRowDescription] { Self.rowDescriptions }
    static let rowDescriptions: [SettingsRowDescription] = [
        .init(name: "Font family", group: "Font", settingKey: "font-family", focusKey: "font-family"),
        .init(name: "Font size", group: "Font", settingKey: "font-size", focusKey: "font-size"),
        .init(name: "Thicken", group: "Font", settingKey: "font-thicken", focusKey: "font-thicken"),
        .init(
            name: "Background alpha", group: "Background", settingKey: "background-alpha", focusKey: "background-alpha"),
        .init(name: "Style", group: "Cursor", settingKey: "cursor-style", focusKey: "cursor-style"),
        .init(name: "Blink", group: "Cursor", settingKey: "cursor-style-blink", focusKey: "cursor-style-blink"),
        .init(name: "Thickness", group: "Cursor", settingKey: "cursor-thickness", focusKey: "cursor-thickness"),
        .init(
            name: "Cursor shader", description: "GPU intensive", group: "Cursor", settingKey: "cursor-shader",
            focusKey: "cursor-shader"),
        .init(
            name: "Option as Alt", group: "Input", settingKey: "macos-option-as-alt", focusKey: "macos-option-as-alt"),
        .init(name: "Scroll speed", group: "Input", settingKey: "scroll-multiplier", focusKey: "scroll-multiplier"),
        .init(
            name: "Shell", description: "Applies to new tabs", group: "Shell", settingKey: "shell", focusKey: "shell"),
        .init(
            name: "Shell args", description: "Applies to new tabs", group: "Shell", settingKey: "shell-args",
            focusKey: "shell-args"),
        .init(
            name: "Start directory", description: "Applies to new tabs and windows", group: "Shell",
            settingKey: "tab-inherit-cwd", focusKey: "tab-inherit-cwd"),
        .init(
            name: "Start in workspace folder", description: "New tabs in configured workspaces", group: "Shell",
            settingKey: "tab-workspace-cwd", focusKey: "tab-workspace-cwd"),
    ]
    override var footerHint: String? { "Shell changes apply to new tabs" }

    private static let cursorStyles: [TerminalBehavior.CursorStyle] = [.block, .bar, .underline]

    private var installedFontFamilies: [String] = []
    private var fontChoices: [FontFamilyCatalog.Choice] = []
    private weak var fontDropdown: Dropdown?
    private var shaderTokens: [String?] = []
    private weak var shaderDropdown: Dropdown?
    private weak var fontPreview: SettingsFontPreview?

    override func populate() {
        let preview = SettingsFontPreview()
        fontPreview = preview
        addGroup("Font", preview: preview) {
            self.addFontFamilyRow()
            self.addStepperRow(
                key: "font-size", caption: "Font size", blurb: nil,
                range: Double(SessionFontSize.range.lowerBound)...Double(SessionFontSize.range.upperBound), step: 1,
                unit: "pt", read: { Double($0.fontSize) })
            self.addToggleRow(key: "font-thicken", caption: "Thicken", blurb: nil, read: { $0.fontThicken })
        }

        addGroup("Background") {
            self.addStepperRow(
                key: "background-alpha", caption: "Background alpha", blurb: nil,
                range: 0...100, step: 1, unit: "%", read: { SettingsNumberConversion.percent($0.backgroundAlpha) },
                writeValue: { LayoutFormat.number(CGFloat(SettingsNumberConversion.fraction($0))) })
        }
        addGroup("Cursor") {
            self.addSegmentedRow(
                key: "cursor-style", caption: "Style", blurb: nil,
                options: ["Block", "Bar", "Underline"], read: { Self.cursorStyleIndex($0) },
                token: { LayoutFormat.cursorStyleToken(Self.cursorStyles[$0]) })
            self.addToggleRow(key: "cursor-style-blink", caption: "Blink", blurb: nil, read: { $0.cursorBlink })
            self.addStepperRow(
                key: "cursor-thickness", caption: "Thickness", blurb: nil,
                range: 1...12, step: 1, unit: "px", read: { Double($0.cursorThickness) }, integer: true)
            self.addShaderRow()
        }
        addGroup("Input") {
            self.addToggleRow(
                key: "macos-option-as-alt", caption: "Option as Alt", blurb: nil, read: { $0.optionAsAlt })
            self.addStepperRow(
                key: "scroll-multiplier", caption: "Scroll speed", blurb: nil,
                range: 0.1...10, step: 0.1, unit: "x", read: { $0.scrollMultiplier })
        }
        addGroup("Shell") {
            self.addTextRow(
                key: "shell", caption: "Shell", blurb: "Applies to new tabs", placeholder: "login shell",
                read: { $0.shell ?? "" }, width: ChromeMetrics.ControlWidth.text)
            self.addTextRow(
                key: "shell-args", caption: "Shell args", blurb: "Applies to new tabs",
                placeholder: "optional", read: { LayoutFormat.joinArgs($0.shellArgs) },
                width: ChromeMetrics.ControlWidth.text)
            self.addSegmentedRow(
                key: "tab-inherit-cwd", caption: "Start directory",
                blurb: "Applies to new tabs and windows",
                options: ["Home", "Current Pane"], read: { $0.tabInheritCWD ? 1 : 0 },
                token: { LayoutFormat.boolToken($0 == 1) },
                keeping: { ["tab-workspace-cwd": LayoutFormat.boolToken($0.tabStartsInWorkspace)] })
            self.addToggleRow(
                key: "tab-workspace-cwd", caption: "Start in workspace folder",
                blurb: "New tabs in configured workspaces", read: { $0.tabStartsInWorkspace })
        }
    }

    override func reapplyTheme() {
        super.reapplyTheme()
        fontPreview?.reapplyTheme()
    }

    /// Static so the stored read closure doesn't retain the section.
    private static func cursorStyleIndex(_ c: GeneralConfig) -> Int {
        cursorStyles.firstIndex(of: c.cursorStyle) ?? 0
    }

    private func addFontFamilyRow() {
        registerScalarKey("font-family")
        let dropdown = Dropdown(items: [], selectedIndex: 0, maxListWidth: ChromeMetrics.Modal.compact) {
            [weak self] index in self?.selectFontFamily(index)
        }
        dropdown.setAccessibilityLabel("Font family")
        fontDropdown = dropdown
        refreshFontFamilyRow()

        addCustomRow(
            key: "font-family", caption: "Font family", description: nil,
            control: dropdown, focusStop: dropdown, width: ChromeMetrics.ControlWidth.fontFamily,
            refresh: { [weak self] in self?.refreshFontFamilyRow() })

        Task { [weak self] in
            let families = await FontFamilyCatalog.installedMonospaced()
            guard let self else { return }
            self.installedFontFamilies = families
            self.refreshFontFamilyRow()
        }
    }

    private func refreshFontFamilyRow() {
        let current = GeneralConfig.current.fontName
        let highlighted = fontDropdown.flatMap { dropdown in
            fontChoices.indices.contains(dropdown.list.highlighted)
                ? fontChoices[dropdown.list.highlighted].family : nil
        }
        fontChoices = FontFamilyCatalog.choices(
            installed: installedFontFamilies, current: current, builtIn: GeneralConfig.builtIn.fontName,
            resolves: { NSFont(name: $0, size: NSFont.systemFontSize) != nil })
        let selected = FontFamilyCatalog.index(of: current, in: fontChoices)
        let items = fontChoices.enumerated().map { index, choice in
            DropdownItem(title: choice.family, group: nil, note: choice.note, isSelected: index == selected)
        }
        fontDropdown?.setItems(items, selectedIndex: selected)
        fontDropdown?.reloadOpenList(keeping: fontChoices.firstIndex { $0.family == highlighted })
    }

    private func selectFontFamily(_ index: Int) {
        guard fontChoices.indices.contains(index) else { return }
        let family = fontChoices[index].family
        writeOrRemove("font-family", family == GeneralConfig.builtIn.fontName ? nil : family, row: "font-family")
    }

    private func addShaderRow() {
        registerScalarKey("cursor-shader")
        shaderTokens = [nil] + ShaderCatalog.bundled.map { $0.token }
        let selected = currentShaderIndex()
        let dropdown = Dropdown(items: shaderItems(selected: selected), selectedIndex: selected) {
            [weak self] index in self?.selectShader(index)
        }
        shaderDropdown = dropdown

        addCustomRow(
            key: "cursor-shader", caption: "Cursor shader", description: "GPU intensive",
            control: dropdown, focusStop: dropdown, width: ChromeMetrics.ControlWidth.list,
            refresh: { [weak self] in self?.refreshShaderRow() })
    }

    private func shaderItems(selected: Int) -> [DropdownItem] {
        shaderTokens.enumerated().map { index, token in
            DropdownItem(
                title: token.map { ShaderCatalog.displayName(for: $0) } ?? "Off",
                group: nil, note: nil, isSelected: index == selected)
        }
    }

    private func currentShaderIndex() -> Int {
        shaderTokens.firstIndex(of: Self.currentShaderToken()) ?? 0
    }

    private func selectShader(_ index: Int) {
        guard shaderTokens.indices.contains(index) else { return }
        if let token = shaderTokens[index] {
            write("cursor-shader", token, row: "cursor-shader")
        } else {
            writeOrRemove("cursor-shader", nil, row: "cursor-shader")
        }
    }

    private func refreshShaderRow() {
        let selected = currentShaderIndex()
        shaderDropdown?.setItems(shaderItems(selected: selected), selectedIndex: selected)
    }

    private static func currentShaderToken() -> String? {
        GeneralConfig.current.cursorShader.map {
            URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent
        }
    }
}
