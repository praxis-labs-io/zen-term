import SwiftUI

/// The machines along the bottom, after one tile for all of them. It never scrolls: those that do not fit are under More.
struct MachineBar: View {
    let places: [Place]
    let picked: String
    let pick: (String) -> Void

    @Environment(\.theme) private var theme
    @Namespace private var tiles

    private static let mostTiles = 5

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tiled) { place in
                Button {
                    pick(place.key)
                } label: {
                    Tile(
                        name: place.name, icon: place.icon, mark: place.mark, isAway: place.away != nil,
                        isPicked: place.key == picked, tiles: tiles)
                }
                .accessibilityLabel(place.name)
                .accessibilityValue(place.away?.title ?? place.word)
                .accessibilityAddTraits(place.key == picked ? .isSelected : [])
            }
            if !rest.isEmpty { more }
        }
        .buttonStyle(.plain)
        .padding(4)
        .glassEffect(.regular.tint(theme.background.opacity(0.75)).interactive(), in: .capsule)
        .padding(.horizontal, 16)
        .moves(with: picked)
    }

    private var tiled: [Place] { places.count > Self.mostTiles ? Array(places.prefix(Self.mostTiles - 1)) : places }
    private var rest: [Place] { Array(places.dropFirst(tiled.count)) }

    private var more: some View {
        let shown = rest.first { $0.key == picked }
        return Menu {
            ForEach(rest) { place in
                Button {
                    pick(place.key)
                } label: {
                    Label(place.name, systemImage: place.icon)
                    Text(place.away?.title ?? place.word)
                }
            }
        } label: {
            Tile(
                name: shown?.name ?? "More", icon: shown?.icon ?? "ellipsis",
                mark: rest.first { $0.mark == "blocked" }?.mark ?? rest.first { $0.mark != nil }?.mark,
                isAway: shown?.away != nil, isPicked: shown != nil, tiles: tiles)
        }
        .accessibilityLabel(shown?.name ?? "More")
    }
}

private struct Tile: View {
    let name: String
    let icon: String
    let mark: String?
    let isAway: Bool
    let isPicked: Bool
    let tiles: Namespace.ID

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 18)).frame(height: 22)
                .overlay(alignment: .topTrailing) {
                    if let color = mark.flatMap(theme.dot) {
                        Circle().fill(color).frame(width: 8, height: 8).offset(x: 6, y: -1)
                    }
                }
            Text(name).font(.caption2.weight(.medium)).lineLimit(1)
        }
        .foregroundStyle(isPicked ? theme.ink : isAway ? theme.faint : theme.subtle)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: 50)
        .background {
            if isPicked { Capsule().fill(theme.strongFill).matchedGeometryEffect(id: "picked", in: tiles) }
        }
        .contentShape(.capsule)
    }
}
