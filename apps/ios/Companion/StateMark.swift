import SwiftUI

/// The dot for a row's `mark`, or a spinner for one at work.
struct StateMark: View {
    let mark: String

    @Environment(\.theme) private var theme

    var body: some View {
        Group {
            if mark == "working" {
                Spinner()
            } else if let color = theme.dot(mark) {
                Circle().fill(color).frame(width: 7, height: 7)
            } else {
                Circle().strokeBorder(theme.faint, lineWidth: 1.5).frame(width: 7, height: 7)
            }
        }
        .frame(width: Spinner.side, height: Spinner.side)
    }
}
