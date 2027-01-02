import Foundation
import PaneKit
import ServerKit

// Nav tokens (`$ZEN_PANE`) are unique across windows, unlike `PaneID`. Main-thread only.
final class NavRegistry {
    static let shared = NavRegistry(defaults: .standard)

    // Per flavor: a relaunch serves the socket paths that a surviving shell's old `$ZEN_PANE` still reaches.
    static func highestIssuedTokenKey(flavor: String) -> String { "HighestIssuedPaneToken.\(flavor)" }

    // Only the flavor path's holder records: a pid-path instance's tokens die with its socket, and one writer cannot race.
    var recordsIssuedTokens = false

    private let defaults: UserDefaults?
    private let highestIssuedTokenKey: String
    private var nextToken: Int

    init(defaults: UserDefaults? = nil, flavor: String = SocketFlavor.current) {
        self.defaults = defaults
        highestIssuedTokenKey = Self.highestIssuedTokenKey(flavor: flavor)
        nextToken = (defaults?.integer(forKey: highestIssuedTokenKey) ?? 0) + 1
    }

    private var routes: [Int: (Direction) -> Void] = [:]
    private var vimTokens: Set<Int> = []

    // Never reused across a relaunch either; `restoring` is the token a reattaching pane's program already holds.
    func mintToken(restoring: Int? = nil) -> Int {
        if let restoring, restoring > 0, routes[restoring] == nil {
            nextToken = max(nextToken, restoring + 1)
            record(restoring)
            return restoring
        }
        let token = nextToken
        nextToken += 1
        record(token)
        return token
    }

    private func record(_ token: Int) {
        if recordsIssuedTokens, let defaults, token > defaults.integer(forKey: highestIssuedTokenKey) {
            defaults.set(token, forKey: highestIssuedTokenKey)
        }
    }

    func register(token: Int, navigate: @escaping (Direction) -> Void) {
        routes[token] = navigate
    }

    func unregister(token: Int) {
        routes[token] = nil
        vimTokens.remove(token)
    }

    func isLive(token: Int) -> Bool { routes[token] != nil }

    func route(focus token: Int, _ direction: Direction) {
        routes[token]?(direction)
    }

    func setVim(token: Int, _ on: Bool) {
        if on {
            vimTokens.insert(token)
        } else {
            vimTokens.remove(token)
        }
    }

    func isVim(token: Int) -> Bool { vimTokens.contains(token) }
}
