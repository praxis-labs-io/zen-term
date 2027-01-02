enum AgentLineage {
    static func agentPane(
        atOrAbove token: Int, pane: (Int) -> (parent: Int?, runsAgent: Bool)?
    ) -> Int? {
        var seen: Set<Int> = []
        var next: Int? = token
        while let current = next, seen.insert(current).inserted, let found = pane(current) {
            if found.runsAgent { return current }
            next = found.parent
        }
        return nil
    }

    static func floatsOutlivingAgents<Scope>(
        floats: [(scope: Scope, token: Int, parent: Int?)],
        pane: (Int) -> (parent: Int?, runsAgent: Bool)?
    ) -> [(scope: Scope, token: Int)] {
        floats.compactMap { float in
            guard let parent = float.parent, agentPane(atOrAbove: parent, pane: pane) == nil else { return nil }
            return (float.scope, float.token)
        }
    }

    static func floatsLosingAgents(
        floats: [(token: Int, parent: Int?)], closing: Set<Int>, pane: (Int) -> (parent: Int?, runsAgent: Bool)?
    ) -> [Int] {
        floats.filter { float in
            guard let parent = float.parent else { return false }
            var reachesClosing = false
            let agent = agentPane(atOrAbove: parent) { token in
                guard !closing.contains(token) else {
                    reachesClosing = true
                    return nil
                }
                return pane(token)
            }
            return reachesClosing && agent == nil
        }.map(\.token)
    }
}
