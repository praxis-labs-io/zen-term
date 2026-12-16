import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked, .reducedMotion)
struct CommandPaletteActionsTests {
    private let probe = ToolFloat(
        id: "probe", order: 1, title: "Probe", icon: "hammer", command: "true", dir: nil,
        widthFraction: 0.6, heightFraction: 0.6, requiresGitRepo: false, persist: .window,
        toggle: Chord(command: true, control: true, key: "p"))

    private func withProbeConfigured(_ body: () -> Void) {
        let original = GeneralConfig.current
        defer { GeneralConfig.setCurrentForTesting(original) }
        var config = GeneralConfig.builtIn
        config.floats = [probe]
        GeneralConfig.setCurrentForTesting(config)
        body()
    }

    private func palette(
        _ command: PaletteCommand, onRun: @escaping (PaletteCommand.Action) -> Void = { _ in }
    ) -> CommandPaletteOverlay {
        CommandPaletteOverlay(commands: { [command] }, onRun: onRun, onDismiss: {})
    }

    @Test func aToolFloatFromTheConfig_listsItsActions_underItsName() {
        withProbeConfigured {
            var ran: [PaletteCommand.Action] = []
            let overlay = palette(CommandCatalog.spec(for: .toggleToolFloat("probe"))) { ran.append($0) }
            let items = (overlay.selected.map(overlay.menuGroups) ?? []).flatMap { $0 }

            #expect(items.map(\.title) == ["Run", "Favorite", "Edit Tool Float…"])
            #expect(items.map(\.shortcut) == [.returnKey, nil, nil])
            #expect(overlay.selected.flatMap(overlay.menuTitle) == "Probe")
            #expect(overlay.barHintsForTesting.map(\.label) == ["Run", "Actions"])

            for item in items { item.run() }
            #expect(
                ran == [
                    .chord(.toggleToolFloat("probe")), .setFavorite(.toggleToolFloat("probe"), true),
                    .editToolFloat(probe),
                ])
        }
    }

    @Test func aCommandThatOnlyRuns_showsNoActions() {
        withProbeConfigured {
            let runOnly = [
                PaletteCommand(title: "Add Machine…", shortcut: "", category: .app, action: .addMachine),
                PaletteCommand(
                    title: "Open linear.app", shortcut: "", category: .panes,
                    action: .openPage(address: "linear.app", placement: .newTab)),
            ]
            for command in runOnly {
                let overlay = palette(command)
                #expect((overlay.selected.map(overlay.menuGroups) ?? []).flatMap { $0 }.map(\.title) == ["Run"])
                #expect(overlay.barHintsForTesting.map(\.label) == ["Run"], "\(command.title)")
            }
        }
    }

    @Test func onlyAPickerWithAMenu_ownsTheActionsChord() {
        let commandK = Chord(command: true, key: "k")
        #expect(palette(CommandCatalog.spec(for: .newTab)).owns(commandK))
        #expect(!palette(CommandCatalog.spec(for: .newTab)).owns(Chord(command: true, key: "t")))
        #expect(!AgentPickerOverlay(items: [], onFocus: { _ in }, onClose: { _ in }, onDismiss: {}).owns(commandK))
    }
}
