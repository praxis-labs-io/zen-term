enum AttentionToasts {
    static let turnEndMessage = "Finished its turn."

    static func nothingWaitingToast(elsewhere: Bool, offline: Bool) -> ToastContent {
        if offline, !elsewhere {
            return ToastContent(
                variant: .info, title: "Waiting Agent Is Offline", message: "Its machine is not connected.")
        }
        return ToastContent(
            variant: .info,
            title: elsewhere ? "Waiting in Another Window" : "Nothing Is Waiting",
            message: elsewhere
                ? "An agent is waiting in another window."
                : "No agent in this window is asking for you.\nThe sidebar lists the ones that are.")
    }

    static func waitingCardToast(title: String, titleTail: String?, message: String) -> ToastContent {
        ToastContent(variant: .info, title: title, titleTail: titleTail, message: message, icon: "bell.fill")
    }

    static func completedCardToast(
        _ variant: ToastVariant, title: String, titleTail: String?, message: String
    ) -> ToastContent {
        ToastContent(variant: variant, title: title, titleTail: titleTail, message: message)
    }

    static func attentionCardActions(
        shortcut: @escaping () -> String, dismiss: @escaping () -> Void, open: @escaping () -> Void
    ) -> [ToastAction] {
        [
            ToastAction(title: "Dismiss", kind: .cancel, run: dismiss),
            ToastAction(title: "Switch", kind: .primary, shortcut: shortcut, run: open),
        ]
    }
}
