extension SampleTerminal {
    static func claude(
        in project: String, at path: String, after conversation: [SampleTerminal.Block] = [],
        suggesting placeholder: String = ""
    ) -> SampleTerminal {
        let banner = SampleTerminal.Banner(
            version: "2.1.357", model: "Opus 5.6 with medium effort · Claude Pro", path: path)
        return SampleTerminal(
            blocks: [.banner(banner)] + conversation,
            composer: SampleTerminal.Composer(
                placeholder: placeholder,
                status: [
                    .init(text: "  "), .init(text: project, tone: .folder), .init(text: " ⎇", tone: .success),
                    .init(text: " main", tone: .subtle),
                ],
                trailing: [.init(text: "Opus 5.6  ", tone: .subtle)],
                mode: [
                    .init(text: "  ▶▶ auto mode on ", tone: .pending),
                    .init(text: "(shift+tab to cycle)", tone: .subtle),
                ]))
    }
}
