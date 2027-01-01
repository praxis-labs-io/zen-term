import SwiftUI
import UIKit

/// A picture to send, made small enough for an agent to read.
struct Picture: Identifiable, Equatable, Sendable {
    var id = UUID()
    let jpeg: Data
    let preview: UIImage

    private static let longestSide: CGFloat = 1_600

    /// Nothing when `data` is no picture.
    @concurrent init?(from data: Data) async {
        guard let image = UIImage(data: data) else { return nil }
        let scale = min(1, Self.longestSide / max(image.size.width * image.scale, image.size.height * image.scale))
        let size = CGSize(
            width: image.size.width * image.scale * scale, height: image.size.height * image.scale * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let small = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let jpeg = small.jpegData(compressionQuality: 0.8) else { return nil }
        self.jpeg = jpeg
        preview = small
    }
}
