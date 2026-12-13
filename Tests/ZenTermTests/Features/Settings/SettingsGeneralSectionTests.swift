import AppKit
import XCTest
import ZenTermTestSupport

@testable import AgentSetup
@testable import ZenTerm

final class SettingsGeneralSectionTests: WindowTestCase {
    private var tempRoot: URL!
    private var section: SettingsFormSection?
    private var hostWindow: NSWindow?

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-general-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        ConfigLoader.defaultRootOverrideForTesting = tempRoot
        ClaudeCodeSetup.configRootOverrideForTesting = tempRoot.appendingPathComponent("claude")
        ClaudeCodeSetup.filesOverrideForTesting = ClaudeSetupFiles(
            skill: Data("skill".utf8), hook: Data("hook".utf8),
            shippedDigests: [
                ClaudeSetupFiles.digest(of: Data("older".utf8)), ClaudeSetupFiles.digest(of: Data("hook".utf8)),
            ])
        CodexCodeSetup.environmentOverrideForTesting = codexEnvironment
        CodexCodeSetup.filesOverrideForTesting = codexFiles
        PiCodeSetup.configRootOverrideForTesting = tempRoot.appendingPathComponent("pi")
        PiCodeSetup.filesOverrideForTesting = PiSetupFiles(
            skill: Data("pi skill".utf8), extensionFile: Data("pi extension".utf8),
            shippedDigests: [
                PiSetupFiles.digest(of: Data("older pi skill".utf8)),
                PiSetupFiles.digest(of: Data("pi extension".utf8)),
            ])
        AppConfig.reload()
    }

    override func tearDownWithError() throws {
        section = nil
        hostWindow = nil
        ConfigReset.toBuiltIn()
        ClaudeCodeSetup.configRootOverrideForTesting = nil
        ClaudeCodeSetup.filesOverrideForTesting = nil
        CodexCodeSetup.environmentOverrideForTesting = nil
        CodexCodeSetup.filesOverrideForTesting = nil
        PiCodeSetup.configRootOverrideForTesting = nil
        PiCodeSetup.filesOverrideForTesting = nil
        try? FileManager.default.removeItem(at: tempRoot)
        try super.tearDownWithError()
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    @discardableResult
    private func mount() -> NSView {
        let section = SettingsGeneralSection()
        self.section = section
        let detail = section.makeDetailView()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 400),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView?.addSubview(detail)
        detail.frame = window.contentView!.bounds
        hostWindow = window
        return detail
    }

    private func mountSegments() -> [SegmentedControl] {
        descendants(of: mount()).compactMap { $0 as? SegmentedControl }
    }

    private func mountToggles() -> [ToggleSwitch] {
        descendants(of: mount()).compactMap { $0 as? ToggleSwitch }
    }

    private func configText() -> String {
        (try? String(
            contentsOf: ConfigLoader.defaultRoot.appendingPathComponent("config"), encoding: .utf8)) ?? ""
    }

    private enum Segment: Int {
        case attentionToast, completionToast, batteryStop
    }

    private enum Toggle: Int {
        case notifications, agentProcesses, keepAwakeDisplay, menuBar, updates
    }

    private func segment(_ which: Segment) -> SegmentedControl {
        mountSegments()[which.rawValue]
    }

    private func toggle(_ which: Toggle) -> ToggleSwitch {
        mountToggles()[which.rawValue]
    }

    func test_everyRow_isPresent_andDefaults() {
        let detail = mount()
        let segments = descendants(of: detail).compactMap { $0 as? SegmentedControl }
        let toggles = descendants(of: detail).compactMap { $0 as? ToggleSwitch }
        XCTAssertEqual(segments.count, 3, "the two toast rows and battery stop")
        XCTAssertEqual(toggles.count, 5, "notifications, agent processes, keep the display on, menu bar, and updates")
        XCTAssertTrue(toggles[Toggle.agentProcesses.rawValue].isOn, "agent processes listed")
        XCTAssertFalse(toggles[Toggle.keepAwakeDisplay.rawValue].isOn, "the display can sleep by default")
        XCTAssertTrue(toggles[Toggle.notifications.rawValue].isOn, "notifications On")
        XCTAssertEqual(segments[Segment.attentionToast.rawValue].selectedIndex, 0, "attention Off")
        XCTAssertEqual(segments[Segment.completionToast.rawValue].selectedIndex, 0, "completion Off")
        XCTAssertTrue(toggles[Toggle.updates.rawValue].isOn, "automatic updates On")
        XCTAssertTrue(toggles[Toggle.menuBar.rawValue].isOn, "menu bar with windows On")
        XCTAssertEqual(segments[Segment.batteryStop.rawValue].selectedIndex, 2, "battery stop 10%")
    }

    func test_agentPrograms_typedInTheField_registerAsAgents() throws {
        _ = mountSegments()
        let field = try XCTUnwrap(section?.controlForTesting("agents") as? FieldBox)

        field.setText("Pi, opencode")
        field.onChange?()
        field.onEndEditing?()

        XCTAssertEqual(GeneralConfig.current.listedAgents, ["pi", "opencode"])
        XCTAssertEqual(
            AgentRoster.agentName(launching: "opencode", listed: GeneralConfig.current.listedAgents), "opencode")
    }

    func test_eachSwitch_writesItsOwnKey() {
        flip(toggle(.notifications))
        flip(toggle(.agentProcesses))
        flip(toggle(.keepAwakeDisplay))
        flip(toggle(.menuBar))
        flip(toggle(.updates))

        XCTAssertTrue(configText().contains("agent-notifications = false"), "got: \(configText())")
        XCTAssertTrue(configText().contains("agent-processes = false"), "got: \(configText())")
        XCTAssertFalse(GeneralConfig.current.agentProcesses)
        XCTAssertTrue(configText().contains("menu-bar-with-windows = false"), "got: \(configText())")
        XCTAssertFalse(GeneralConfig.current.menuBarWithWindows)
        XCTAssertTrue(configText().contains("keep-awake-display = true"), "got: \(configText())")
        XCTAssertTrue(configText().contains("automatic-update-checks = false"), "got: \(configText())")
        XCTAssertFalse(GeneralConfig.current.agentNotifications)
        XCTAssertTrue(GeneralConfig.current.keepAwakeDisplay)
        XCTAssertFalse(GeneralConfig.current.automaticUpdateChecks)

        flip(toggle(.updates))

        XCTAssertTrue(configText().contains("automatic-update-checks = true"), "got: \(configText())")
    }

    func test_batteryStop_offersFourStops_andWritesEach() {
        let control = segment(.batteryStop)
        XCTAssertEqual(control.optionTitles, ["Never", "5%", "10%", "20%"])
        for (index, value) in [(0, "never"), (1, "5"), (3, "20"), (2, "10")] {
            control.select(index)
            XCTAssertTrue(configText().contains("keep-awake-battery-stop = \(value)"), "got: \(configText())")
        }
        XCTAssertEqual(GeneralConfig.current.keepAwakeBatteryStop, 10)
    }

    func test_grace_typedInTheField_writesWholeSeconds() throws {
        _ = mountSegments()
        let field = try XCTUnwrap(section?.controlForTesting("keep-awake-grace") as? FieldBox)

        field.setText("90")
        field.onChange?()
        field.onEndEditing?()

        XCTAssertTrue(configText().contains("keep-awake-grace = 90"), "got: \(configText())")
        XCTAssertEqual(GeneralConfig.current.keepAwakeGrace, 90)
    }

    func test_toastRows_offerOffStickyAndAuto() {
        let segments = mountSegments()
        for row in [Segment.attentionToast, .completionToast] {
            XCTAssertEqual(segments[row.rawValue].optionTitles, ["Off", "Sticky", "Auto"], "\(row)")
        }
    }

    func test_attentionToast_writesEachValue_toItsOwnKey() {
        assertWritesEachDismissal(.attentionToast, key: "attention-toast", other: "completion-toast")
    }

    func test_completionToast_writesEachValue_toItsOwnKey() {
        assertWritesEachDismissal(.completionToast, key: "completion-toast", other: "attention-toast")
    }

    private func assertWritesEachDismissal(
        _ row: Segment, key: String, other: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let control = segment(row)
        for (index, value) in [(1, "sticky"), (2, "auto"), (0, "off")] {
            control.select(index)
            XCTAssertTrue(configText().contains("\(key) = \(value)"), "got: \(configText())", file: file, line: line)
            XCTAssertFalse(configText().contains(other), "got: \(configText())", file: file, line: line)
        }
    }

    private var claudeRoot: URL { tempRoot.appendingPathComponent("claude") }

    private func claudeSetupButton() throws -> AppButton {
        _ = mountSegments()
        let button = try XCTUnwrap(section?.controlForTesting(SettingsGeneralSection.claudeSetupKey) as? AppButton)
        waitUntil(button.isEnabled, "the Claude Code setup state to load")
        return button
    }

    private func claudeSetupMessage() -> String? {
        section?.rowFor(SettingsGeneralSection.claudeSetupKey)?.renderedMessageForTesting
    }

    private func flip(_ control: ToggleSwitch) {
        hostWindow?.makeFirstResponder(control)
        control.keyDown(with: space())
    }

    private func clickSetup(_ button: AppButton, waitingFor description: String) {
        activate(button)
        waitUntil(button.isEnabled, description)
    }

    private func activate(_ button: AppButton, characters: String = "\r", keyCode: UInt16 = 36) {
        XCTAssertTrue(hostWindow?.makeFirstResponder(button) == true)
        button.keyDown(
            with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: hostWindow?.windowNumber ?? 0, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode)!)
    }

    func test_claudeSetup_showsSetUpWhenNothingIsInstalled() throws {
        let button = try claudeSetupButton()

        XCTAssertEqual(button.title, "Set Up")
        XCTAssertNil(claudeSetupMessage())
    }

    func test_claudeSetup_namesTheFolderItInstallsTo() throws {
        _ = try claudeSetupButton()
        let detail = try XCTUnwrap(hostWindow?.contentView)

        let texts = descendants(of: detail).compactMap { ($0 as? NSTextField)?.stringValue }

        XCTAssertTrue(
            texts.contains("The zen skill and a session hook, in \(PathDisplay.abbreviatingHome(claudeRoot.path))"),
            "\(texts)")
    }

    func test_claudeSetup_setUpInstalls_andRemoveUninstalls() throws {
        let button = try claudeSetupButton()

        clickSetup(button, waitingFor: "the Claude Code setup to install")

        XCTAssertEqual(button.title, "Remove")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: claudeRoot.appendingPathComponent("skills/zen/SKILL.md").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: claudeRoot.appendingPathComponent("settings.json").path))

        clickSetup(button, waitingFor: "the Claude Code setup to be removed")

        XCTAssertEqual(button.title, "Set Up")
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: claudeRoot.appendingPathComponent("skills/zen/SKILL.md").path))
    }

    private var codexEnvironment: [String: String] {
        ["HOME": tempRoot.path, "CODEX_HOME": tempRoot.appendingPathComponent("codex").path]
    }

    private var codexFiles: SessionHookFiles {
        SessionHookFiles(
            skill: Data("codex skill".utf8), hook: Data("codex hook".utf8),
            shippedDigests: [SessionHookFiles.digest(of: Data("older codex skill".utf8))])
    }

    private func codexSetupButton() throws -> AppButton {
        mount()
        let button = try XCTUnwrap(section?.controlForTesting(SettingsGeneralSection.codexSetupKey) as? AppButton)
        waitUntil(button.isEnabled, "the Codex setup state to load")
        return button
    }

    func test_codexSetup_installsAndRemovesSkillAndHook() throws {
        let setup = SessionHookSetup.codex(environment: codexEnvironment, files: codexFiles)
        let button = try codexSetupButton()
        XCTAssertEqual(button.title, "Set Up")

        clickSetup(button, waitingFor: "the Codex setup to install")

        XCTAssertEqual(button.title, "Remove")
        XCTAssertEqual(try setup.state(), .current)
        let window = try XCTUnwrap(hostWindow?.contentView)
        let descriptions = descendants(of: window).compactMap { ($0 as? NSTextField)?.stringValue }
        XCTAssertTrue(descriptions.contains { $0.contains("Review the session hook in Codex with /hooks.") })
        XCTAssertTrue(descriptions.contains { $0.contains(CodexCodeSetup.folderName) })

        clickSetup(button, waitingFor: "the Codex setup to be removed")

        XCTAssertEqual(button.title, "Set Up")
        XCTAssertEqual(try setup.state(), .notInstalled)
    }

    func test_codexUpdate_refreshesAnOlderSkill() throws {
        let older = SessionHookFiles(skill: Data("older codex skill".utf8), hook: codexFiles.hook)
        _ = try SessionHookSetup.codex(environment: codexEnvironment, files: older).install()
        _ = try codexSetupButton()
        let update = try XCTUnwrap(section?.controlForTesting(SettingsGeneralSection.codexUpdateKey) as? AppButton)
        XCTAssertFalse(update.isHidden)

        activate(update)
        waitUntil(update.isHidden, "the Codex update to finish")

        let updated = SessionHookSetup.codex(environment: codexEnvironment, files: codexFiles)
        XCTAssertEqual(try updated.state(), .current)
    }

    private var piRoot: URL { tempRoot.appendingPathComponent("pi") }

    private func piSetupButton() throws -> AppButton {
        _ = mountSegments()
        let button = try XCTUnwrap(section?.controlForTesting(SettingsGeneralSection.piSetupKey) as? AppButton)
        waitUntil(button.isEnabled, "the Pi setup state to load")
        return button
    }

    private func piSetupMessage() -> String? {
        section?.rowFor(SettingsGeneralSection.piSetupKey)?.renderedMessageForTesting
    }

    func test_piSetup_namesTheFolderItInstallsTo() throws {
        _ = try piSetupButton()
        let detail = try XCTUnwrap(hostWindow?.contentView)
        let texts = descendants(of: detail).compactMap { ($0 as? NSTextField)?.stringValue }

        XCTAssertTrue(
            texts.contains("The zen skill and an extension, in \(PathDisplay.abbreviatingHome(piRoot.path))"),
            "\(texts)")
    }

    func test_piSetup_setUpInstalls_andRemoveUninstalls() throws {
        let button = try piSetupButton()

        activate(button, characters: " ", keyCode: 49)
        waitUntil(button.isEnabled, "the Pi setup to install")

        XCTAssertEqual(button.title, "Remove")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: piRoot.appendingPathComponent("skills/zen/SKILL.md").path))
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: piRoot.appendingPathComponent("extensions/zenterm.js").path))

        clickSetup(button, waitingFor: "the Pi setup to be removed")

        XCTAssertEqual(button.title, "Set Up")
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: piRoot.appendingPathComponent("skills/zen/SKILL.md").path))
    }

    func test_piSetup_newerBuildShowsRemoveWithoutChangingIt() throws {
        let later = PiSetupFiles(
            skill: Data("later skill".utf8), extensionFile: Data("later extension".utf8), build: 20)
        _ = try PiSetup(configRoot: piRoot, files: later).install()
        PiCodeSetup.filesOverrideForTesting = PiSetupFiles(
            skill: Data("pi skill".utf8), extensionFile: Data("pi extension".utf8), build: 10)
        let button = try piSetupButton()

        XCTAssertEqual(button.title, "Remove")
        XCTAssertEqual(try Data(contentsOf: piRoot.appendingPathComponent("skills/zen/SKILL.md")), later.skill)
        XCTAssertEqual(
            try Data(contentsOf: piRoot.appendingPathComponent("extensions/zenterm.js")), later.extensionFile)
    }

    private func claudeUpdateButton() throws -> AppButton {
        try XCTUnwrap(section?.controlForTesting(SettingsGeneralSection.claudeUpdateKey) as? AppButton)
    }

    private func piUpdateButton() throws -> AppButton {
        try XCTUnwrap(section?.controlForTesting(SettingsGeneralSection.piUpdateKey) as? AppButton)
    }

    private var updateRow: LayoutRow? { section?.rowFor(SettingsGeneralSection.claudeUpdateKey) }
    private var piUpdateRow: LayoutRow? { section?.rowFor(SettingsGeneralSection.piUpdateKey) }

    private func updateRowTexts() -> [String] {
        updateRow.map { descendants(of: $0).compactMap { ($0 as? NSTextField)?.stringValue } } ?? []
    }

    private func piUpdateRowTexts() -> [String] {
        piUpdateRow.map { descendants(of: $0).compactMap { ($0 as? NSTextField)?.stringValue } } ?? []
    }

    private func installedSkill() throws -> Data {
        try Data(contentsOf: claudeRoot.appendingPathComponent("skills/zen/SKILL.md"))
    }

    private func installedPiSkill() throws -> Data {
        try Data(contentsOf: piRoot.appendingPathComponent("skills/zen/SKILL.md"))
    }

    private func clickUpdate() throws {
        let update = try claudeUpdateButton()
        activate(update)
        waitUntil(update.isHidden && update.isEnabled, "the update to land")
    }

    private func clickPiUpdate() throws {
        let update = try piUpdateButton()
        activate(update)
        waitUntil(update.isHidden && update.isEnabled, "the Pi update to land")
    }

    func test_piSetup_anEditedInstallIsReplacedByUpdate() throws {
        _ = try PiSetup(
            configRoot: piRoot,
            files: PiSetupFiles(skill: Data("mine".utf8), extensionFile: Data("pi extension".utf8))
        ).install()
        let button = try piSetupButton()

        XCTAssertEqual(button.title, "Remove")
        XCTAssertEqual(piUpdateRow?.isHidden, false)
        XCTAssertTrue(piUpdateRowTexts().contains("Your zen setup has changes, and updating replaces them."))

        try clickPiUpdate()

        XCTAssertEqual(piUpdateRow?.isHidden, true)
        XCTAssertEqual(button.title, "Remove")
        XCTAssertEqual(try installedPiSkill(), Data("pi skill".utf8))
    }

    func test_piSetup_anOlderInstallIsUpdatedByUpdate() throws {
        _ = try PiSetup(
            configRoot: piRoot,
            files: PiSetupFiles(skill: Data("older pi skill".utf8), extensionFile: Data("pi extension".utf8))
        ).install()
        _ = try piSetupButton()

        XCTAssertEqual(piUpdateRow?.isHidden, false)
        XCTAssertTrue(piUpdateRowTexts().contains("An older version is installed."))

        try clickPiUpdate()

        XCTAssertEqual(piUpdateRow?.isHidden, true)
        XCTAssertEqual(try installedPiSkill(), Data("pi skill".utf8))
    }

    func test_piSetup_installFailureShowsWhy_andWritesNothing() throws {
        let skills = piRoot.appendingPathComponent("skills/zen")
        try FileManager.default.createDirectory(at: skills, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: skills.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: skills.path) }
        let button = try piSetupButton()

        clickSetup(button, waitingFor: "the Pi setup failure to land")

        XCTAssertEqual(button.title, "Set Up")
        XCTAssertNotNil(piSetupMessage())
        XCTAssertFalse(FileManager.default.fileExists(atPath: piRoot.appendingPathComponent("extensions").path))
    }

    private func installOlder() throws {
        let older = ClaudeSetupFiles(skill: Data("older".utf8), hook: Data("hook".utf8))
        _ = try ClaudeSetup(configRoot: claudeRoot, files: older).install()
    }

    func test_claudeSetup_offersNoUpdateWhenNothingIsInstalledOrItIsCurrent() throws {
        let button = try claudeSetupButton()
        XCTAssertEqual(updateRow?.isHidden, true)

        clickSetup(button, waitingFor: "the Claude Code setup to install")

        XCTAssertEqual(button.title, "Remove")
        XCTAssertEqual(updateRow?.isHidden, true)
        XCTAssertTrue(try claudeUpdateButton().isHidden)
    }

    func test_claudeSetup_anEditedInstallIsReplacedByUpdate() throws {
        _ = try ClaudeSetup(
            configRoot: claudeRoot, files: ClaudeSetupFiles(skill: Data("mine".utf8), hook: Data("hook".utf8))
        )
        .install()
        let button = try claudeSetupButton()

        XCTAssertEqual(button.title, "Remove")
        XCTAssertEqual(updateRow?.isHidden, false)
        XCTAssertTrue(updateRowTexts().contains("Your zen setup has changes, and updating replaces them."))

        try clickUpdate()

        XCTAssertEqual(updateRow?.isHidden, true)
        XCTAssertEqual(button.title, "Remove")
        XCTAssertEqual(try installedSkill(), Data("skill".utf8))
    }

    func test_claudeSetup_anOlderInstallIsUpdatedByUpdate() throws {
        try installOlder()
        _ = try claudeSetupButton()

        XCTAssertEqual(updateRow?.isHidden, false)
        XCTAssertTrue(updateRowTexts().contains("An older version is installed."))

        try clickUpdate()

        XCTAssertEqual(updateRow?.isHidden, true)
        XCTAssertEqual(try installedSkill(), Data("skill".utf8))
    }

    func test_claudeSetup_newerBuildShowsRemoveWithoutChangingIt() throws {
        let later = ClaudeSetupFiles(skill: Data("later skill".utf8), hook: Data("later hook".utf8), build: 20)
        _ = try ClaudeSetup(configRoot: claudeRoot, files: later).install()
        ClaudeCodeSetup.filesOverrideForTesting = ClaudeSetupFiles(
            skill: Data("skill".utf8), hook: Data("hook".utf8), build: 10)
        let button = try claudeSetupButton()

        XCTAssertEqual(button.title, "Remove")
        XCTAssertEqual(updateRow?.isHidden, true)
        XCTAssertEqual(try installedSkill(), later.skill)
    }

    func test_claudeSetup_tabSkipsTheUpdateRowOnceUpdated() throws {
        try installOlder()
        let button = try claudeSetupButton()
        activate(button, characters: "\t", keyCode: 48)
        XCTAssertTrue(KeyboardFocus.isFocused(try claudeUpdateButton(), in: hostWindow))

        try clickUpdate()
        activate(button, characters: "\t", keyCode: 48)

        let codexSetup = try XCTUnwrap(section?.controlForTesting(SettingsGeneralSection.codexSetupKey) as? AppButton)
        XCTAssertTrue(KeyboardFocus.isFocused(codexSetup, in: hostWindow))
        activate(codexSetup, characters: "\t", keyCode: 48)
        let piSetup = try XCTUnwrap(section?.controlForTesting(SettingsGeneralSection.piSetupKey) as? AppButton)
        XCTAssertTrue(KeyboardFocus.isFocused(piSetup, in: hostWindow))
    }

    func test_claudeSetup_malformedSettingsShowsWhy_andWritesNothing() throws {
        try FileManager.default.createDirectory(at: claudeRoot, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: claudeRoot.appendingPathComponent("settings.json"))
        let button = try claudeSetupButton()

        clickSetup(button, waitingFor: "the Claude Code setup failure to land")

        XCTAssertEqual(button.title, "Set Up")
        XCTAssertTrue(claudeSetupMessage()?.contains("settings.json") == true, "got: \(claudeSetupMessage() ?? "nil")")
        XCTAssertFalse(FileManager.default.fileExists(atPath: claudeRoot.appendingPathComponent("skills").path))
    }

    private func arrow(_ keyCode: UInt16) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad], timestamp: 0,
            windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: false, keyCode: keyCode)!
    }
    private func space() -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ",
            isARepeat: false, keyCode: 49)!
    }
    private static let leftKey: UInt16 = 123
    private static let upKey: UInt16 = 126
    private static let downKey: UInt16 = 125

    func test_leftOnASwitch_exitsToNav_withoutFlippingIt() {
        let notifications = toggle(.notifications)
        var exited = 0
        section?.onExitToNav = { exited += 1 }

        hostWindow?.makeFirstResponder(notifications)
        notifications.keyDown(with: arrow(Self.leftKey))

        XCTAssertEqual(exited, 1, "Left on a switch returns to the nav")
        XCTAssertTrue(notifications.isOn, "exiting must not flip the switch")
    }

    func test_downOnASwitch_movesToTheNextRow_withoutFlippingIt() throws {
        let notifications = toggle(.notifications)

        hostWindow?.makeFirstResponder(notifications)
        notifications.keyDown(with: arrow(Self.downKey))

        XCTAssertTrue(notifications.isOn)
        let agents = try XCTUnwrap(section?.controlForTesting("agents") as? FieldBox)
        XCTAssertTrue(KeyboardFocus.isFocused(agents.field, in: hostWindow))
    }

    func test_leftAtNonLeftmostSegment_cycles_ratherThanExiting() {
        let attention = segment(.attentionToast)
        var exited = 0
        section?.onExitToNav = { exited += 1 }
        attention.select(1)

        hostWindow?.makeFirstResponder(attention)
        attention.keyDown(with: arrow(Self.leftKey))

        XCTAssertEqual(attention.selectedIndex, 0, "Left off a non-leftmost segment cycles left")
        XCTAssertEqual(exited, 0, "cycling within the control must not exit to the nav")
    }

    func test_upFromFirstStop_staysPut() {
        let notifications = toggle(.notifications)
        var exited = 0
        section?.onExitToNav = { exited += 1 }

        hostWindow?.makeFirstResponder(notifications)
        notifications.keyDown(with: arrow(Self.upKey))

        XCTAssertEqual(exited, 0, "Up at the top of a section is a no-op, not a trip back to the nav")
        XCTAssertTrue(
            KeyboardFocus.isFocused(notifications, in: hostWindow),
            "and focus stays on the row it was on")
    }
}
