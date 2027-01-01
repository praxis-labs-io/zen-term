import SwiftUI

/// The pictures a message will carry, and those still on their way, each with a button that takes it out.
struct PictureStrip: View {
    let draft: Draft

    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(draft.pictures) { picture in
                    Thumbnail(picture: picture)
                        .overlay(alignment: .topTrailing) {
                            removal { draft.pictures.removeAll { $0.id == picture.id } }
                        }
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
                ForEach(draft.awaited, id: \.self) { place in
                    ProgressView().accessibilityLabel("Loading Picture").modifier(Thumbnail.Frame())
                        .overlay(alignment: .topTrailing) { removal { draft.awaited.removeAll { $0 == place } } }
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func removal(_ remove: @escaping () -> Void) -> some View {
        Button("Remove Picture", systemImage: "xmark", action: remove)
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
