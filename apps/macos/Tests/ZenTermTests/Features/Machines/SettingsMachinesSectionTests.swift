import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct SettingsMachinesSectionTests {
    private final class Listed {
        var machines: [TerminalKit.Machine]
        init(_ machines: [TerminalKit.Machine]) { self.machines = machines }
    }

    private final class Shown {
        var cards: [ModalOverlay] = []
    }

    private func cards(_ shown: Shown = Shown(), listing machines: [TerminalKit.Machine] = []) -> MachineCards.Host {
        MachineCards.Host(
            actions: MachineFormOverlay.Actions(
                change: { _, _ in }, reconnect: { _, _ in }, bundledBuild: { nil }, setup: MachineSetup.neverRuns),
            machines: { machines }, present: { shown.cards.append($0) }, close: {}, showToast: { _ in },
            openSettings: { _ in })
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func rows(in view: NSView) -> [MachineRow] {
        descendants(of: view).compactMap { $0 as? MachineRow }
    }

    private func texts(in view: NSView) -> [String] {
        descendants(of: view).compactMap { ($0 as? NSTextField)?.stringValue }
    }

    private let air = TerminalKit.Machine(id: "c1", name: "air", state: .connected, target: "drew@air.local")
    private let box = TerminalKit.Machine(id: "c2", name: "box", state: .unreachable, target: "box")

    @Test func eachMachine_isARow_withItsNameTargetAndStateWord() {
        let section = SettingsMachinesSection(cards: cards()) { [air, box] }
        let detail = section.makeDetailView()
        let rows = rows(in: detail)

        #expect(rows.map(\.machineID) == ["c1", "c2"])
        #expect(rows.map(\.renderedStateForTesting.word) == ["Connected", "Not Connected"])
        #expect(texts(in: rows[0]).contains("air"))
        #expect(texts(in: rows[0]).contains("drew@air.local"))
        #expect(rows[0].accessibilityLabel() == "Edit air")
        #expect(rows[0].accessibilityValue() as? String == "Connected")
    }

    @Test func everyState_readsAsItsTitleCaseWord() {
        let words = [TerminalKit.Machine.State.connected, .connecting, .needsLogin, .needsUpdate, .unreachable].map(
            \.word)

        #expect(words == ["Connected", "Connecting", "Needs Login", "Needs Update", "Not Connected"])
    }

    @Test func noMachines_showsTheEmptyState_withItsAddButtonAsTheOnlyStop() {
        let section = SettingsMachinesSection(cards: cards()) { [] }
        let detail = section.makeDetailView()

        #expect(rows(in: detail).isEmpty)
        #expect(section.detailStops().count == 1)
        #expect(section.detailStops().first is AppButton)
    }

    @Test func withNoServer_theRowsStillList_butAddMachineIsNotOffered() {
        let emptySection = SettingsMachinesSection(cards: nil) { [] }
        let empty = emptySection.makeDetailView()
        let section = SettingsMachinesSection(cards: nil) { [air, box] }
        let listed = section.makeDetailView()

        #expect(texts(in: empty).contains("No machines yet."))
        #expect(emptySection.detailStops().isEmpty)
        #expect(rows(in: listed).count == 2)
        #expect(section.detailStops().map(ObjectIdentifier.init) == rows(in: listed).map(ObjectIdentifier.init))
    }

    @Test func aStateChange_updatesTheRowInPlace_andARenameRebuildsIt() throws {
        let listed = Listed([air, box])
        let section = SettingsMachinesSection(cards: cards()) { listed.machines }
        let detail = section.makeDetailView()
        let first = try #require(rows(in: detail).first)

        listed.machines[0] = TerminalKit.Machine(id: "c1", name: "air", state: .needsLogin, target: "drew@air.local")
        section.machinesChanged()

        #expect(rows(in: detail).first === first)
        #expect(first.renderedStateForTesting.word == "Needs Login")

        listed.machines[0] = TerminalKit.Machine(id: "c1", name: "laptop", state: .connected, target: "drew@air.local")
        section.machinesChanged()

        #expect(rows(in: detail).first !== first)
        #expect(texts(in: try #require(rows(in: detail).first)).contains("laptop"))
    }

    @Test func movingARow_reordersTheMachines_andNeverPassesThisMac() throws {
        let order = SavedMachineOrder(defaults: try TemporaryDefaults.make())
        let section = SettingsMachinesSection(cards: cards(), order: order) { order.arranged([air, box]) }
        let detail = section.makeDetailView()

        try #require(rows(in: detail).first).onMoveUp?()
        #expect(rows(in: detail).map(\.machineID) == ["c1", "c2"])

        try #require(rows(in: detail).first).onMoveDown?()
        #expect(rows(in: detail).map(\.machineID) == ["c2", "c1"])
    }

    @Test func choosingARow_opensThatMachinesForm() throws {
        let shown = Shown()
        let section = SettingsMachinesSection(cards: cards(shown, listing: [air, box])) { [air, box] }
        let detail = section.makeDetailView()

        try #require(rows(in: detail).last).onChoose()

        #expect(shown.cards.isEmpty)
        #expect(section.editingMachineID == "c2")
        let mounted: SettingsSection = section
        #expect(mounted.protectsDraftOnNavigation)
        #expect(!mounted.hasUnsavedChanges)
        #expect(mounted.handleEscape())
        #expect(section.editingMachineID == nil)
        #expect(!mounted.protectsDraftOnNavigation)
        #expect(!mounted.handleEscape())
    }

    @Test func openedToEditAMachine_showsThatMachinesForm() async {
        let section = SettingsMachinesSection(cards: cards(listing: [air, box])) { [air, box] }
        section.opening = .edit("c2")

        _ = section.makeDetailView()
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }

        #expect(section.editingMachineID == "c2")
    }

    @Test func cancellingLoginKeepsTheMachineDraftWithoutPresentingAnotherCard() throws {
        let machine = TerminalKit.Machine(id: "c1", name: "air", state: .needsLogin, target: "air.local")
        let shown = Shown()
        let section = SettingsMachinesSection(cards: cards(shown, listing: [machine])) { [machine] }
        let detail = section.makeDetailView()
        try #require(rows(in: detail).first).onChoose()
        let fields = section.detailStops().compactMap { $0 as? NSTextField }
        let name = try #require(fields.first { $0.accessibilityLabel() == "Server Name" })
        #expect(name.stringValue == machine.name)
        name.stringValue = "Laptop"
        let login = try #require(section.detailStops().compactMap { $0 as? AppButton }.first { $0.title == "Log In" })
        login.onTap()

        #expect(shown.cards.isEmpty)
        let back = try #require(section.page?.back)
        let loginStops = section.detailStops()
        let cancel = try #require(loginStops.last)
        let previous = MachineFormOverlay.stop(after: cancel, by: -1, in: loginStops)
        #expect(previous === back)
        #expect(section.cancelActiveStep())
        login.onTap()
        #expect(section.handleEscape())
        #expect(!section.cancelActiveStep())
        #expect(section.editingMachineID == machine.id)
        #expect(section.hasUnsavedChanges)
        #expect(name.stringValue == "Laptop")
    }

    @Test func theStopsAreTheRows_thenTheSameAddButtonAfterARebuild() throws {
        let listed = Listed([air])
        let section = SettingsMachinesSection(cards: cards()) { listed.machines }
        let detail = section.makeDetailView()
        let add = try #require(section.detailStops().last as? AppButton)

        listed.machines = [air, box]
        section.machinesChanged()

        #expect(rows(in: detail).count == 2)
        let local = try #require(section.detailStops().first as? SettingsFocusRow)
        #expect(
            section.detailStops().map(ObjectIdentifier.init)
                == ([local] + rows(in: detail) + [add]).map(ObjectIdentifier.init))
    }
}
