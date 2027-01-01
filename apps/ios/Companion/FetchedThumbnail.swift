import SwiftUI

/// A picture of an earlier message, which the Mac still has.
struct FetchedThumbnail: View {
    let fetch: () async -> Picture?

    @Environment(\.theme) private var theme
    @State private var picture: Picture?

    var body: some View {
        ZStack {
            if let picture {
                Thumbnail(picture: picture).transition(.opacity)
            } else {
                Image(systemName: "photo").foregroundStyle(theme.muted).modifier(Thumbnail.Frame())
                    .accessibilityHidden(true)
            }
        }
        .moves(with: picture)
        .task { if picture == nil { picture = await fetch() } }
    }
}
