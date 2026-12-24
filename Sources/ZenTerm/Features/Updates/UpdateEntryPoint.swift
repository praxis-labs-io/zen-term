// What the sidebar card and the collapsed sidebar's button say about an offer; it holds still while the update runs.
struct UpdateEntryPoint: Equatable {
    let title: String
    let action: String
    let isCritical: Bool

    init?(_ offer: AppUpdate.Status?) {
        guard let offer else { return nil }
        let release = offer.release
        title = release.map { "ZenTerm \($0.version) Available" } ?? "Update Available"
        action = release == nil ? "View Update" : "What's New"
        isCritical = release?.isCritical == true
    }

    var accessibilityLabel: String {
        ((isCritical ? ["Security Update"] : []) + [title, action]).joined(separator: ", ")
    }
}
