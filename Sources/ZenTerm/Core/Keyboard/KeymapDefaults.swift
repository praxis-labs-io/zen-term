import Foundation
import ZenTermCore

/// One chord per action, except increase font size, which also needs ⌘⇧= for the US ⌘+ keypress.
nonisolated enum KeymapDefaults {
    static func chords(of action: KeyAction) -> [Chord] {
        map.filter { $0.value == action }.map(\.key)
    }

    /// Avoids ⌘⌥D, ⌃⌘D, ⌘↑ and ⌘↓, which macOS claims before any app-level monitor runs.
    static let map: [Chord: KeyAction] = {
        var map: [Chord: KeyAction] = [:]

        map[Chord(command: true, key: "d")] = .command(.splitVertical)
        map[Chord(command: true, shift: true, key: "d")] = .command(.splitHorizontal)
        map[Chord(command: true, key: "⏎")] = .command(.splitBestFit)
        map[Chord(command: true, option: true, key: "←")] = .command(.navLeft)
        map[Chord(command: true, option: true, key: "→")] = .command(.navRight)
        map[Chord(command: true, option: true, key: "↑")] = .command(.navUp)
        map[Chord(command: true, option: true, key: "↓")] = .command(.navDown)
        map[Chord(command: true, control: true, key: "←")] = .command(.resizeLeft)
        map[Chord(command: true, control: true, key: "→")] = .command(.resizeRight)
        map[Chord(command: true, control: true, key: "↑")] = .command(.resizeUp)
        map[Chord(command: true, control: true, key: "↓")] = .command(.resizeDown)
        map[Chord(command: true, shift: true, option: true, key: "←")] = .command(.movePaneLeft)
        map[Chord(command: true, shift: true, option: true, key: "→")] = .command(.movePaneRight)
        map[Chord(command: true, shift: true, option: true, key: "↑")] = .command(.movePaneUp)
        map[Chord(command: true, shift: true, option: true, key: "↓")] = .command(.movePaneDown)
        map[Chord(command: true, key: "[")] = .command(.prevPane)
        map[Chord(command: true, key: "]")] = .command(.nextPane)
        map[Chord(command: true, key: "w")] = .command(.closePane)
        map[Chord(command: true, option: true, key: "w")] = .command(.closeTab)
        map[Chord(command: true, shift: true, key: "w")] = .command(.closeWindow)
        map[Chord(command: true, shift: true, key: "s")] = .command(.toggleScrollMode)

        map[Chord(command: true, shift: true, key: "[")] = .command(.prevTab)
        map[Chord(command: true, shift: true, key: "]")] = .command(.nextTab)
        map[Chord(command: true, key: "t")] = .command(.newTab)
        map[Chord(command: true, shift: true, key: "n")] = .command(.newWindow)
        for n in UInt8(1)...9 { map[Chord(command: true, key: "\(n)")] = .selectTab(n) }

        map[Chord(command: true, shift: true, key: "⏎")] = .command(.toggleFocusMode)
        map[Chord(command: true, control: true, key: "s")] = .command(.toggleSidebar)
        map[Chord(command: true, key: "s")] = .command(.peekSidebar)

        map[Chord(command: true, key: "f")] = .command(.toggleSearch)
        map[Chord(command: true, key: "l")] = .command(.editAddress)

        map[Chord(command: true, shift: true, key: "p")] = .command(.toggleCommandPalette)
        map[Chord(command: true, key: "p")] = .command(.toggleWorkspacePicker)
        map[Chord(command: true, key: "n")] = .command(.newWorkspace)
        map[Chord(option: true, key: "⏎")] = .command(.createWorktree)
        map[Chord(command: true, shift: true, key: "⌫")] = .command(.removeWorktree)
        map[Chord(command: true, key: "\\")] = .command(.toggleRightDrawer)
        map[Chord(command: true, key: "b")] = .command(.toggleBottomDrawer)
        map[ToolFloat.scratch.toggle] = .toggleFloat(ToolFloat.scratch.id)
        map[Chord(command: true, key: ",")] = .command(.openSettings)
        map[Chord(command: true, shift: true, key: ",")] = .command(.reloadConfig)

        map[Chord(command: true, key: "=")] = .command(.increaseFontSize)
        map[Chord(command: true, shift: true, key: "=")] = .command(.increaseFontSize)
        map[Chord(command: true, key: "-")] = .command(.decreaseFontSize)
        map[Chord(command: true, key: "0")] = .command(.resetFontSize)

        map[Chord(command: true, key: "↖")] = .command(.scrollToTop)
        map[Chord(command: true, key: "↘")] = .command(.scrollToBottom)
        map[Chord(command: true, key: "⇞")] = .command(.scrollPageUp)
        map[Chord(command: true, key: "⇟")] = .command(.scrollPageDown)
        map[Chord(command: true, key: "e")] = .command(.searchSelection)

        map[Chord(command: true, key: "k")] = .command(.clearScreen)
        map[Chord(command: true, key: "j")] = .command(.scrollToSelection)
        map[Chord(command: true, shift: true, key: "j")] = .command(.writeScreenFile)
        map[Chord(command: true, shift: true, control: true, key: "j")] = .command(.writeScreenFileCopy)
        map[Chord(command: true, shift: true, option: true, key: "j")] = .command(.writeScreenFileOpen)

        map[Chord(command: true, shift: true, key: "v")] = .command(.pasteSelection)
        map[Chord(command: true, shift: true, key: "↑")] = .command(.jumpToPreviousPrompt)
        map[Chord(command: true, shift: true, key: "↓")] = .command(.jumpToNextPrompt)

        map[Chord(command: true, shift: true, key: ".")] = .command(.dismissToast)
        map[Chord(command: true, shift: true, option: true, key: ".")] = .command(.dismissAllToasts)

        for n in UInt8(0)...9 { map[Chord(command: true, option: true, key: "\((n + 1) % 10)")] = .selectMachine(n) }
        for n in UInt8(1)...9 { map[Chord(command: true, control: true, key: "\(n)")] = .selectWorkspace(n) }
        map[Chord(command: true, control: true, key: "[")] = .command(.prevWorkspace)
        map[Chord(command: true, control: true, key: "]")] = .command(.nextWorkspace)
        map[Chord(command: true, option: true, key: "[")] = .command(.prevMachine)
        map[Chord(command: true, option: true, key: "]")] = .command(.nextMachine)
        map[Chord(command: true, control: true, key: "w")] = .command(.closeWorkspace)
        map[Chord(command: true, shift: true, key: "a")] = .command(.nextWaitingAgent)
        map[Chord(command: true, shift: true, key: "o")] = .command(.toggleAgentPicker)

        return map
    }()
}
