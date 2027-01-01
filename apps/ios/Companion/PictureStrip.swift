import SwiftUI

/// The pictures a message will carry, each with a button that takes it out.
struct PictureStrip: View {
    let draft: Draft

    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(draft.pictures) { picture in
                    Thumbnail(picture: picture)
                        .overlay(alignment: .topTrailing) { removal(of: picture) }
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func removal(of picture: Picture) -> some View {
        Button("Remove Picture", systemImage: "xmark") { draft.pictures.removeAll { $0.id == picture.id } }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .font(.caption2.weight(.bold))
            .foregroundStyle(theme.background)
            .frame(width: 20, height: 20)
            .background(theme.ink, in: .circle)
            .frame(width: 36, height: 36)
            .contentShape(.rect)
            .offset(x: 11, y: -11)
    }
}
