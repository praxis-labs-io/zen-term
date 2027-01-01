import SwiftUI

/// How long ago something began, in the largest unit that fits.
struct Age: View {
    let began: Date?

    @Environment(\.theme) private var theme

    var body: some View {
        if let began {
            TimelineView(.everyMinute) { timeline in
                Text(text(until: timeline.date, since: began)).monospacedDigit().foregroundStyle(theme.muted)
            }
        }
    }

    private func text(until now: Date, since began: Date) -> String {
        let minutes = Int(max(0, now.timeIntervalSince(began)) / 60)
        return switch minutes {
        case 0: "now"
        case ..<60: "\(minutes)m"
        case ..<1440: "\(minutes / 60)h"
        default: "\(minutes / 1440)d"
        }
    }
}
