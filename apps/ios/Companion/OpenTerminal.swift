import SwiftUI

/// The terminal on screen: what it shows, and at most one action on it at a time.
@MainActor @Observable
final class OpenTerminal {
    let address: String
    private(set) var screen: TerminalScreen?
    private(set) var conversation: Conversation?
    /// What came of the last action, or why it was refused.
    private(set) var said = ""
    /// Whether `said` is news for a moment, which the conversation tells too.
    private(set) var isBrief = false
    private(set) var outgoing: OutgoingMessage?
    /// The control whose action is under way.
    private(set) var running: String?
    /// Whether the screen has been in view long enough for a tap to be meant for it.
    private(set) var isSettled = false
    /// Whether a prompt just left the screen. The list still names it for a moment.
    private var isPastPrompt = false
    /// What the list said the agent asks when its screen was last read for it. The list knows first.
    private var lookedFor: String?
    private(set) var draft = Draft()
    /// Why a picture that was picked is not in the draft.
    private(set) var pictureRefusal = ""
    /// The size this phone lends the program while it shows it.
    private(set) var fit: GridSize?
    /// A draft someone left in the agent's message box at the Mac.
    private(set) var macDraft: String?
    private var fetched: [String: Picture] = [:]

    private var settling: Task<Void, Never>?
    private var fading: Task<Void, Never>?
    private var askedWhenTypingBegan: String?

    /// What the round button at the end of the message field does.
    enum Job: Equatable {
        case send, stop
        case fill(String)
    }

    private static let unsure = "No answer came back, so this may have arrived. Check the screen before you try again."

    init(address: String) {
        self.address = address
    }

    var canAnswer: Bool { running == nil && isSettled }
    /// Whether it has a message that was not sent, or is not known to have arrived.
    var holdsMessage: Bool { running != nil || !draft.isBlank }

    /// Whether what was written has no field to show it, as when its agent has ended or failed since.
    func isStranded(at row: Row?) -> Bool { row?.actions.text == nil && !draft.isBlank }

    /// What the agent suggests to send, when it takes a message.
    func suggestion(for row: Row) -> String? { row.actions.text == "message" ? screen?.suggestion : nil }

    /// Stop keeps its place while a picture is on its way, which can take long.
    func job(for row: Row, isDictating: Bool) -> Job {
        guard draft.isEmpty else { return .send }
        if let suggestion = suggestion(for: row) { return isDictating ? .send : .fill(suggestion) }
        return row.actions.stop && !isAsking(row) ? .stop : .send
    }

    func isAsking(_ row: Row) -> Bool {
        row.actions.key && !isPastPrompt && (screen?.prompt != nil || lookedFor == asked(row))
    }

    /// A row that waits takes text and Stop as answers. Any other takes them whatever its screen shows.
    func canAct(on row: Row) -> Bool { row.actions.key ? canAnswer : running == nil }

    func follow(_ bridge: Bridge) async {
        while !Task.isCancelled {
            await read(bridge)
            try? await Task.sleep(for: .seconds(2))
        }
        if fit != nil { Task { _ = try? await bridge.read(address, seen: nil, fit: nil) } }
    }

    /// Has the program draw for `size`, or for its pane on the Mac again.
    func fit(to size: GridSize?, on bridge: Bridge) async {
        fit = size
        said = ""
        await read(bridge)
    }

    /// Reads what an agent asks as soon as the list says it does. Its prompt can take a moment to be drawn.
    func look(at row: Row, on bridge: Bridge) async {
        for _ in 0..<5 {
            await read(bridge)
            guard row.actions.key, screen?.prompt == nil, !Task.isCancelled else { break }
            try? await Task.sleep(for: .milliseconds(200))
        }
        if !Task.isCancelled { lookedFor = asked(row) }
    }

    func beganTyping(at row: Row) {
        askedWhenTypingBegan = asked(row)
    }

