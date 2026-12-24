import WorktreeKit

#if DEBUG
    import AppKit

    enum GalleryFields {
        private static let width: CGFloat = 260
        private static let longError =
            "That name is already used by another workspace in this window, so pick a different one."

        static func sections() -> [GallerySection] {
            [
                boxes(), numberSteppers(), labeledFields(), errors(), connectionBoxes(), keybindChips(), iconPickers(),
                workspaceDrawing(),
            ]
        }

        private static func boxes() -> GallerySection {
            let field = FieldBox(placeholder: "Workspace name")
            let filledField = FieldBox(placeholder: "Workspace name")
            filledField.setText("api-server")
            let focusedField = FieldBox(placeholder: "Workspace name")
            focusedField.forceFocusForGallery()
            let hiddenField = FieldBox(placeholder: "Password", hidesText: true)
            hiddenField.setText("correct horse")
            let focusedArea = TextAreaBox(placeholder: "Describe what happened", minHeight: 72)
            focusedArea.forceFocusForGallery()
            let area = TextAreaBox(placeholder: "Describe what happened", minHeight: 72)
            let filledArea = TextAreaBox(placeholder: "Describe what happened", minHeight: 72)
            filledArea.setText("The sidebar stopped updating after I closed the last pane in a tab.")
            let selectedArea = TextAreaBox(placeholder: "Describe what happened", minHeight: 72)
            selectedArea.setText("The sidebar stopped updating after I closed the last pane in a tab.")
            selectedArea.textView.setSelectedRange(NSRange(location: 4, length: 7))
            return GallerySection(
                title: "FieldBox and TextAreaBox",
                rows: [
                    GallerySection.Row(label: "Field placeholder", samples: [sized(field)]),
                    GallerySection.Row(label: "Field filled", samples: [sized(filledField)]),
                    GallerySection.Row(label: "Field focused", samples: [sized(focusedField)]),
                    GallerySection.Row(label: "Field hiding its text", samples: [sized(hiddenField)]),
                    GallerySection.Row(label: "Area placeholder", samples: [sized(area)]),
                    GallerySection.Row(label: "Area filled", samples: [sized(filledArea)]),
                    GallerySection.Row(label: "Area focused", samples: [sized(focusedArea)]),
                    GallerySection.Row(label: "Area selected", samples: [sized(selectedArea)]),
                ])
        }

        private static func numberSteppers() -> GallerySection {
            let rest = NumberStepper(range: 1...10, step: 2, unit: "px", value: 5)
            let focused = NumberStepper(range: 1...10, step: 2, unit: "px", value: 5)
            focused.forceFocusForGallery()
            let lower = NumberStepper(range: 1...10, step: 2, unit: "px", value: 1)
            let upper = NumberStepper(range: 1...10, step: 2, unit: "px", value: 10)
            let disabled = NumberStepper(range: 1...10, step: 2, unit: "px", value: 5)
            disabled.isEnabled = false
            return GallerySection(
                title: "NumberStepper",
                rows: [
                    GallerySection.Row(label: "Rest", samples: [sized(rest)]),
                    GallerySection.Row(label: "Focused", samples: [sized(focused)]),
                    GallerySection.Row(label: "At lower limit", samples: [sized(lower)]),
                    GallerySection.Row(label: "At upper limit", samples: [sized(upper)]),
                    GallerySection.Row(label: "Disabled", samples: [sized(disabled)]),
                ])
        }

        private static func labeledFields() -> GallerySection {
            let withMessage = labeled("Name", required: true)
            withMessage.setMessage("Name is already taken")
            return GallerySection(
                title: "LabeledField and SectionCaption",
                rows: [
                    GallerySection.Row(label: "Caption optional", samples: [sized(labeled("Branch", required: false))]),
                    GallerySection.Row(label: "Caption required", samples: [sized(labeled("Name", required: true))]),
                    GallerySection.Row(label: "Message shown", samples: [sized(withMessage)]),
                ])
        }

        private static func labeled(_ caption: String, required: Bool) -> LabeledField {
            LabeledField(caption: SectionCaption(caption, required: required), control: FieldBox(placeholder: caption))
        }

        private static func errors() -> GallerySection {
            let oneLine = FormErrorLabel(maximumLines: 1)
            oneLine.show(longError)
            let wrapping = FormErrorLabel()
            wrapping.show(longError)
            let working = FormMessageLine()
            working.showProgress("Reaching build-box…")
            let result = FormMessageLine()
            result.show("Added build-box.", tone: .muted)
            return GallerySection(
                title: "FormErrorLabel and FormMessageLine",
                rows: [
                    GallerySection.Row(label: "One line", samples: [sized(oneLine)]),
                    GallerySection.Row(label: "Wrapping", samples: [sized(wrapping)]),
                    GallerySection.Row(label: "Line working", samples: [sized(working)]),
                    GallerySection.Row(label: "Line with a result", samples: [sized(result)]),
                ])
        }

        private static func connectionBoxes() -> GallerySection {
            let target = "me@build-box.local"
            let box = { (word: String, action: String, line: String, tone: FormErrorLabel.Tone, working: Bool) in
                let box = ConnectionBox()
                box.action.setTitle(action)
                box.action.isEnabled = !working
                box.show(word: word, address: target, line: line, tone: tone, working: working)
                return sized(box)
            }
            return GallerySection(
                title: "ConnectionBox",
                rows: [
                    GallerySection.Row(
                        label: "At rest",
                        samples: [box("Connected", "Reconnect", "Its server matches this Mac's.", .muted, false)]),
                    GallerySection.Row(
                        label: "Working",
                        samples: [box("Needs Login", "Log In", "Logging in to build-box…", .muted, true)]),
                    GallerySection.Row(
                        label: "Failed",
                        samples: [
                            box(
                                "Needs Login", "Log In", "Couldn't log in to build-box: the connection timed out.",
                                .destructive, false)
                        ]),
                ])
        }

        private static func keybindChips() -> GallerySection {
            let chip = { () -> KeybindChip in
                let chip = KeybindChip()
                chip.render(shortcut: "⌘⇧P")
                return chip
            }
            let focused = chip()
            focused.setKeyboardFocus(true)
            let capturing = chip()
            capturing.setCapturing(true)
            return GallerySection(
                title: "KeybindChip",
                rows: [
                    GallerySection.Row(label: "Rest", samples: [chip()]),
                    GallerySection.Row(label: "Focused, capturing", samples: [focused, capturing]),
                ])
        }

        private static func iconPickers() -> GallerySection {
            let focused = IconPickerField(selected: "terminal")
            focused.forceFocusForGallery()
            return GallerySection(
                title: "IconPickerField",
                rows: [
                    GallerySection.Row(label: "Rest", samples: [IconPickerField(selected: "terminal")]),
                    GallerySection.Row(label: "Focused", samples: [focused]),
                ])
        }

        private static func workspaceDrawing() -> GallerySection {
            let field = { () -> RegionCommandField in
                let field = RegionCommandField(region: .main)
                field.translatesAutoresizingMaskIntoConstraints = false
                field.heightAnchor.constraint(equalToConstant: WorkspaceTabDrawing.bottomHeight).isActive = true
                return sized(field)
            }
            let rail = { () -> DrawerRail in
                let rail = DrawerRail(region: .bottom)
                rail.translatesAutoresizingMaskIntoConstraints = false
                rail.heightAnchor.constraint(equalToConstant: ChromeMetrics.Height.control).isActive = true
                return sized(rail)
            }
            let focusedField = field()
            focusedField.forceFocusForGallery()
            let focusedRail = rail()
            focusedRail.setKeyboardFocus(true)
            return GallerySection(
                title: "RegionCommandField and DrawerRail",
                rows: [
                    GallerySection.Row(label: "Field rest", samples: [field()]),
                    GallerySection.Row(label: "Field focused", samples: [focusedField]),
                    GallerySection.Row(label: "Rail rest", samples: [rail()]),
                    GallerySection.Row(label: "Rail focused", samples: [focusedRail]),
                ])
        }

        private static func sized<View: NSView>(_ view: View) -> View {
            view.widthAnchor.constraint(equalToConstant: width).isActive = true
            return view
        }
    }
#endif
