#if DEBUG
    import AppKit

    enum GalleryButtons {
        static let variants: [AppButton.Variant] = [.primary, .secondary, .muted, .destructive, .link, .quietLink]

        static func sections() -> [GallerySection] {
            [appButtons(), iconButtons(), keepAwakeIndicators(), keycaps(), stateDots()]
        }

        static func title(for variant: AppButton.Variant) -> String {
            switch variant {
            case .primary: return "Primary"
            case .secondary: return "Secondary"
            case .muted: return "Muted"
            case .destructive: return "Destructive"
            case .link: return "Link"
            case .quietLink: return "Quiet link"
            }
        }

        private static func appButtons() -> GallerySection {
            var rows: [GallerySection.Row] = []
            for variant in variants {
                rows.append(GallerySection.Row(label: title(for: variant), samples: states(of: variant)))
            }
            rows.append(GallerySection.Row(label: "Link with an arrow", samples: arrowLinks()))
            rows.append(GallerySection.Row(label: "Symbol only", samples: symbolButtons()))
            return GallerySection(title: "AppButton", rows: rows)
        }

        private static func states(of variant: AppButton.Variant) -> [NSView] {
            let rest = AppButton(title: "Rest", variant: variant)
            let hover = hovered(AppButton(title: "Hover", variant: variant))
            let focused = AppButton(title: "Focused", variant: variant)
            focused.forceFocusForGallery()
            let disabled = AppButton(title: "Disabled", variant: variant)
            disabled.isEnabled = false
            return [rest, hover, focused, disabled]
        }

        private static func arrowLinks() -> [NSView] {
            [
                AppButton(title: "Back to Machines", variant: .link, arrow: .back),
                AppButton(title: "Show Details", variant: .link, arrow: .within),
                AppButton(title: "View on GitHub", variant: .link, arrow: .outside),
                hovered(AppButton(title: "Hover", variant: .link, arrow: .outside)),
                AppButton(title: "Quiet", variant: .quietLink, arrow: .within),
                AppButton(variant: .quietLink, arrow: .folded),
                AppButton(variant: .quietLink, arrow: .unfolded),
            ]
        }

        private static func symbolButtons() -> [NSView] {
            let rest = variants.map { AppButton(variant: $0, symbol: "plus") }
            let hover = hovered(AppButton(variant: .muted, symbol: "plus"))
            return rest + [hover]
        }

        private static func hovered(_ button: AppButton) -> AppButton {
            let entered = NSEvent.enterExitEvent(
                with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)
            if let entered { button.mouseEntered(with: entered) }
            return button
        }

        private static func iconButtons() -> GallerySection {
            let hovered = iconButton()
            hovered.forceHoverForGallery()
            let active = iconButton()
            active.isActive = true
            let live = iconButton()
            live.activity = .live
            let warning = iconButton()
            warning.activity = .warning
            return GallerySection(
                title: "IconButton",
                rows: [
                    GallerySection.Row(label: "Rest", samples: [iconButton()]),
                    GallerySection.Row(label: "Hover", samples: [hovered]),
                    GallerySection.Row(label: "Active", samples: [active]),
                    GallerySection.Row(label: "Rests filled", samples: [iconButton(restsFilled: true)]),
                    GallerySection.Row(label: "Live in the background", samples: [live]),
                    GallerySection.Row(label: "Warning in the background", samples: [warning]),
                ])
        }

        private static func keepAwakeIndicators() -> GallerySection {
            typealias Content = KeepAwakeIndicator.Content
            let states: [(String, Content)] = [
                ("Off", Content()),
                ("On, until turned off", Content(isOn: true)),
                ("On, until agents finish", Content(isOn: true, detail: "3 agents")),
                ("On, timed, display too", Content(isOn: true, keepsDisplayOn: true, detail: "42m")),
                ("Grace", Content(isOn: true, detail: "ending in 45s")),
                ("Near the battery stop", Content(isOn: true, detail: "42m", isBatteryLow: true)),
            ]
            let hovered = KeepAwakeIndicator {}
            hovered.render(Content(isOn: true, detail: "3 agents"))
            hovered.forceHoverForGallery()
            return GallerySection(
                title: "KeepAwakeIndicator",
                rows: states.map { label, content in
                    let indicator = KeepAwakeIndicator {}
                    indicator.render(content)
                    return GallerySection.Row(label: label, samples: [indicator])
                } + [GallerySection.Row(label: "Hover", samples: [hovered])])
        }

        private static func stateDots() -> GallerySection {
            GallerySection(
                title: "StateDot",
                rows: [
                    GallerySection.Row(
                        label: "Blocked, done, idle, live, online, warning, working",
                        samples: StateDot.State.allCases.map { StateDot($0) })
                ])
        }

        private static func iconButton(restsFilled: Bool = false) -> IconButton {
            IconButton(
                symbol: "sidebar.left", accessibilityLabel: "Toggle sidebar", shortcut: { "⌘B" },
                restsFilled: restsFilled, onClick: {})
        }

        private static func keycaps() -> GallerySection {
            let shortcut = "⌘⇧P"
            return GallerySection(
                title: "KeycapView",
                rows: [
                    GallerySection.Row(label: "Chip", samples: [KeycapView(shortcut: shortcut, style: .chip)]),
                    GallerySection.Row(label: "Plain", samples: [KeycapView(shortcut: shortcut, style: .plain)]),
                ])
        }
    }
#endif
