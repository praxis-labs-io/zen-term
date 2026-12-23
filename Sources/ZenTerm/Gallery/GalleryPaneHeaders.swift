#if DEBUG
    import AppKit
    import TerminalKit

    enum GalleryPaneHeaders {
        private nonisolated static let paneControls: [PaneHeader.Control] = [
            .splitHorizontal, .splitVertical, .focusMode, .close,
        ]
        private static let shell = PaneHeader.Content(process: .shell, name: "zsh", path: "~/dev/zen-term")

        static func sections() -> [GallerySection] {
            let zoomed = header(shell)
            zoomed.isZoomed = true
            let scrolling = header(shell)
            scrolling.isScrolling = true
            scrolling.scrollReadout = "1284:17"
            return [
                GallerySection(
                    title: "PaneHeader",
                    rows: [
                        GallerySection.Row(label: "Shell", samples: [header(shell)]),
                        GallerySection.Row(
                            label: "Program",
                            samples: [
                                header(
                                    PaneHeader.Content(
                                        process: ProcessIcon.forProgram("nvim"), name: "nvim", path: "~/dev/zen-term"))
                            ]),
                        GallerySection.Row(
                            label: "Agent",
                            samples: [
                                header(
                                    PaneHeader.Content(
                                        process: ProcessIcon.forAgent("claude"), name: "Claude Code",
                                        path: "~/dev/zen-term"))
                            ]),
                        GallerySection.Row(
                            label: "Pane with a parent agent",
                            samples: [header(shell, controls: [.moveToFloat] + paneControls)]),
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
                        GallerySection.Row(
                            label: "Drawer",
                            samples: [header(shell, controls: [.hideBottomDrawer, .focusMode, .close])]),
                        GallerySection.Row(
                            label: "Scratch", samples: [header(shell, controls: ToolFloat.scratch.headerControls)]),
                        GallerySection.Row(
                            label: "Tool float",
                            samples: [
                                header(
                                    PaneHeader.Content(process: .tool, name: "Zen Octo", path: nil),
                                    controls: [.minimize, .end])
                            ]),
                        GallerySection.Row(
                            label: "Narrow pane",
                            samples: [
                                header(
                                    PaneHeader.Content(
                                        process: .shell, name: "zsh", path: "~/dev/zen-term/Sources/ZenTerm/UI"),
                                    width: 220)
                            ]),
                    ])
            ]
        }

        private static func linked(_ state: TerminalLinkState, controls: Bool = true) -> PaneHeader {
            let linked = header(shell)
            linked.linkState = state
            linked.showsControls = controls
            return linked
        }

        private static func sized(_ owner: TerminalSizeOwner) -> PaneHeader {
            let sized = header(shell)
            sized.sizeOwner = owner
            return sized
        }

        private static func header(
            _ content: PaneHeader.Content, controls: [PaneHeader.Control] = paneControls, width: CGFloat = 480
        ) -> PaneHeader {
            let header = PaneHeader(content: content, controls: controls, onControl: { _ in })
            header.widthAnchor.constraint(equalToConstant: width).isActive = true
            return header
        }
    }
#endif
