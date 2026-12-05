import XCTest

@testable import ZenTerm

final class LayoutDocumentTests: XCTestCase {
    private func terminal(_ cwd: String, _ address: String? = nil) -> LayoutDocument.Terminal {
        LayoutDocument.Terminal(cwd: cwd, terminal: address)
    }

    private func document() -> LayoutDocument {
        let split = LayoutDocument.Pane.split(
            axis: .vertical, ratio: 0.4, a: .leaf(terminal("/repo", "t1")),
            b: .split(axis: .horizontal, ratio: 0.5, a: .leaf(terminal("/repo/a")), b: .leaf(terminal("/repo/b", "t3")))
        )
        let tab = LayoutDocument.Tab(
            name: "Build", panes: split,
            drawers: LayoutDocument.Drawers(bottom: terminal("/repo", "t4"), right: nil),
            floats: [
                LayoutDocument.Float(
                    pane: LayoutDocument.Terminal(
                        cwd: "/repo", terminal: "t5", pane: 7,
                        record: PaneRecord(name: "tests", parent: 3, outlivesParent: true)))
            ])
        let worktree = LayoutDocument.Workspace(
            key: UUID(), folder: "/repo-wt", host: nil, configured: true, name: "Repo", pinnedName: nil,
            worktree: LayoutDocument.Worktree(parentTitle: "Repo", parentFolder: "/repo", name: "wt"),
            tabs: [
                tab,
                LayoutDocument.Tab(
                    name: nil, panes: .leaf(terminal("/repo-wt")), drawers: .init(bottom: nil, right: nil), floats: []),
            ])
        let unconfigured = LayoutDocument.Workspace(
            key: UUID(), folder: "/Users/me", host: nil, configured: false, name: nil, pinnedName: "Scratch",
            worktree: nil,
            tabs: [
                LayoutDocument.Tab(
                    name: nil, panes: .leaf(terminal("/tmp")), drawers: .init(bottom: nil, right: nil), floats: [])
            ])
        let host = LayoutDocument.Workspace(
            key: UUID(), folder: "/Users/me", host: "box", configured: false, name: nil, pinnedName: nil,
            worktree: nil,
            tabs: [
                LayoutDocument.Tab(
                    name: nil, panes: .leaf(LayoutDocument.Terminal(cwd: nil, terminal: nil)),
                    drawers: .init(bottom: nil, right: nil), floats: [])
            ])
        return LayoutDocument(workspaces: [worktree, unconfigured, host])
    }

    private func json(_ text: String) -> Data { Data(text.utf8) }

    func test_aDocumentRoundTrips() throws {
        let original = document()

        let decoded = try LayoutDocument.decode(original.encoded())

        XCTAssertEqual(decoded, original)
        XCTAssertEqual(LayoutDocument.read(try original.encoded()), original)
    }

    func test_aPaneTreeEncodesAsLeafAndSplitObjects() throws {
        let pane = LayoutDocument.Pane.split(
            axis: .vertical, ratio: 0.5, a: .leaf(terminal("/a", "t1")), b: .leaf(terminal("/b")))

        let encoded = try JSONEncoder().encode(pane)

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let split = try XCTUnwrap(object["split"] as? [String: Any])
        XCTAssertEqual(split["axis"] as? String, "vertical")
        XCTAssertEqual(split["ratio"] as? Double, 0.5)
        let a = try XCTUnwrap((split["a"] as? [String: Any])?["leaf"] as? [String: Any])
        XCTAssertEqual(a["cwd"] as? String, "/a")
        XCTAssertEqual(a["terminal"] as? String, "t1")
    }

    func test_anotherSchemaDecodesToNothing() throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: document().encoded()) as? [String: Any])
        object["schema"] = 2
        let newer = try JSONSerialization.data(withJSONObject: object)

        XCTAssertThrowsError(try LayoutDocument.decode(newer)) {
            XCTAssertEqual($0 as? LayoutDocument.Unreadable, .schema(2))
        }
        XCTAssertThrowsError(try LayoutDocument.decode(json(#"{"workspaces":[]}"#))) {
            XCTAssertEqual($0 as? LayoutDocument.Unreadable, .schema(nil))
        }
        XCTAssertNil(LayoutDocument.read(newer))
    }

    func test_aDamagedDocumentDecodesToNothing() throws {
        let damaged = [
            json("{\"schema\":1,\"workspaces\":["),
            json("[1,2]"),
            json(#"{"schema":"one","workspaces":[]}"#),
            json(#"{"schema":1,"workspaces":[{"key":"nope"}]}"#),
            json(#"{"schema":1}"#),
        ]
        for data in damaged {
            XCTAssertThrowsError(try LayoutDocument.decode(data), String(decoding: data, as: UTF8.self)) {
                guard case .damaged = $0 as? LayoutDocument.Unreadable else {
                    return XCTFail("\(String(decoding: data, as: UTF8.self)) threw \($0)")
                }
            }
            XCTAssertNil(LayoutDocument.read(data))
        }
    }

    func test_aWorkspaceWithNoTabsIsDamaged() throws {
        let empty = LayoutDocument.Workspace(
            key: UUID(), folder: "/a", host: nil, configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: [])

        XCTAssertNil(LayoutDocument.read(try LayoutDocument(workspaces: [empty]).encoded()))
    }

    func test_aSplitRatioOutsideTheRangeIsDamaged() throws {
        let tab = LayoutDocument.Tab(
            name: nil, panes: .split(axis: .vertical, ratio: 1.5, a: .leaf(terminal("/a")), b: .leaf(terminal("/b"))),
            drawers: .init(bottom: nil, right: nil), floats: [])
        let workspace = LayoutDocument.Workspace(
            key: UUID(), folder: "/a", host: nil, configured: false, name: nil, pinnedName: nil, worktree: nil,
            tabs: [tab])

        XCTAssertNil(LayoutDocument.read(try LayoutDocument(workspaces: [workspace]).encoded()))
    }

    func test_twoWorkspacesSharingAKeyAreDamaged() throws {
        let workspace = document().workspaces[0]

        XCTAssertNil(LayoutDocument.read(try LayoutDocument(workspaces: [workspace, workspace]).encoded()))
    }
}
