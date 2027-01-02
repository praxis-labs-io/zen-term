struct ToastContent: Equatable {
    let variant: ToastVariant
    let title: String
    let titleTail: String?
    let message: String?
    let icon: String?
    let messageLabels: Set<String>

    init(
        variant: ToastVariant, title: String, titleTail: String? = nil, message: String?,
        icon: String? = nil, messageLabels: Set<String> = []
    ) {
        self.variant = variant
        self.title = title
        self.titleTail = titleTail
        self.message = message
        self.icon = icon
        self.messageLabels = messageLabels
    }
}