    func press(_ key: String, _ label: String, on bridge: Bridge) async {
        guard canAnswer, let mark = screen?.mark else { return }
        await run(TerminalAction(terminal: address, action: "key", key: key, mark: mark), by: key, on: bridge) {
            if await !self.screenMovesOn(from: mark, bridge) {
                self.said = "\(label) was pressed. The screen has not changed."
            }
        }
    }

    /// Sends the draft and empties it, so the next one can be typed meanwhile. A message that may not have arrived goes back
    /// in front of it. A prompt that came during typing is shown first, since a reply would turn that prompt down. Answers
    /// why the message came back, when it did.
    @discardableResult func send(to row: Row, on bridge: Bridge) async -> String? {
        guard canAct(on: row), draft.awaited.isEmpty, let action = row.actions.text else { return nil }
        if action == "reply", asked(row) != askedWhenTypingBegan {
            askedWhenTypingBegan = asked(row)
            said = "This agent asked something while you typed. Read it, then send again."
            return nil
        }
        let message = draft
        draft = Draft()
        pictureRefusal = ""
        outgoing = OutgoingMessage(message, after: conversation?.items ?? [])
        let mark = screen?.mark
        let request = TerminalAction(terminal: address, action: action, text: message.text, mark: mark)
        let end = await run(request, with: message.pictures, by: "send", saying: "Sending…", on: bridge) {
            self.outgoing?.news = self.said
            if action == "reply", let mark { _ = await self.screenMovesOn(from: mark, bridge) }
        }
        outgoing?.isSent = true
        if case .answered = end { return nil }
        outgoing = nil
        let back = Draft(message.text)
        back.pictures = message.pictures
        back.takeOn(draft)
        draft = back
        return said
    }

    /// Adds what a person picked to the draft, in that order, each once its fetch has it. The draft cannot be sent before.
    func add(_ picks: [() async -> Picture?]) async {
        pictureRefusal = ""
        let places = picks.map { _ in UUID() }
        draft.expect(places)
        let arrivals = zip(places, picks).map { place, fetch in
            Task { put(await fetch(), at: place) }
        }
        for arrival in arrivals { await arrival.value }
    }

    private func put(_ picture: Picture?, at place: UUID) {
        guard let index = draft.awaited.firstIndex(of: place) else { return }
        draft.awaited.remove(at: index)
        guard var picture else {
            pictureRefusal = "This phone could not read a picture, so it is not in your message."
            return
        }
        picture.id = place
        draft.add(picture)
    }

    enum MacDraftEnd: String {
        case send = "send_typed"
        case clear = "clear_typed"
    }

    func end(_ draft: String, by end: MacDraftEnd, on bridge: Bridge) async {
        guard running == nil else { return }
        let request = TerminalAction(terminal: address, action: end.rawValue, typed: draft)
        if case .answered = await run(request, by: end.rawValue, on: bridge, landed: {}) { macDraft = nil }
    }

    /// Takes a queued message back to be edited, in front of what was written since. Without an answer it may be out of the
    /// queue, so what the phone shows of it comes back unless the queue has it.
    func takeBack(_ message: Conversation.Item, on bridge: Bridge) async {
        guard running == nil else { return }
        let request = TerminalAction(terminal: address, action: "take_back", id: message.id)
        let text: String? =
            switch await run(request, by: "take_back", on: bridge, landed: {}) {
            case .answered(let answer): answer.text
            case .declined: nil
            case .unknown: await isQueuedAgain(message, on: bridge) ? nil : message.text
            }
        guard let text else { return }
        let back = Draft(text, opensKeyboard: true)
        back.takeOn(draft)
        draft = back
    }

