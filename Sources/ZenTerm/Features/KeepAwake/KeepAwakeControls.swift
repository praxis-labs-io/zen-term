import Foundation

// What the Keep Awake popover's controls show, and what each does to KeepAwake, apart from their views.
@MainActor
struct KeepAwakeControls {
    static let choices: [(title: String, until: KeepAwake.Until)] = [
        ("Until I Turn It Off", .turnedOff), ("Until Agents Finish", .agentsFinish),
        ("For 30 Minutes", .duration(30 * 60)), ("For 1 Hour", .duration(60 * 60)),
        ("For 2 Hours", .duration(2 * 60 * 60)),
    ]
    static let agentsRow = 1
    static let displayOptions = ["This Mac", "Mac and Display"]

    let keepAwake: KeepAwake

    var isOn: Bool { keepAwake.isOn }

    var displaySelection: Int { keepAwake.keepsDisplayOn ? 1 : 0 }

    var openingHighlight: Int? { !keepAwake.isOn && keepAwake.activeCount > 0 ? Self.agentsRow : nil }

    func status(now: Date) -> String? {
        let panes = keepAwake.holdingPanes
        guard let hold = keepAwake.hold else { return KeepAwakeSummary.panesSentence(panes, alone: true) }
        let own = KeepAwakeSummary.sentence(
            hold: hold, keepsDisplayOn: keepAwake.keepsDisplayOn, activeCount: keepAwake.activeCount, now: now)
        return ([own] + [KeepAwakeSummary.panesSentence(panes, alone: false)].compactMap { $0 }).joined(separator: " ")
    }

    var rows: [PopoverForm.ChecklistRow] {
        let working = keepAwake.activeCount
        let current = keepAwake.hold?.until
        return Self.choices.enumerated().map { index, choice in
            let isAgents = index == Self.agentsRow
            return PopoverForm.ChecklistRow(
                title: choice.title, note: isAgents && working > 0 ? "\(working) working" : nil,
                isCurrent: choice.until == current, isEnabled: !isAgents || working > 0)
        }
    }

    func flip(_ on: Bool) -> KeepAwake.Refusal? {
        guard on else {
            keepAwake.turnOff()
            return nil
        }
        return keepAwake.start(nil)
    }

    func choose(_ index: Int) -> KeepAwake.Refusal? { keepAwake.start(Self.choices[index].until) }

    func chooseDisplay(_ selection: Int) { keepAwake.setKeepsDisplayOn(selection == 1) }
}
