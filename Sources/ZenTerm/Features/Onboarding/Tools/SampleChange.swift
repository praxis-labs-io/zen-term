// One changed file in the sample repository, as lazygit lists it and as `git diff` prints it.
struct SampleChange: Equatable {
    let folder: String
    let name: String
    let isNew: Bool
    let header: [String]
    let patch: [String]

    var path: String { "\(folder)/\(name)" }

    // The whole diff, or only its changes when there is no room for the lines git prints over them.
    func diff(rows: Int) -> [SampleText.Line] {
        let lines = header.map { [SampleText.Span(text: $0, tone: .strong)] } + patch.map { [Self.styled($0)] }
        return Array((lines.count > rows ? lines.suffix(patch.count) : lines[...]).prefix(rows))
    }

    private static func styled(_ line: String) -> SampleText.Span {
        let tone: SampleText.Tone =
            switch line.first {
            case "@": .place
            case "+": .success
            case "-": .failure
            default: .normal
            }
        return .init(text: line, tone: tone)
    }

    static let examples = [
        SampleChange(
            folder: "src", name: "StatusPage.tsx", isNew: false,
            header: [
                "diff --git a/src/StatusPage.tsx b/src/StatusPage.tsx", "index 5a1c0de..b7e42f9 100644",
                "--- a/src/StatusPage.tsx", "+++ b/src/StatusPage.tsx",
            ],
            patch: [
                "@@ -18,5 +18,6 @@ export function StatusPage() {", "     <main>", "       <StatusHeader />",
                "-      <LatencyTable />", "+      <UptimeChart />", "+      <IncidentList />",
                "       <StatusFooter />", "     </main>",
            ]),
        SampleChange(
            folder: "src", name: "alerts.ts", isNew: false,
            header: [
                "diff --git a/src/alerts.ts b/src/alerts.ts", "index 0c93d1a..e4f7b26 100644",
                "--- a/src/alerts.ts", "+++ b/src/alerts.ts",
            ],
            patch: [
                "@@ -42,5 +42,6 @@", " function notify(check: Check) {", "-  if (!check.ok) {",
                "+  if (check.misses >= 3) {", "+    recordIncident(check)", "     pageTeam(check)", "   }", " }",
            ]),
        SampleChange(
            folder: "tests", name: "alerts.test.ts", isNew: true,
            header: [
                "diff --git a/tests/alerts.test.ts b/tests/alerts.test.ts", "new file mode 100644",
                "index 0000000..9d2e6b1", "--- /dev/null", "+++ b/tests/alerts.test.ts",
            ],
            patch: [
                "@@ -0,0 +1,6 @@", "+test('a brief outage stays quiet', () => {", "+  missCheck()", "+  missCheck()",
                "+  recover()", "+  expect(alerts).toHaveLength(0)", "+})",
            ]),
    ]
}