    /// Whether the queue has a message that nobody answered for. A bridge that loses the phone while it takes one back queues
    /// it again as another, a moment later.
    private func isQueuedAgain(_ message: Conversation.Item, on bridge: Bridge) async -> Bool {
        running = "take_back"
        defer { running = nil }
        for _ in 0..<16 {
            guard await read(bridge) else { return false }
            if conversation?.items?.contains(where: { $0.status != nil && $0.text == message.text }) == true {
                return true
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return false
    }

    /// A picture of an earlier message. It is fetched once.
    func picture(_ index: Int, of message: Conversation.Item, on bridge: Bridge) async -> Picture? {
        let place = "\(message.id) \(index)"
        if let picture = fetched[place] { return picture }
        guard let data = try? await bridge.picture(index, of: message.id, in: address) else { return nil }
        let picture = await Picture(from: data)
        fetched[place] = picture
        return picture
    }

    func stop(_ row: Row, on bridge: Bridge) async {
        guard canAct(on: row) else { return }
        await run(TerminalAction(terminal: address, action: "stop", mark: screen?.mark), by: "stop", on: bridge) {}
    }

    private enum End {
        case answered(ActionAnswer)
        case declined
        case unknown
    }

    /// Holds every control until the action and `landed` are done, so a second tap cannot follow the first to the next prompt.
    @discardableResult private func run(
        _ action: TerminalAction, with pictures: [Picture] = [], by control: String, saying progress: String = "",
        on bridge: Bridge,
        landed: @MainActor () async -> Void
    ) async -> End {
        fading?.cancel()
        running = control
        said = progress
        isBrief = true
        defer { running = nil }
        var end = End.unknown
        do {
            var action = action
            if !pictures.isEmpty { action.pictures = try await sent(pictures, on: bridge) }
            let answer = try await bridge.act(action)
            end = .answered(answer)
            say(answer.said ?? "", isBrief: answer.isBrief ?? false)
            await landed()
        } catch BridgeError.declined(let why) {
            end = .declined
            say(why, isBrief: false)
        } catch {
            say(Self.unsure, isBrief: false)
            if let mark = action.mark { _ = await screenMovesOn(from: mark, bridge) }
        }
        await read(bridge)
        return end
    }

    private func sent(_ pictures: [Picture], on bridge: Bridge) async throws -> [String] {
        var names: [String] = []
        for picture in pictures {
            guard let name = try? await bridge.send(picture) else {
                throw BridgeError.declined("The picture did not reach your Mac. Try again.")
            }
            names.append(name)
        }
        return names
    }

    /// A message the conversation never shows, such as a command with a screen of its own, is let go along with the news.
    private func say(_ news: String, isBrief: Bool) {
        said = news
        self.isBrief = isBrief
        guard isBrief else { return }
        fading = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            said = ""
            outgoing = nil
        }
    }

    private func screenMovesOn(from mark: String, _ bridge: Bridge) async -> Bool {
        for _ in 0..<16 {
            await read(bridge)
            if screen?.mark != mark { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return false
    }

    /// Answers whether the bridge did.
    @discardableResult private func read(_ bridge: Bridge) async -> Bool {
        let asked = fit
        guard let reading = try? await bridge.read(address, seen: conversation?.version, fit: asked) else {
            return false
        }
        if asked != nil, asked == fit, !reading.screen.isFitted {
            fit = nil
            said = "Its pane on the Mac has its own size again."
        }
        if reading.conversation == nil || reading.conversation?.items != nil { conversation = reading.conversation }
        if let items = conversation?.items, let message = outgoing, message.isIn(items) {
            outgoing = nil
            if said == message.news { said = "" }
        }
        macDraft = reading.typed
        let now = reading.screen
        guard now != screen else { return true }
        let isOther = now.mark != screen?.mark && now.prompt?.asksTheSame(as: screen?.prompt) != true
        if screen?.prompt != nil, now.prompt == nil { isPastPrompt = true }
        screen = now
        guard isOther else { return true }
        isSettled = false
        settling?.cancel()
        settling = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            isSettled = true
            isPastPrompt = false
        }
        return true
    }

    func asked(_ row: Row) -> String {
        "\(row.word) \(row.since ?? 0) \(row.note)"
    }
}
