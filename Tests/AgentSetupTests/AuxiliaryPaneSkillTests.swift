import XCTest

@testable import AgentSetup

final class AuxiliaryPaneSkillTests: XCTestCase {
    func test_everyBundledSkillDocumentsAuxiliaryPanesAndAcceptsItsDigest() throws {
        let zen = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("zen")

        for agent in ManagedAgent.allCases {
            let files = try XCTUnwrap(BundledAgentFiles.bundled(for: agent, beside: zen), agent.rawValue)
            let path = "skills/zen/SKILL.md"
            let index = try XCTUnwrap(agent.ownedFiles.firstIndex { $0.path == path })
            let skill = files.contents[index]
            let text = String(decoding: skill, as: UTF8.self)

            XCTAssertTrue(files.isShipped(skill, at: agent == .agy ? path : nil), agent.rawValue)
            XCTAssertTrue(text.contains("zen pane drawer bottom"), agent.rawValue)
            XCTAssertTrue(text.contains("zen pane drawer right"), agent.rawValue)
            XCTAssertTrue(text.contains("zen pane scratch"), agent.rawValue)
            XCTAssertTrue(text.contains("zen pane open ./spec.md --drawer right"), agent.rawValue)
            XCTAssertTrue(text.contains("--drawer right"), agent.rawValue)
            XCTAssertTrue(text.contains("--float"), agent.rawValue)
            XCTAssertTrue(text.contains("--split right"), agent.rawValue)
            XCTAssertTrue(text.contains("--outlive-parent"), agent.rawValue)
            XCTAssertTrue(text.contains("`--float` does not take `--outlive-parent`"), agent.rawValue)
            XCTAssertTrue(text.contains(#"<meta name="zen-theme" content="base">"#), agent.rawValue)
            XCTAssertFalse(text.contains("\u{2014}"), agent.rawValue)
        }
    }
}
