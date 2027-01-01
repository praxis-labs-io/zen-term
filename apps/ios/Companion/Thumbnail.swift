import SwiftUI

/// A picture in small, which a tap opens full screen.
struct Thumbnail: View {
    let picture: Picture

    @State private var isOpen = false
    @Namespace private var place

    var body: some View {
        Button {
            isOpen = true
        } label: {
            Image(uiImage: picture.preview).resizable().scaledToFill().modifier(Frame())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Picture")
        .matchedTransitionSource(id: picture.id, in: place)
        .fullScreenCover(isPresented: $isOpen) {
            PictureViewer(picture: picture).navigationTransition(.zoom(sourceID: picture.id, in: place))
        }
    }

    /// The shape every thumbnail has, and the space one holds until it is there.
    struct Frame: ViewModifier {
        @Environment(\.theme) private var theme

        func body(content: Content) -> some View {
            content
                .frame(width: 72, height: 72)
                .background(theme.fill)
                .clipShape(.rect(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(theme.hairline) }
                .contentShape(.rect(cornerRadius: 14))
        }
    }
}
