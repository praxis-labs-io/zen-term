/// A terminal's address as a server names it: `t7` on its own machine, `air/t7` on the machine it added as `air`.
public enum TerminalAddress {
    /// The added machine `address` names, as `air` in `air/t7`. Nil for a terminal on the server's own machine.
    public static func machine(of address: String) -> String? {
        address.firstIndex(of: "/").map { String(address[..<$0]) }
    }

    /// The address here of the terminal a `zen.parent` or `zen.place` label on the terminal at `child` names: bare
    /// beside it, or its machine's server id and its terminal across machines. `name` gives the machine a server id
    /// names here, nil for this server's own, or nothing for an unknown id, which makes the answer nil.
    public static func labeled(_ label: String, besideTerminalAt child: String, name: (String) -> String??) -> String? {
        guard let slash = label.firstIndex(of: "/") else { return machine(of: child).map { "\($0)/\(label)" } ?? label }
        let terminal = label[label.index(after: slash)...]
        guard let machine = name(String(label[..<slash])) else { return nil }
        return machine.map { "\($0)/\(terminal)" } ?? String(terminal)
    }
}
