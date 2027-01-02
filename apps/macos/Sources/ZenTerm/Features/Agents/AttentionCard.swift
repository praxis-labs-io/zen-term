import ZenTermCore

// Why a tab's card shows.
enum AttentionCard {
    case ask, turnEnd
    case completed(NoticeVariant)

    private var cause: NoticeCardCause {
        switch self {
        case .ask: .ask
        case .turnEnd: .turnEnd
        case .completed: .completed
        }
    }

    // Nil when the tab keeps the ask it has.
    func leaves(asking: Bool, cardUp: Bool) -> ToastDismissal? {
        noticeCardDismissal(
            cause: cause, attention: GeneralConfig.current.attentionToast,
            completion: GeneralConfig.current.completionToast, asking: asking, cardUp: cardUp)
    }

    func toast(title: String, titleTail: String?, message: String) -> ToastContent {
        switch self {
        case .ask, .turnEnd:
            AttentionToasts.waitingCardToast(title: title, titleTail: titleTail, message: message)
        case .completed(let variant):
            AttentionToasts.completedCardToast(variant, title: title, titleTail: titleTail, message: message)
        }
    }
}
