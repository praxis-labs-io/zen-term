/// Why a change to an offline machine's workspace is refused: it needs that machine's server or document.
public enum OfflineRefusal {
    /// `<machine> is not connected, so its workspaces can't change.`, broken at `separator` after `not`.
    public static func message(_ machine: String, breakingAt separator: String = " ") -> String {
        "\(machine) is not\(separator)connected, so its workspaces can't change."
    }

    /// The same refusal for one or more `machines`: `air and pro are not connected, so their workspaces can't change.`
    public static func message(_ machines: [String]) -> String {
        if machines.count == 1 { return message(machines[0]) }
        return "\(SpokenList.joined(machines)) are not connected, so their workspaces can't change."
    }
}
