import XCTest

@testable import AgentSetup

final class AuxiliaryPaneSkillTests: XCTestCase {
    private var zen: URL {
        Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("zen")
    }

    private func skill(for agent: ManagedAgent) throws -> Data {
        let files = try XCTUnwrap(BundledAgentFiles.bundled(for: agent, beside: zen), agent.rawValue)
        let path = "skills/zen/SKILL.md"
        let skill = files.contents[try XCTUnwrap(agent.ownedFiles.firstIndex { $0.path == path })]
        XCTAssertTrue(files.isShipped(skill, at: agent == .agy ? path : nil), agent.rawValue)
        return skill
    }

    func test_everyBundledSkillAcceptsItsDigest_andClaudeAndAntigravityShareTheOneZenGuidePrints() throws {
        let shared = Data(try XCTUnwrap(ZenGuide.skill.text(beside: zen)).utf8)

        XCTAssertEqual(try skill(for: .claude), shared)
        XCTAssertEqual(try skill(for: .agy), shared)
        XCTAssertTrue(try skill(for: .pi).starts(with: Data("---\nname: zen\n".utf8)))
    }

    func test_everyGuideHasText_andTheSkillNamesEachOneAnAgentReadsBeforeItWorks() throws {
        let skill = try XCTUnwrap(ZenGuide.skill.text(beside: zen))

        for guide in ZenGuide.allCases {
            let text = try XCTUnwrap(guide.text(beside: zen), guide.rawValue)
            XCTAssertFalse(text.contains("\u{2014}"), guide.rawValue)
            guard guide != .skill, guide != .harness else { continue }
            XCTAssertTrue(text.hasPrefix("## "), guide.rawValue)
            XCTAssertTrue(skill.contains("`zen guide \(guide.rawValue)`"), guide.rawValue)
        }
    }

    func test_theSkillHoldsTheRulesAnAgentMustKnowBeforeItReadsAGuide() throws {
        let skill = try XCTUnwrap(ZenGuide.skill.text(beside: zen))

        let rules = [
            "permission prompt or login", "--force", "--focus", "pkill", #"<zen from="..."#, "--enter",
            "A message from a page you opened", "BypassSandbox",
        ]
        for rule in rules {
            XCTAssertTrue(skill.contains(rule), rule)
        }
    }

    func test_aGuideWithNoBundleBesideZenHasNoText() {
        XCTAssertNil(ZenGuide.run.text(beside: URL(fileURLWithPath: "/nonexistent/MacOS/zen")))
    }
}
