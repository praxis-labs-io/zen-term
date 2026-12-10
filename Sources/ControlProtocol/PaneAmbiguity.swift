/// Why a pane argument is refused when it is one pane's name and another pane's terminal address.
public enum PaneAmbiguity {
    /// `<name> is the name of pane <named> and the address of pane <addressed>.`, each pane as zen takes it.
    public static func message(_ name: String, named: String, addressed: String) -> String {
        "\(name) is the name of pane \(named) and the address of pane \(addressed)."
    }
}
