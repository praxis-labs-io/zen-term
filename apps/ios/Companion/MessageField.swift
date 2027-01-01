import PhotosUI
import SwiftUI

/// Where a message is written. The round button at its end stops a working agent, fills in what an agent suggests, and
/// sends once there is something to send.
struct MessageField: View {
    let row: Row
    let terminal: OpenTerminal
    let bridge: Bridge
    let isAway: Bool
    @Binding var isTyping: Bool

    @Environment(\.theme) private var theme
    @Environment(\.scenePhase) private var phase
    @State private var picked: [PhotosPickerItem] = []
    @State private var dictation = Dictation()
    /// Whether the round button just changed what it does, when a second tap is still meant for what it did.
    @State private var hasJustTurned = false

    private enum Job: Equatable {
        case send, stop
        case fill(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if row.actions.picture, !terminal.draft.pictures.isEmpty {
                PictureStrip(draft: terminal.draft).padding(.top, 14).padding(.horizontal, 14)
            }
            if !dictation.refusal.isEmpty {
                Text(dictation.refusal)
                    .font(.footnote)
                    .foregroundStyle(theme.subtle)
                    .padding(.top, 14)
                    .padding(.horizontal, 20)
                    .transition(.opacity)
            }
            MessageFieldLayout(isOpen: isOpen) {
                ZStack { if row.actions.picture { picker } }
                MessageText(
                    draft: terminal.draft, placeholder: placeholder, suggestion: suggestion, isTyping: $isTyping)
                HStack(spacing: -8) {
                    if Dictation.isAvailable { microphone }
                    end
                }
            }
        }
        .modifier(Field())
        .moves(with: terminal.draft.pictures)
        .moves(with: job)
        .moves(with: isOpen)
        .moves(with: dictation.state)
        .moves(with: dictation.refusal)
        .onDisappear { Task { await dictation.stop() } }
        .onChange(of: phase) { if phase == .background { Task { await dictation.stop() } } }
        .task(id: job) {
            hasJustTurned = true
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { hasJustTurned = false }
        }
    }

    private var isOpen: Bool { isTyping || !terminal.draft.text.isEmpty }

    private var job: Job {
        guard terminal.draft.isBlank else { return .send }
        if row.actions.stop, !terminal.isAsking(row) { return .stop }
        return suggestion.map(Job.fill) ?? .send
    }

    private var end: some View {
        Button(name, systemImage: symbol, action: act)
            .buttonStyle(RoundButton(isMain: job == .send))
            .disabled(
                isAway || hasJustTurned || !terminal.canAct(on: row) || (job == .send && terminal.draft.isBlank))
    }

    private var microphone: some View {
        Button(
            dictation.state == .off ? "Speak" : "Stop Listening",
            systemImage: dictation.state == .off ? "mic" : "waveform"
        ) {
            if dictation.state == .off {
                dictation.start(into: terminal.draft)
            } else {
                Task { await dictation.stop() }
            }
        }
        .symbolEffect(.variableColor.iterative, isActive: dictation.state == .listening)
        .buttonStyle(RoundButton(isMain: false, isOn: dictation.state == .listening))
        .disabled(dictation.state == .starting)
    }

    private var name: String {
        switch job {
        case .send: "Send"
        case .stop: "Stop"
        case .fill: "Use the Suggestion"
        }
    }

    private var symbol: String {
        switch job {
        case .send: "arrow.up"
        case .stop: "stop.fill"
        case .fill: "arrow.up.left"
        }
    }

    private func act() {
        switch job {
        case .send:
            isTyping = false
            Task {
                await dictation.stop()
                await terminal.send(to: row, on: bridge)
            }
        case .stop: Task { await terminal.stop(row, on: bridge) }
        case .fill(let suggestion): terminal.draft.text = suggestion
        }
    }

    private var picker: some View {
        PhotosPicker(selection: $picked, maxSelectionCount: 4, matching: .images) {
            Label("Add Pictures", systemImage: "plus")
        }
        .buttonStyle(RoundButton(isMain: false))
        .onChange(of: picked) {
            let chosen = picked
            guard !chosen.isEmpty else { return }
            picked = []
            Task { await add(chosen, to: terminal.draft) }
        }
    }

    private func add(_ chosen: [PhotosPickerItem], to draft: Draft) async {
        for item in chosen {
            guard let data = try? await item.loadTransferable(type: Data.self), let picture = await Picture(from: data)
            else { continue }
            draft.pictures.append(picture)
        }
    }

    private var suggestion: String? {
        row.actions.text == "message" && dictation.state == .off ? terminal.screen?.suggestion : nil
    }

    private var placeholder: String {
        switch dictation.state {
        case .starting: return "Getting ready…"
        case .listening: return "Listening…"
        case .off: break
        }
        guard row.actions.text == "reply" else { return "Message \(row.name)" }
        return terminal.screen?.prompt?.isQuestion == true ? "Answer in your own words" : "No, do this instead"
    }
}
