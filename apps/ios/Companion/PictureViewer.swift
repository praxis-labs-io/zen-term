import SwiftUI
import UIKit

/// A picture over the whole screen. It zooms, and the button or a swipe down closes it.
struct PictureViewer: View {
    let picture: Picture

    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZoomingPicture(image: picture.preview)
            .ignoresSafeArea()
            .background { theme.background.ignoresSafeArea() }
            .overlay(alignment: .topLeading) {
                Button("Close", systemImage: "xmark") { dismiss() }
                    .buttonStyle(GlassButton())
                    .padding(.leading, 16)
            }
    }
}

private struct ZoomingPicture: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> ZoomView<UIImageView> {
        let picture = UIImageView(image: image)
        picture.isAccessibilityElement = true
        picture.accessibilityLabel = "Picture, Full Screen"
        picture.contentMode = .scaleAspectFit
        let view = ZoomView(content: picture)
        view.size = image.size
        return view
    }

    func updateUIView(_ view: ZoomView<UIImageView>, context: Context) {}
}
