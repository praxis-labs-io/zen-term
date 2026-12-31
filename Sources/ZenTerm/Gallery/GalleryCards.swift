import WorktreeKit

#if DEBUG
    import AppKit

    enum GalleryCards {
        static func sections() -> [GallerySection] {
            [cards(), litGlass(), modalParts(), toastStack(), hoverCards(), dividersAndEmptyStates()]
        }

        private static func cards() -> GallerySection {
            GallerySection(
                title: "CardChrome",
                rows: [
                    GallerySection.Row(label: "Edge and shadow", samples: [card()])
                ])
        }

        private static func litGlass() -> GallerySection {
            GallerySection(
                title: "LitGlassView",
                rows: [
                    GallerySection.Row(label: "Glow at top left", samples: [glass(.corner(.topLeft))]),
                    GallerySection.Row(label: "Glow at bottom left", samples: [glass(.corner(.bottomLeft))]),
                    GallerySection.Row(
                        label: "Shared light over a card and a tile",
                        samples: [glass(.shared(.card)), glass(.shared(.tile))]),
                ])
        }

        private static func glass(_ lighting: LitGlassView.Lighting) -> NSView {
            let glass = LitGlassView(lighting: lighting)
            glass.placeLight(at: NSPoint(x: Self.sampleSize.width / 2, y: Self.sampleSize.height))
            glass.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                glass.widthAnchor.constraint(equalToConstant: Self.sampleSize.width),
                glass.heightAnchor.constraint(equalToConstant: Self.sampleSize.height),
            ])
            return glass
        }

        private static func modalParts() -> GallerySection {
            GallerySection(
                title: "ModalHeader and ModalActionBar",
                rows: [
                    GallerySection.Row(label: "Header", samples: [sized(ModalHeader(title: "Report an Issue"))]),
                    GallerySection.Row(
                        label: "Bar",
                        samples: [
                            sized(
                                ModalActionBar(trailing: [
                                    AppButton(title: "Cancel", variant: .secondary),
                                    AppButton(title: "Create", variant: .primary),
                                ]))
                        ]),
                    GallerySection.Row(
                        label: "Bar with destructive",
                        samples: [
                            sized(
                                ModalActionBar(
                                    leading: [AppButton(title: "Delete", variant: .destructive)],
                                    trailing: [
                                        AppButton(title: "Cancel", variant: .secondary),
                                        AppButton(title: "Save", variant: .primary),
                                    ]))
                        ]),
                    GallerySection.Row(
                        label: "Bar with notice",
                        samples: [
                            sized(
                                ModalActionBar(
                                    leading: [
                                        modalNotice("Folder moved"), AppButton(title: "Undo", variant: .secondary),
                                    ],
                                    trailing: [
                                        AppButton(title: "Cancel", variant: .secondary),
                                        AppButton(title: "Add", variant: .primary),
                                    ]))
                        ]),
                ])
        }

        private static func dividersAndEmptyStates() -> GallerySection {
            let vertical = Divider(.vertical)
            vertical.heightAnchor.constraint(equalToConstant: sampleSize.height).isActive = true
            return GallerySection(
                title: "Divider and EmptyStateLabel",
                rows: [
                    GallerySection.Row(label: "Horizontal", samples: [sized(Divider())]),
                    GallerySection.Row(label: "Vertical", samples: [vertical]),
                    GallerySection.Row(
                        label: "Empty state",
                        samples: [
                            sized(
                                EmptyStateLabel("No items to show."))
                        ]),
                ])
        }

        private static func sized(_ view: NSView) -> NSView {
            view.widthAnchor.constraint(equalToConstant: ConfirmCard.width).isActive = true
            return view
        }

        private static func modalNotice(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.font = ChromeType.font(.small)
            label.textColor = Theme.current.chrome.ink(.subtle)
            return label
        }

        private static let sampleSize = NSSize(width: 220, height: 80)

        private static func card() -> NSView {
            let card = CardView()
            card.translatesAutoresizingMaskIntoConstraints = false
            CardChrome.apply(to: card)
            NSLayoutConstraint.activate([
                card.widthAnchor.constraint(equalToConstant: Self.sampleSize.width),
                card.heightAnchor.constraint(equalToConstant: Self.sampleSize.height),
            ])
            return card
        }

        private static func toastStack() -> GallerySection {
            GallerySection(
                title: "ToastPile",
                rows: [
                    GallerySection.Row(label: "Folded", samples: [pileOfThree(unfolded: false)]),
                    GallerySection.Row(label: "Unfolded", samples: [pileOfThree(unfolded: true)]),
                ])
        }

        private static func pileOfThree(unfolded: Bool) -> ToastPile {
            let pile = ToastPile(foldsOnClickOutside: !unfolded)
            pile.add(toast(ToastContent(variant: .positive, title: "Worktree Created", message: nil)))
            pile.add(
                toast(
                    ToastContent(
                        variant: .info, title: "Config Reloaded",
                        message: "2 changes applied. Open panes keep their font size.")))
            pile.add(toast(ToastContent(variant: .warning, title: "Couldn't Connect to devbox", message: nil)))
            if unfolded { pile.unfold() }
            return pile
        }

        private static func toast(
            _ content: ToastContent, actions: [ToastAction] = [], showsClose: Bool = false
        ) -> ToastView {
            ToastView(content: content, actions: actions, showsClose: showsClose)
        }

        private static func hoverCards() -> GallerySection {
            GallerySection(
                title: "HoverCardView",
                rows: [
                    GallerySection.Row(
                        label: "Tooltip line", samples: [ChromeTooltip(label: "New tab", shortcut: nil)]),
                    GallerySection.Row(
                        label: "Tooltip with shortcut", samples: [ChromeTooltip(label: "New tab", shortcut: "⌘T")]),
                    GallerySection.Row(
                        label: "Tooltip paragraph",
                        samples: [
                            ChromeTooltip(
                                label:
                                    "Opens the workspace with this pane focused, so the cursor lands where you left it.",
                                shortcut: nil, style: .paragraph)
                        ]),
                    GallerySection.Row(
                        label: "Tooltip with chip",
                        samples: [
                            ChromeTooltip(
                                label: "zsh", shortcut: nil, style: .title, process: .workspace,
                                detail: "~/Dev/zen-term")
                        ]),
                    GallerySection.Row(
                        label: "Tooltip on a drop",
                        samples: [
                            ChromeTooltip(label: "Bottom Drawer", shortcut: nil, tone: .takes),
                            ChromeTooltip(label: "No Room", shortcut: nil, tone: .refused),
                        ]),
                    GallerySection.Row(
                        label: "Link preview",
                        samples: [LinkPreviewView(url: "https://example.com/docs/config/general#window-chrome")]),
                ])
        }
    }
#endif
