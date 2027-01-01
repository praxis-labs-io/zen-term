import SwiftUI

struct ListScreen: View {
    @Environment(Companion.self) private var companion
    @Environment(Alerts.self) private var alerts
    @Environment(\.theme) private var theme
    @AppStorage("isByWorkspace") private var isByWorkspace = false
    @State private var path: [String] = []
    @State private var picked: String?
    @State private var position = ScrollPosition()
    @State private var isTelling = false

    /// How long an alert takes to close. SwiftUI never shows one that is asked for meanwhile.
    private static let closing = Duration.milliseconds(600)

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let away = companion.away { Away(why: away) }
                    if companion.away == nil { AlertOffer() }
                    if let list = companion.list, let place {
                        PlaceSections(list: list, place: place, isByWorkspace: isByWorkspace)
                            .opacity(companion.away == nil ? 1 : 0.5)
                        if alerts.isHidden { HiddenAlerts() }
                    } else if companion.away == nil {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .moves(with: companion.list?.places)
                .moves(with: companion.away)
                .moves(with: isByWorkspace)
            }
            .scrollPosition($position)
            .scrollEdgeEffectStyle(.soft, for: .vertical)
            .safeAreaBar(edge: .bottom) {
                if let places = companion.list?.places, places.count > 1, let place {
                    MachineBar(places: places, picked: place.key) { picked = $0 }
                }
            }
            .navigationTitle("ZenTerm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: .title)
            .toolbar { heading }
            .navigationDestination(for: String.self) {
                AgentScreen(terminal: companion.terminal($0), open: open).id($0)
            }
            .background(theme.background)
            .foregroundStyle(theme.ink)
        }
        .onChange(of: place?.key) { position.scrollTo(edge: .top) }
        .onChange(of: isByWorkspace) { position.scrollTo(edge: .top) }
        .onChange(of: alerts.tapped, initial: true) { openTapped() }
        .onChange(of: companion.list?.rows) { openTapped() }
        .onChange(of: path) {
            alerts.watched = path.last
            companion.open = path
        }
        .task(id: companion.returned.first) {
            try? await Task.sleep(for: Self.closing)
            if !Task.isCancelled { isTelling = companion.returned.first != nil }
        }
        .onChange(of: isTelling) { if !isTelling { companion.toldOfReturned() } }
        .alert("Your Message Came Back", isPresented: $isTelling, presenting: companion.returned.first) { message in
            if let address = message.address { Button("Open") { open(address) } }
            Button("Dismiss", role: .cancel) {}
        } message: {
            Text("\($0.name): \($0.why)")
        }
    }

    private var place: Place? {
        companion.list?.places.first { $0.key == picked } ?? companion.list?.places.first
    }

    @ToolbarContentBuilder private var heading: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            VStack(alignment: .leading, spacing: 0) {
                Text("ZenTerm").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                if let counts = place?.counts, !counts.isEmpty {
                    Text(counts).font(.caption).monospacedDigit().foregroundStyle(theme.subtle)
                        .contentTransition(.numericText())
                }
            }
            .fixedSize()
        }
        .sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .topBarTrailing) {
            Button(
                isByWorkspace ? "Show by Priority" : "Show by Workspace", systemImage: isByWorkspace ? "flag" : "folder"
            ) {
                isByWorkspace.toggle()
            }
            .contentTransition(.symbolEffect(.replace))
        }
    }

    /// Back leads to where the person was, so an agent that is under this one already is shown there.
    private func open(_ address: String) {
        if let place = path.firstIndex(of: address) {
            path.removeSubrange((place + 1)...)
        } else {
            path.append(address)
        }
    }

    private func openTapped() {
        if let row = alerts.opened(in: companion.list, from: companion.bridge) { path = [row.address] }
    }
}

private struct Away: View {
    let why: String

    @Environment(Companion.self) private var companion
    @Environment(Alerts.self) private var alerts
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(why).foregroundStyle(theme.subtle)
            Button("Scan a New Code") { companion.disconnect(from: alerts) }.fontWeight(.medium).frame(minHeight: 44)
        }
        .font(.subheadline)
    }
}

/// Says that this phone keeps alerts from showing, which looks the same as having none.
private struct HiddenAlerts: View {
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("This phone's settings keep ZenTerm's alerts from showing when they come.")
                .foregroundStyle(theme.subtle)
            Button("Open Settings") {
                if let page = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(page) }
            }
            .fontWeight(.medium)
            .frame(minHeight: 44)
        }
        .font(.subheadline)
        .padding(.horizontal, 6)
    }
}

private struct PlaceSections: View {
    let list: RunningList
    let place: Place
    let isByWorkspace: Bool

    @Environment(\.theme) private var theme

    var body: some View {
        if let away = place.away {
            VStack(alignment: .leading, spacing: 2) {
                Text(away.title).font(.headline)
                Text(away.message).font(.subheadline).foregroundStyle(theme.subtle)
            }
            .padding(.horizontal, 6)
            .accessibilityElement(children: .combine)
        } else if isEmpty {
            Text("Nothing is running.").font(.subheadline).foregroundStyle(theme.muted).padding(.horizontal, 6)
        }
        if isByWorkspace {
            VStack(spacing: 10) {
                ForEach(place.workspaces) { WorkspaceCard(section: $0, list: list) }
            }
        } else {
            ForEach(place.priority) { section in
                SectionView(section: section, list: list, isUrgent: section.key == "needs")
            }
        }
    }

    private var isEmpty: Bool { isByWorkspace ? place.workspaces.isEmpty : place.priority.isEmpty }
}
