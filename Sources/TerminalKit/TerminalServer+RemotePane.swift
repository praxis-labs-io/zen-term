import AppKit
import ServerKit

extension TerminalServer {
    /// The pane whose view is or holds `responder` when it runs on another machine, connected or not: its server
    /// address and its surface. Nil for a pane on this Mac or no pane.
    public func remotePane(at responder: NSResponder?) -> (address: String, surface: TerminalSurface)? {
        guard let view = responder as? NSView else { return nil }
        for link in links.values {
            guard let surface = link.surface, view.isDescendant(of: surface.view), let address = link.address,
                TerminalAddress.machine(of: address) != nil
            else { continue }
            return (address, surface)
        }
        return nil
    }
}
