import Foundation

/// One chord per action, except increase font size, which also needs ⌘⇧= for the US ⌘+ keypress.
nonisolated enum KeymapDefaults {
    static func chords(of action: ReservedChord) -> [Chord] {
        map.filter { $0.value == action }.map(\.key)
    }

    /// Avoids ⌘⌥D, ⌃⌘D, ⌘↑ and ⌘↓, which macOS claims before any app-level monitor runs.
    static let map: [Chord: ReservedChord] = {
        var map: [Chord: ReservedChord] = [:]

        map[Chord(command: true, key: "d")] = .splitVertical
        map[Chord(command: true, shift: true, key: "d")] = .splitHorizontal
        map[Chord(command: true, option: true, key: "←")] = .navLeft
        map[Chord(command: true, option: true, key: "→")] = .navRight
        map[Chord(command: true, option: true, key: "↑")] = .navUp
        map[Chord(command: true, option: true, key: "↓")] = .navDown
        map[Chord(command: true, control: true, key: "←")] = .resizeLeft
        map[Chord(command: true, control: true, key: "→")] = .resizeRight
        map[Chord(command: true, control: true, key: "↑")] = .resizeUp
        map[Chord(command: true, control: true, key: "↓")] = .resizeDown
        map[Chord(command: true, shift: true, option: true, key: "←")] = .rearrangePanes(.moveLeft)
        map[Chord(command: true, shift: true, option: true, key: "→")] = .rearrangePanes(.moveRight)
        map[Chord(command: true, shift: true, option: true, key: "↑")] = .rearrangePanes(.moveUp)
        map[Chord(command: true, shift: true, option: true, key: "↓")] = .rearrangePanes(.moveDown)
        map[Chord(command: true, shift: true, key: "[")] = .prevPane
        map[Chord(command: true, shift: true, key: "]")] = .nextPane
        map[Chord(command: true, key: "w")] = .closePane
        map[Chord(command: true, option: true, key: "w")] = .closeTab
        map[Chord(command: true, shift: true, key: "w")] = .closeWindow
        map[Chord(command: true, shift: true, key: "s")] = .toggleScrollMode

        map[Chord(command: true, key: "[")] = .prevTab
        map[Chord(command: true, key: "]")] = .nextTab
        map[Chord(command: true, option: true, key: "[")] = .moveTabLeft
        map[Chord(command: true, option: true, key: "]")] = .moveTabRight
        map[Chord(command: true, key: "t")] = .newTab
        map[Chord(command: true, key: "n")] = .newWindow
        for n in 1...9 { map[Chord(command: true, key: "\(n)")] = .selectTab(n) }

        map[Chord(command: true, key: "⏎")] = .fillScreen
        map[Chord(command: true, shift: true, key: "⏎")] = .toggleZoom
        map[Chord(command: true, control: true, key: "s")] = .toggleSidebar
        map[Chord(command: true, key: "s")] = .peekSidebar

        map[Chord(command: true, key: "f")] = .toggleSearch

        map[Chord(command: true, shift: true, key: "p")] = .toggleCommandPalette
        map[Chord(command: true, key: "p")] = .toggleRepoPicker
        map[Chord(command: true, control: true, key: "t")] = .newWorkspace
        map[Chord(option: true, key: "⏎")] = .createWorktree
        map[Chord(command: true, shift: true, key: "⌫")] = .removeWorktree
        map[Chord(command: true, key: "\\")] = .toggleRightDrawer
        map[Chord(command: true, key: "b")] = .toggleBottomDrawer
        map[ToolFloat.scratch.toggle] = .toggleToolFloat(ToolFloat.scratch.id)
        map[Chord(command: true, key: ",")] = .openSettings
        map[Chord(command: true, shift: true, key: ",")] = .reloadConfig

        map[Chord(command: true, key: "=")] = .increaseFontSize
        map[Chord(command: true, shift: true, key: "=")] = .increaseFontSize
        map[Chord(command: true, key: "-")] = .decreaseFontSize
        map[Chord(command: true, key: "0")] = .resetFontSize

        map[Chord(command: true, key: "↖")] = .scrollToTop
        map[Chord(command: true, key: "↘")] = .scrollToBottom
        map[Chord(command: true, key: "⇞")] = .scrollPageUp
        map[Chord(command: true, key: "⇟")] = .scrollPageDown
        map[Chord(command: true, key: "e")] = .searchSelection

        map[Chord(command: true, key: "k")] = .clearScreen
        map[Chord(command: true, key: "j")] = .scrollToSelection
        map[Chord(command: true, shift: true, key: "j")] = .writeScreenFile
        map[Chord(command: true, shift: true, control: true, key: "j")] = .copyScreenFilePath
        map[Chord(command: true, shift: true, option: true, key: "j")] = .openScreenFile

        map[Chord(command: true, shift: true, key: "v")] = .pasteSelection
        map[Chord(command: true, shift: true, key: "↑")] = .jumpToPreviousPrompt
        map[Chord(command: true, shift: true, key: "↓")] = .jumpToNextPrompt

        map[Chord(command: true, shift: true, key: "n")] = .dismissToast
        map[Chord(command: true, shift: true, option: true, key: "n")] = .dismissAllToasts

        for n in 0...9 {
            map[Chord(command: true, shift: true, key: "\(n)")] = .selectMachine(n)
            map[Chord(command: true, option: true, key: "\(n)")] = .selectMachine(n)
        }
        for n in 1...9 { map[Chord(command: true, control: true, key: "\(n)")] = .selectWorkspace(n) }
        map[Chord(command: true, control: true, key: "[")] = .prevWorkspace
        map[Chord(command: true, control: true, key: "]")] = .nextWorkspace
        map[Chord(command: true, control: true, key: "w")] = .closeWorkspace
        map[Chord(command: true, shift: true, key: "a")] = .nextWaitingAgent
        map[Chord(command: true, shift: true, key: "o")] = .toggleAgentPicker

        return map
    }()
}
