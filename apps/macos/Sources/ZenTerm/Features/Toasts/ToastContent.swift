import PaneKit
import ZenTermCore

struct ToastContent: Equatable {
    let variant: NoticeVariant
    let title: String
    let titleTail: String?
    let message: String?
    let icon: String?
    let messageLabels: Set<String>

    init(
        variant: NoticeVariant, title: String, titleTail: String? = nil, message: String?,
        icon: String? = nil, messageLabels: Set<String> = []
    ) {
        self.variant = variant
        self.title = title
        self.titleTail = titleTail
        self.message = message
        self.icon = icon
        self.messageLabels = messageLabels
    }

    init(_ notice: Notice) {
        self.init(variant: notice.variant, title: notice.title, message: notice.message)
    }
}

extension PaneKit.Direction {
    var shared: ZenTermCore.Direction {
        switch self {
        case .left: .left
        case .right: .right
        case .up: .up
        case .down: .down
        }
    }
}
