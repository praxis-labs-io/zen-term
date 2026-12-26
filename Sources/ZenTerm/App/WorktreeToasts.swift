enum WorktreeToasts {
    static func newWorktreeMissing(name: String) -> ToastContent {
        ToastContent(
            variant: .warning, title: "Couldn't Open New Worktree",
            message: "\(name) is no longer in the workspaces file.")
    }

    static func editWorkspaceMissing(name: String) -> ToastContent {
        ToastContent(
            variant: .warning, title: "Couldn't Open Edit Workspace",
            message: "\(name) is no longer in the workspaces file.")
    }

    static func createFailed(reason: String) -> ToastContent {
        ToastContent(variant: .warning, title: "Couldn't Create the Worktree", message: reason)
    }

    static func carryLost(_ lost: String) -> ToastContent {
        ToastContent(variant: .warning, title: "Couldn't Copy Everything", message: "\(lost).")
    }

    static func openInAnotherWindow(name: String) -> ToastContent {
        ToastContent(
            variant: .info, title: "Open in Another Window",
            message: "Close \(name) from the window it is open in.")
    }

    static func removeUnlisted(name: String) -> ToastContent {
        removeFailed(name: name, reason: "Git no longer lists it as a worktree.")
    }

    static func alreadyRemoving(name: String) -> ToastContent {
        ToastContent(
            variant: .info, title: "Removing \(name)", message: "Its workspace closes once the folder is gone.")
    }

    static func removeFailed(name: String, reason: String) -> ToastContent {
        ToastContent(variant: .warning, title: "Couldn't Remove \(name)", message: reason)
    }
}
