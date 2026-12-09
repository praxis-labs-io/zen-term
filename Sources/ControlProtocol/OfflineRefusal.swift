/// Why a change to an offline machine's workspace is refused: it needs that machine's server or document.
public enum OfflineRefusal {
    /// `<machine> is not connected, so its workspaces can't change.`, broken at `separator` after `so`.
    public static func message(_ machine: String, breakingAt separator: String = " ") -> String {
        "\(machine) is not connected, so\(separator)its workspaces can't change."
    }
}
