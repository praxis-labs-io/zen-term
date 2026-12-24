#if DEBUG
    // The releases the simulator offers, read through the feed's own parser so they match what an appcast gives.
    extension UpdateSimulator {
        static let release = simulated(
            description: """
                - Work on Linux over SSH: Open a Linux machine's workspaces, panes and agents in this window.
                - Open pages beside your terminal: Keep a site, a local dev server or a file in a pane, drawer or float.
                - Make the palette yours: Favorite commands and change their shortcuts in the command palette.
                """,
            highlights: "v1:server,globe,terminal")

        static let criticalRelease = simulated(
            description: """
                - Pages can't read files outside their folder: Opening an untrusted page no longer exposes other files.
                - Saved logins stay on their machine: A remote session can't ask for a login saved on this Mac.
                """,
            highlights: "v1:key-round,server", isCritical: true)

        static let longRelease = simulated(
            description: """
                - Work on Linux over SSH: Open a Linux machine's workspaces, panes and agents in this window, and pick up \
                where you left off when the connection drops and comes back.
                - Open pages beside your terminal: Keep a site, a local dev server or a file in a pane, drawer or float, \
                with its own history, zoom and address.
                - Make the palette yours: Favorite commands and change their shortcuts in the command palette, without \
                opening the config file.
                - See which agent needs you: The sidebar lists every agent in every workspace, with the ones waiting on \
                an answer first.
                - Keep secrets out of your shell history: A pasted token is masked in the pane and left out of the \
                history file.
                - Move a pane anywhere: Drag it to another tab, drawer or window, and the program inside keeps running.
                """,
            highlights: "v1:server,globe,terminal,terminal,key-round,terminal")

        static let legacyRelease = simulated(
            description: """
                - Find keeps its place when the pane resizes
                - Fixed: floats reopen at the size you left them
                """)

        static let releaseWithoutNotes = simulated()
        static let newerRelease = simulated(
            version: "9.9.10", description: "- Search opens where you left it")

        private static func simulated(
            version: String = "9.9.9", description: String? = nil, highlights: String? = nil, isCritical: Bool = false
        ) -> AppUpdate.Release {
            AppUpdate.Release(
                version: version, notes: ReleaseFeed.notes(description: description, highlights: highlights),
                notesURL: ReleaseFeed.notesURL(version: version), isCritical: isCritical)
        }
    }
#endif
