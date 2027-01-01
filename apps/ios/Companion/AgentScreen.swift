import SwiftUI

/// One terminal: an agent's messages or its screen, and what a person can do to it. `open` shows another.
struct AgentScreen: View {
    let open: (String) -> Void

    @Environment(Companion.self) private var companion
    @Environment(\.theme) private var theme
    @State private var terminal: OpenTerminal
    @State private var lastRow: Row?
    @State private var isTyping = false
    /// What the person picked, until the terminal asks for something.
    @State private var picked: Look?
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var isAboveEnd = false
    @State private var space = CGSize.zero
    @State private var width: CGFloat = 0

    /// What the bar's two buttons and the gaps beside them take. The bar cuts a heading short that does not say its width.
    private static let besideHeading: CGFloat = 150

    private enum Look { case messages, terminal }

    init(terminal: OpenTerminal, open: @escaping (String) -> Void) {
        self.open = open
        _terminal = State(initialValue: terminal)
    }

    var body: some View {
        Group {
            if look == .terminal, let grid = terminal.screen?.grid {
                GridScreen(grid: grid, name: row?.name ?? "")
                    .onGeometryChange(for: CGSize.self) {
                        $0.size
                    } action: {
                        space = $0
                    }
            } else {
                thread
            }
        }
        .id(look)
        .transition(.opacity)
        .scrollDismissesKeyboard(.immediately)
        .simultaneousGesture(TapGesture().onEnded { isTyping = false })
        .safeAreaBar(edge: .top, spacing: 0) { WaitingBar(rows: othersWaiting, open: open) }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if companion.list != nil, terminal.isStranded(at: row) { unsent }
                if let row, let bridge = companion.bridge {
                    AnswerPanel(
                        row: row, terminal: terminal, bridge: bridge, isAway: companion.away != nil,
                        isUnderMessages: look == .messages, isTyping: $isTyping)
                }
            }
        }
        .background(theme.background)
        .foregroundStyle(theme.ink)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = $0
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { heading }.sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .topBarTrailing) {
                if terminal.conversation != nil {
                    lookButton.tint(theme.ink)
                } else if terminal.screen?.grid != nil, let bridge = companion.bridge {
                    fitButton(on: bridge).tint(theme.ink)
                }
            }
        }
        .onChange(of: row, initial: true) { lastRow = $1 ?? lastRow }
        .moves(with: look)
        .onChange(of: needsTerminal) { if needsTerminal { picked = nil } }
        .task(id: companion.bridge) {
            if let bridge = companion.bridge { await terminal.follow(bridge) }
        }
    }

    private var thread: some View {
        ScrollView {
            if let items = terminal.conversation?.items, look == .messages {
                ConversationView(terminal: terminal, items: items, bridge: companion.bridge)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
            } else if let screen = terminal.screen {
                ScreenText(lines: screen.lines).padding(.horizontal, 16).padding(.vertical, 12)
            } else {
                ProgressView().padding(40).frame(maxWidth: .infinity)
            }
        }
        .defaultScrollAnchor(.bottom)
        .scrollPosition($position)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentSize.height + geometry.contentInsets.bottom - geometry.visibleRect.maxY > 80
        } action: {
            isAboveEnd = $1
        }
        .overlay(alignment: .bottom) { if isAboveEnd { toEnd } }
        .moves(with: isAboveEnd)
        .scrollEdgeEffectStyle(.soft, for: .vertical)
        .onChange(of: terminal.outgoing?.text) { if $1 != nil { position.scrollTo(edge: .bottom) } }
    }

    /// What was written to an agent that takes no message any more. The panel under it says what came of the last one, while
    /// the agent has a row.
    private var unsent: some View {
        VStack(alignment: .leading, spacing: 4) {
            if row == nil, !terminal.said.isEmpty { Text(terminal.said).foregroundStyle(theme.subtle) }
            if terminal.draft.text.isEmpty {
                Text("Not sent:")
            } else {
                Text("Not sent: \(terminal.draft.text)").textSelection(.enabled)
            }
            if !terminal.draft.pictures.isEmpty { PictureStrip(draft: terminal.draft).padding(.top, 10) }
        }
        .font(.subheadline)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var toEnd: some View {
        Button("Scroll to the End", systemImage: "arrow.down") {
            withAnimation(.smooth(duration: 0.35)) { position.scrollTo(edge: .bottom) }
        }
        .buttonStyle(GlassButton())
        .padding(.bottom, 8)
        .transition(.opacity.combined(with: .scale(scale: 0.8)))
    }

    private var row: Row? { companion.row(terminal.address) }

    private var othersWaiting: [Row] {
        guard companion.isLive else { return [] }
        return companion.list?.needingYou.filter { $0.address != terminal.address } ?? []
    }

    private var look: Look { picked ?? (needsTerminal ? .terminal : .messages) }

    /// Keys for a prompt the bridge cannot read need its screen in sight.
    private var needsTerminal: Bool {
        guard terminal.conversation != nil, let screen = terminal.screen else { return true }
        return screen.needsTerminal || (screen.prompt == nil && row.map(terminal.isAsking) == true)
    }

    @ViewBuilder private var lookButton: some View {
        if look == .messages {
            Button {
                picked = .terminal
            } label: {
                Label {
                    Text("Show the Terminal")
                } icon: {
                    Image("terminal").renderingMode(.template).resizable().scaledToFit().frame(width: 20)
                }
            }
        } else {
            Button("Show the Messages", systemImage: "text.bubble") { picked = .messages }
        }
    }

    private func fitButton(on bridge: Bridge) -> some View {
        let isFitted = terminal.fit != nil
        return Button(
            isFitted ? "Use the Mac's Size" : "Fit to This Phone", systemImage: isFitted ? "macbook" : "iphone"
        ) {
            Task { await terminal.fit(to: isFitted ? nil : GridScreen.size(filling: space), on: bridge) }
        }
        .contentTransition(.symbolEffect(.replace))
    }

    private var heading: some View {
        HStack(spacing: 10) {
            if let shown = row ?? lastRow {
                ProgramIcon(program: shown.icon)
                VStack(alignment: .leading, spacing: 0) {
                    Text(shown.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(companion.away ?? (row == nil ? "Ended" : shown.home))
                        .font(.caption)
                        .foregroundStyle(theme.subtle)
                        .lineLimit(1)
                }
            }
        }
        .frame(width: max(0, width - Self.besideHeading), alignment: .leading)
    }
}
