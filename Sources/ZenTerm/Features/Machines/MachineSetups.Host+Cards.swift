extension MachineSetups.Host {
    // A card reports its close again as its exit ends, when the next one may be up, so each hides only itself.
    static func cards(
        show: @escaping (MachineSetupOverlay) -> Bool, hide: @escaping (MachineSetupOverlay) -> Void
    ) -> MachineSetups.Host {
        weak var shown: MachineSetupOverlay?
        return MachineSetups.Host(
            present: { setup, closed in
                weak var presented: MachineSetupOverlay?
                let card = MachineSetupOverlay(answering: setup) {
                    presented.map(hide)
                    closed()
                }
                presented = card
                shown = card
                return show(card)
            },
            close: { shown.map(hide) })
    }

    static func showcase(_ window: ShowcaseWindow) -> MachineSetups.Host {
        .cards(
            show: { [weak window] in window?.presentCard($0) ?? false },
            hide: { [weak window] in window?.closeCard($0) })
    }
}
