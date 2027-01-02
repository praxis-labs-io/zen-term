import SwiftUI

/// The agents in one state: its heading, and a card for each.
struct SectionView: View {
    let section: RunningSection
    let list: RunningList
    let isUrgent: Bool

    @Environment(\.theme) private var theme
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading
            ForEach(families, id: \.[0].id) { family in
                VStack(spacing: 0) {
                    ForEach(family) { entry in
                        if let row = list.row(entry.address) {
                            NavigationLink(value: row.address) {
                                RunningRow(row: row, entry: entry)
                            }.buttonStyle(.plain).modifier(EndMenu(row: row))
                        }
                    }
                }
                .padding(.vertical, 4)
                .background(isUrgent ? theme.strongFill : theme.fill)
                .clipShape(.rect(cornerRadius: 20))
                .transition(.opacity)
            }
        }
    }

    /// Each agent with those that work for it.
    private var families: [[RunningSection.Entry]] {
        shown.reduce(into: []) { families, entry in
            if entry.depth > 0, !families.isEmpty {
                families[families.count - 1].append(entry)
            } else {
                families.append([entry])
            }
        }
    }

    private var shown: [RunningSection.Entry] { isOpen ? section.rest?.rows ?? section.rows : section.rows }

    private var heading: some View {
        HStack(spacing: 8) {
            if let mark = section.mark { StateMark(mark: mark).accessibilityHidden(true) }
            Text(section.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(theme.subtle)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let rest = section.rest {
                RestButton(rest: rest, isOpen: $isOpen) { Text(rest.label).monospacedDigit() }
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 6)
        .frame(minHeight: 32)
    }
}

private struct RunningRow: View {
    let row: Row
    let entry: RunningSection.Entry

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            ProgramIcon(program: row.icon, side: isSmall ? 22 : 28).frame(width: entry.depth > 0 ? 22 : 28)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 10) {
                    Text(row.name).lineLimit(1).foregroundStyle(row.kind == .agent ? theme.ink : theme.subtle)
                    Spacer(minLength: 0)
                    Group {
                        if row.kind != .agent { Text(row.word).foregroundStyle(theme.subtle).fixedSize() }
                        Age(began: row.began).fixedSize()
                    }
                    .font(.subheadline)
                    if let mark = entry.mark {
                        StateMark(mark: mark).accessibilityElement().accessibilityLabel(row.word)
                    }
                }
                if !entry.place.isEmpty {
                    Text(entry.place).font(.subheadline).foregroundStyle(theme.muted).lineLimit(1)
                }
                if !row.note.isEmpty {
                    Text(row.note).font(.subheadline).foregroundStyle(theme.subtle).lineLimit(3)
                        .padding(.top, entry.place.isEmpty ? 0 : 4)
                }
            }
        }
        .padding(.leading, CGFloat(min(entry.depth, 3)) * 40)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .contentShape(.rect)
    }

    private var isSmall: Bool { entry.depth > 0 || row.kind != .agent }
}
