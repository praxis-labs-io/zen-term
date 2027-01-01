import SwiftUI

/// A message of the person's, with where it has got to under it.
struct MessageBubble: View {
    let text: String
    var pictures: String?
    var previews: [Picture] = []
    /// How many pictures the Mac has of it, and what gets one of them.
    var fetchable = 0
    var fetch: (Int) async -> Picture? = { _ in nil }
    let status: String?
    /// Takes a message that waits back to be edited.
    var edit: (() -> Void)?

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            if !previews.isEmpty || fetchable > 0 {
                ViewThatFits(in: .horizontal) {
                    thumbnails
                    ScrollView(.horizontal) { thumbnails }.scrollIndicators(.hidden)
                }
                .padding(.bottom, text.isEmpty ? 0 : 6)
            } else if let pictures {
                Label(pictures, systemImage: "photo")
                    .font(.footnote)
                    .foregroundStyle(theme.subtle)
                    .padding(.trailing, 6)
                    .padding(.bottom, 4)
            }
            if !text.isEmpty {
                Text(text)
                    .font(.subheadline)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(theme.fill, in: .rect(cornerRadius: 20))
                    .frame(maxWidth: 290, alignment: .trailing)
            }
            if let status { line(status).transition(.opacity.combined(with: .offset(y: -10))) }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var thumbnails: some View {
        HStack(spacing: 6) {
            if previews.isEmpty {
                ForEach(0..<fetchable, id: \.self) { index in FetchedThumbnail { await fetch(index) } }
            } else {
                ForEach(previews) { Thumbnail(picture: $0) }
            }
        }
    }

    private func line(_ status: String) -> some View {
        HStack(spacing: 0) {
            Text(status).foregroundStyle(theme.muted).contentTransition(.opacity)
            if let edit {
                Button("Edit", action: edit)
                    .buttonStyle(.plain)
                    .fontWeight(.medium)
                    .foregroundStyle(theme.ink)
                    .padding(.leading, 12)
                    .padding(.trailing, 6)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
                    .padding(.vertical, -9)
                    .transition(.opacity)
            }
        }
        .font(.caption)
        .padding(.trailing, edit == nil ? 6 : 0)
        .frame(height: 26)
    }
}
