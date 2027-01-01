import PhotosUI
import SwiftUI

/// Where a message is written. The round button at its end fills in what an agent suggests, and sends once there is
/// something to send. It stops a working agent only while neither is so.
struct MessageField: View {
    let row: Row
    let terminal: OpenTerminal
    let bridge: Bridge
    let isAway: Bool
    @Binding var isTyping: Bool

    @Environment(Companion.self) private var companion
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
            if !terminal.draft.pictures.isEmpty || !terminal.draft.awaited.isEmpty {
                PictureStrip(draft: terminal.draft).padding(.top, 14).padding(.horizontal, 14)
            }
            ForEach(refusals, id: \.self) { refusal in
                Text(refusal)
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
        .moves(with: terminal.draft.awaited)
        .moves(with: job)
        .moves(with: isOpen)
        .moves(with: dictation.state)
        .moves(with: refusals)
        .onDisappear { Task { await dictation.stop() } }
        .onChange(of: phase) { if phase == .background { Task { await dictation.stop() } } }
        .task(id: job) {
            hasJustTurned = true
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { hasJustTurned = false }
        }
    }

    private var refusals: [String] { [terminal.pictureRefusal, dictation.refusal].filter { !$0.isEmpty } }

    private var isOpen: Bool { isTyping || !terminal.draft.text.isEmpty }

    private var job: Job {
        guard terminal.draft.isBlank else { return .send }
        if let suggestion = terminal.suggestion(for: row) { return dictation.state == .off ? .fill(suggestion) : .send }
        return row.actions.stop && !terminal.isAsking(row) ? .stop : .send
    }

    private var end: some View {
        Button(name, systemImage: symbol, action: act)
            .buttonStyle(RoundButton(isMain: job == .send))
            .disabled(
                isAway || hasJustTurned || !terminal.canAct(on: row)
                    || (job == .send && (terminal.draft.isBlank || !terminal.draft.awaited.isEmpty)))
    }

    private var microphone: some View {
        Button(
            dictation.state == .off ? "Speak" : "Stop Listening",
            systemImage: dictation.state == .off ? "mic" : "waveform"
        ) {
            if dictation.state == .off {
                terminal.beganTyping(at: row)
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
                guard let why = await terminal.send(to: row, on: bridge), !terminal.isOnScreen else { return }
                companion.returned = ReturnedMessage(address: terminal.address, name: row.name, why: why)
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
            Task {
                await terminal.add(
                    chosen.map { item in
                        {
                            guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
                            return await Picture(from: data)
                        }
                    })
            }
        }
    }

    private var suggestion: String? {
        dictation.state == .off ? terminal.suggestion(for: row) : nil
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
