import ZenTermCore

#if DEBUG
    import AppKit

    final class ComponentGalleryWindow: NSObject, NSWindowDelegate {
        static let shared = ComponentGalleryWindow()

        private enum LiveState: Int {
            case list, noMatches, rename
        }

        private static let inset: CGFloat = ChromeMetrics.Spacing.s20

        private let theme = GalleryTheme()
        private var window: NSWindow?
        private var themeEntries: [ThemeEntry] = []
        private var pickedThemeName: String?
        private var liveState = LiveState.list
        private var liveDropdown: Dropdown?
        private var liveCheckbox: CheckboxDropdown?
        private var renameChip: WorkspaceTabChip?
        private var observers: [NSObjectProtocol] = []
        private lazy var fieldEditor = ChromeTextView.makeFieldEditor()

        func show() {
            let window = window ?? build()
            observe(window)
            rebuild()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }

        func windowWillClose(_ notification: Notification) {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            window?.makeFirstResponder(nil)
            theme.restore()
        }

        func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
            client is NSTextField ? fieldEditor : nil
        }

        private func build() -> NSWindow {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1000, height: 900),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false)
            window.title = "Component Gallery"
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 900, height: 640)
            window.delegate = self
            window.center()
            self.window = window
            return window
        }

        private func observe(_ window: NSWindow) {
            guard observers.isEmpty else { return }
            let center = NotificationCenter.default
            observers = [
                center.addObserver(forName: .configDidChange, object: nil, queue: nil) { [weak self] _ in
                    MainActor.assumeIsolated { self?.configDidReload() }
                },
                center.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: window, queue: nil) {
                    [weak self] _ in
                    MainActor.assumeIsolated { self?.openLiveState() }
                },
            ]
        }

        private func configDidReload() {
            theme.configDidReload()
            pickedThemeName = nil
            rebuild()
        }

        private func rebuild() {
            guard let window else { return }
            window.makeFirstResponder(nil)
            window.backgroundColor = Theme.current.chrome.background.nsColor
            window.contentView = makeContent()
            DispatchQueue.main.async { [weak self] in self?.openLiveState() }
        }

        private func makeContent() -> NSView {
            let chrome = Theme.current.chrome
            let root = NSView()
            root.wantsLayer = true
            root.layer?.backgroundColor = chrome.background.nsColor.cgColor

            let pinned = makePinnedPane()
            let divider = Divider()
            let body = makeBody()

            for view in [body, divider, pinned] { root.addSubview(view) }
            NSLayoutConstraint.activate([
                pinned.topAnchor.constraint(equalTo: root.topAnchor, constant: Self.inset),
                pinned.bottomAnchor.constraint(equalTo: divider.topAnchor, constant: -Self.inset),
                pinned.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Self.inset),
                pinned.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -Self.inset),
                divider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                divider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                body.topAnchor.constraint(equalTo: divider.bottomAnchor),
                body.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                body.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                body.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            ])
            return root
        }

        private func makePinnedPane() -> NSView {
            let live = SegmentedControl(
                options: ["List", "No matches", "Rename"], selectedIndex: liveState.rawValue,
                notifiesOnReselect: true
            ) { [weak self] index in self?.selectLiveState(index) }
            let controls = NSStackView(views: [
                SectionCaption("Theme"), makeThemeDropdown(),
                SectionCaption("Live state"), live,
            ])
            controls.orientation = .horizontal
            controls.alignment = .centerY
            controls.spacing = ChromeMetrics.Spacing.s10
            controls.setCustomSpacing(Self.inset, after: controls.arrangedSubviews[1])

            let dropdown = GalleryPickers.liveDropdown()
            let checkbox = GalleryPickers.liveCheckboxDropdown()
            let chip = GalleryTabs.renameChip()
            liveDropdown = dropdown
            liveCheckbox = checkbox
            renameChip = chip
            let samples = NSStackView(views: [dropdown, checkbox, GalleryTabs.host(chip)])
            samples.orientation = .horizontal
            samples.alignment = .centerY
            samples.spacing = Self.inset

            let pane = NSStackView(views: [controls, samples])
            pane.orientation = .vertical
            pane.alignment = .leading
            pane.spacing = ChromeMetrics.Spacing.s16
            pane.translatesAutoresizingMaskIntoConstraints = false
            return pane
        }

        private func makeThemeDropdown() -> Dropdown {
            themeEntries = ThemeCatalog.entries()
            let name = pickedThemeName ?? GeneralConfig.current.themeName ?? ThemeCatalog.defaultThemeName
            let selected = themeEntries.firstIndex { $0.name == name } ?? 0
            let items = SettingsAppearanceSection.themeItems(themeEntries, selected: selected)
            let dropdown = Dropdown(items: items, selectedIndex: selected) { [weak self] index in
                self?.pickTheme(index)
            }
            dropdown.widthAnchor.constraint(equalToConstant: GalleryPickers.width).isActive = true

            let entries = themeEntries
            Task { [weak dropdown] in
                let labeled = await ThemeCatalog.readingLightness(of: entries)
                guard let dropdown else { return }
                SettingsAppearanceSection.relabel(dropdown, with: labeled)
            }
            return dropdown
        }

        private func makeBody() -> NSView {
            let sections =
                GalleryButtons.sections() + GalleryFields.sections() + GalleryPickers.sections()
                + GalleryCards.sections() + GallerySettings.sections() + GalleryToasts.sections()
                + GalleryConfirms.sections() + [GalleryRowMenu.section()]
                + GalleryTabs.sections() + GalleryPaneHeaders.sections() + GalleryType.sections()
            let stack = NSStackView(views: sections)
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = ChromeMetrics.Spacing.s32
            stack.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate(sections.map { $0.widthAnchor.constraint(equalTo: stack.widthAnchor) })

            let document = FlippedView()
            document.translatesAutoresizingMaskIntoConstraints = false
            document.addSubview(stack)
            let scroll = FadingScrollView(document: document)
            NSLayoutConstraint.activate([
                document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
                document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
                document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
                stack.topAnchor.constraint(equalTo: document.topAnchor, constant: Self.inset),
                stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: Self.inset),
                stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -Self.inset),
                stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -Self.inset),
            ])
            return scroll
        }

        private func pickTheme(_ index: Int) {
            guard themeEntries.indices.contains(index) else { return }
            let name = themeEntries[index].name
            pickedThemeName = name
            theme.apply(themeName: name)
            DispatchQueue.main.async { [weak self] in self?.rebuild() }
        }

        private func selectLiveState(_ index: Int) {
            liveState = LiveState(rawValue: index) ?? .list
            window?.makeFirstResponder(nil)
            DispatchQueue.main.async { [weak self] in self?.openLiveState() }
        }

        private func openLiveState() {
            guard let window, window.isVisible else { return }
            liveCheckbox?.openList()
            if liveState == .rename {
                renameChip?.beginRename()
                return
            }
            guard let dropdown = liveDropdown, !dropdown.isPopoverOpen else { return }
            dropdown.openList()
            if liveState == .noMatches {
                dropdown.setQuery("zzz")
            } else {
                dropdown.moveHighlight(1)
            }
        }
    }
#endif
