import ZenTermCore

// Why a tab's card shows. The config says for each whether it shows and whether it leaves on its own.
enum AttentionCard {
    case waiting
    case completed(ToastVariant)

    func dismissal(in config: GeneralConfig) -> ToastDismissal {
        switch self {
        case .waiting: config.attentionToast
        case .completed: config.completionToast
        }
    }

    func toast(title: String, titleTail: String?, message: String) -> ToastContent {
        switch self {
        case .waiting:
            AttentionToasts.waitingCardToast(title: title, titleTail: titleTail, message: message)
        case .completed(let variant):
            AttentionToasts.completedCardToast(variant, title: title, titleTail: titleTail, message: message)
        }
    }
}
