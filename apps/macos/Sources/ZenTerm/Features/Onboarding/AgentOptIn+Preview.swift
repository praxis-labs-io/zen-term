#if DEBUG
    import AgentSetup

    extension AgentOptIn {
        // In memory, so the debug preview never touches an agent's real files. Antigravity fails once, to show a retry.
        static func previewSetup(clock: MainClock = TimerClock()) -> Setup {
            var states: [ManagedAgent: AgentSetupState] = [.pi: .current]
            var failures: Set<ManagedAgent> = [.agy]
            return Setup(
                read: { $1(.success(states[$0] ?? .notInstalled)) },
                connect: { agent, _, complete in
                    _ = clock.schedule(after: Motion.Linger.ack) {
                        guard failures.remove(agent) == nil else {
                            return complete(.failure(AgentSetupError(message: "Couldn't write the sample plugin.")))
                        }
                        states[agent] = .current
                        complete(.success(.current))
                    }
                })
        }
    }
#endif
