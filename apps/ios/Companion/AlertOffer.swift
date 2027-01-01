import SwiftUI

/// Offers alerts until a person answers, or says why they are not on.
struct AlertOffer: View {
    @Environment(Alerts.self) private var alerts
    @Environment(\.theme) private var theme

    var body: some View {
        if alerts.isOffered || alerts.refusal != nil {
            VStack(alignment: .leading, spacing: 12) {
                Text(alerts.refusal ?? "Get an alert when an agent needs you, fails or finishes.").font(.subheadline)
                if alerts.isOffered {
                    Button("Allow Alerts") { Task { await alerts.allow() } }.buttonStyle(WideButton(isMain: true))
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.fill, in: .rect(cornerRadius: 24))
        }
    }
}
