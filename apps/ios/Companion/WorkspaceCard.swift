import SwiftUI

/// A workspace as one card. Its icons and names stand in two columns, and its agents' helpers are one column in.
struct WorkspaceCard: View {
    let section: RunningSection
    let list: RunningList

    @Environment(\.theme) private var theme
    @State private var isOpen = false

    static let iconSide: CGFloat = 22
    static let gap: CGFloat = 10

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading
            ForEach(shown) { entry in
                if let row = list.row(entry.address) {
                    NavigationLink(value: row.address) {
                        WorkspaceRow(row: row, entry: entry)
                    }
                    .buttonStyle(.plain)
                    .modifier(EndMenu(row: row))
                    .transition(.opacity)
                }
            }
        }
        .padding(.top, 4)
        .padding(.bottom, shown.isEmpty ? 4 : 8)
        .background(theme.fill)
        .clipShape(.rect(cornerRadius: 20))
    }

    private var shown: [RunningSection.Entry] { isOpen ? section.rest?.rows ?? section.rows : section.rows }

    private var heading: some View {
        HStack(spacing: Self.gap) {
            glyph.foregroundStyle(theme.muted).frame(width: Self.iconSide)
            Text(section.title).font(.footnote.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(theme.subtle)
                .accessibilityLabel([section.title, section.place].filter { !$0.isEmpty }.joined(separator: ", "))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let rest = section.rest {
                RestButton(rest: rest, isOpen: $isOpen) {
                    if rest.hasFailed {
                        Text(rest.label).monospacedDigit()
                    } else {
                        HStack(spacing: 4) {
                            ForEach(rest.icons, id: \.mark) { ProgramIcon(program: $0, side: 18) }
                        }
                    }
                }
                .font(.footnote)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 36)
    }

    @ViewBuilder private var glyph: some View {
        if let symbol = section.symbol {
            Image(systemName: symbol).font(.footnote).accessibilityHidden(true)
        } else if let icon = section.icon {
            Image(icon).renderingMode(.template).resizable().scaledToFit().frame(width: 15, height: 15)
                .accessibilityHidden(true)
        }
    }
}

private struct WorkspaceRow: View {
    let row: Row
    let entry: RunningSection.Entry

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: WorkspaceCard.gap) {
            ProgramIcon(program: row.icon, side: WorkspaceCard.iconSide)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 8) {
                    Text(row.name).font(.callout.weight(isLead ? .medium : .regular)).lineLimit(1)
                        .foregroundStyle(row.kind == .agent ? theme.ink : theme.subtle)
                    Spacer(minLength: 0)
                    Group {
                        if row.kind != .agent { Text(row.word).foregroundStyle(theme.subtle).fixedSize() }
                        Age(began: row.began).fixedSize()
                    }
                    .font(.footnote)
                    mark
                }
                .frame(minHeight: WorkspaceCard.iconSide)
                if !entry.place.isEmpty {
                    Text(entry.place).font(.footnote).foregroundStyle(theme.muted).lineLimit(1)
                }
                if !row.note.isEmpty {
                    Text(row.note).font(.footnote).foregroundStyle(theme.subtle).lineLimit(3)
                } else if isLead, !row.latest.isEmpty {
                    Text(row.latest).font(.footnote).foregroundStyle(theme.muted).lineLimit(1)
                        .contentTransition(.opacity)
                }
            }
        }
        .padding(.leading, CGFloat(min(entry.depth, 3)) * (WorkspaceCard.iconSide + WorkspaceCard.gap))
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .contentShape(.rect)
    }

    private var isLead: Bool { row.kind == .agent && entry.depth == 0 }

    @ViewBuilder private var mark: some View {
        if let mark = entry.mark {
            StateMark(mark: mark).accessibilityElement().accessibilityLabel(row.word)
        } else {
            Color.clear.frame(width: Spinner.side, height: Spinner.side)
        }
    }
}
