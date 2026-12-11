#if DEBUG
    import AppKit
    import TerminalKit

    enum GalleryPaneHeaders {
        private nonisolated static let paneControls: [PaneHeader.Control] = [
            .splitHorizontal, .splitVertical, .focusMode, .close,
        ]
        private static let shell = PaneHeader.Content(process: .shell, name: "zsh", path: "~/dev/zen-term")

        static func sections() -> [GallerySection] {
            let hovered = header(shell)
            hovered.forceHoverForGallery()
            let zoomed = header(shell, active: true)
            zoomed.isZoomed = true
            let scrolling = header(shell, active: true)
            scrolling.isScrolling = true
            scrolling.scrollReadout = "1284:17"
            return [
                GallerySection(
                    title: "PaneHeader",
                    rows: [
                        GallerySection.Row(label: "Shell, focused", samples: [header(shell, active: true)]),
                        GallerySection.Row(label: "Unfocused", samples: [header(shell)]),
                        GallerySection.Row(label: "Unfocused, hover", samples: [hovered]),
                        GallerySection.Row(
                            label: "Program",
                            samples: [
                                header(
                                    PaneHeader.Content(
                                        process: ProcessIcon.forProgram("nvim"), name: "nvim", path: "~/dev/zen-term"),
                                    active: true)
                            ]),
                        GallerySection.Row(
                            label: "Agent",
                            samples: [
                                header(
                                    PaneHeader.Content(
                                        process: ProcessIcon.forAgent("claude"), name: "Claude Code",
                                        path: "~/dev/zen-term"),
                                    active: true)
                            ]),
                        GallerySection.Row(label: "Focus mode", samples: [zoomed]),
                        GallerySection.Row(label: "Scroll mode", samples: [scrolling]),
                        GallerySection.Row(label: "Disconnected", samples: [linked(.direct)]),
                        GallerySection.Row(label: "Reconnecting", samples: [linked(.reconnecting)]),
                        GallerySection.Row(label: "Waiting", samples: [linked(.waiting)]),
                        GallerySection.Row(label: "Waiting, headers off", samples: [linked(.waiting, controls: false)]),
                        GallerySection.Row(
                            label: "Machine not connected", samples: [linked(.unreachable(machine: "air"))]),
                        GallerySection.Row(label: "Sized by another Mac", samples: [sized(.machine("air"))]),
                        GallerySection.Row(label: "Sized by another window", samples: [sized(.anotherWindow)]),
                        GallerySection.Row(label: "Drawer", samples: [drawer(active: true)]),
                        GallerySection.Row(label: "Drawer, at rest", samples: [drawer(active: false)]),
                        GallerySection.Row(
                            label: "Scratch", samples: [header(shell, controls: [.hideScratch, .end], active: true)]),
                        GallerySection.Row(
                            label: "Tool float",
                            samples: [
                                header(
                                    PaneHeader.Content(process: .tool, name: "Zen Octo", path: nil),
                                    controls: [.minimize, .end], active: true)
                            ]),
                        GallerySection.Row(
                            label: "Narrow pane",
                            samples: [
                                header(
                                    PaneHeader.Content(
                                        process: .shell, name: "zsh", path: "~/dev/zen-term/Sources/ZenTerm/UI"),
                                    active: true, width: 220)
                            ]),
                    ])
            ]
        }

        private static func linked(_ state: TerminalLinkState, controls: Bool = true) -> PaneHeader {
            let linked = header(shell, active: true)
            linked.linkState = state
            linked.showsControls = controls
            return linked
        }

        private static func sized(_ owner: TerminalSizeOwner) -> PaneHeader {
            let sized = header(shell, active: true)
            sized.sizeOwner = owner
            return sized
        }

        private static func drawer(active: Bool) -> PaneHeader {
            header(shell, controls: [.hideBottomDrawer, .focusMode, .close], active: active)
        }

        private static func header(
            _ content: PaneHeader.Content, controls: [PaneHeader.Control] = paneControls, active: Bool = false,
            width: CGFloat = 480
        ) -> PaneHeader {
            let header = PaneHeader(content: content, controls: controls, onControl: { _ in })
            header.isActive = active
            header.widthAnchor.constraint(equalToConstant: width).isActive = true
            return header
        }
    }
#endif
