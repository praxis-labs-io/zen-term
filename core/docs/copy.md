# Copy

For any word a person outside the project reads: text in an app, `docs/config/`, the README and release notes.

- **Say what it does.** No adverbs and no praise.
- **One word per thing.** Pane, not split. Workspace, not project or repo. Shortcut, not keybind. Copy, not carry.
- **Names keep their own casing:** zen, Keep Awake.
- **Title Case** for buttons, window and toast titles, headings, menu items, palette commands, hint labels and state words, such as Not Connected and Needs Login.
- **Sentence case** for messages, captions, tooltips, placeholders and empty states.
- **A title that needs a break takes a colon.**
- **A confirmation says what will happen.** It never asks whether the person is sure.
- **Cancel backs out of a choice. Dismiss clears something that only informs.** A button that does one thing names it.
- **Never write a shortcut a person can change.** Read it from the keymap. On the Mac that is `CommandCatalog.spec(for:).shortcut`.
- **Release notes are for the person downloading.** They aren't a list of commits.

`bin/lint` refuses an em dash, a few hype words and a written-out modifier key, and says why.
