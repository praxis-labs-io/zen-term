import SwiftUI

/// A program's icon, as ZenTerm draws it in its sidebar.
struct ProgramIcon: View {
    let program: ProgramMark
    var side: CGFloat = 24

    @Environment(\.theme) private var theme

    var body: some View {
        picture
            .resizable()
            .scaledToFit()
            .frame(width: side * 0.62, height: side * 0.62)
            .foregroundStyle(program.glyph.map(Color.init(hex:)) ?? theme.subtle)
            .frame(width: side, height: side)
            .background(program.fill.map(Color.init(hex:)) ?? theme.raised, in: shape)
            .overlay { shape.strokeBorder(theme.hairline) }
            .accessibilityHidden(true)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: side * 0.225, style: .continuous) }

    // A mark with a brand's fill and no glyph color keeps the colors it was drawn in.
    private var picture: Image {
        Image(program.mark).renderingMode(program.fill != nil && program.glyph == nil ? .original : .template)
    }
}
