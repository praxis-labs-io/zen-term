import XCTest

@testable import AgentSetup

final class PageTemplateTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("zt-pages-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private var buildFolder: URL { Bundle(for: Self.self).bundleURL.deletingLastPathComponent() }
    func test_theTrackerRecipeNamesEveryItemFieldTheKitDraws_ownerAndDueIncluded() throws {
        let pages = try shippedPages
        let kit = try String(contentsOf: pages.appendingPathComponent("kit/zen-kit.js"), encoding: .utf8)
        let recipe = try String(contentsOf: pages.appendingPathComponent("tracker/RECIPE.md"), encoding: .utf8)
        let itemField = try Regex(#"\bi\.([a-zA-Z]+)"#, as: (Substring, Substring).self)
        let drawn = Set(kit.matches(of: itemField).map { String($0.1) })

        XCTAssertTrue(drawn.isSuperset(of: ["owner", "due"]))
        for field in drawn.sorted() {
            XCTAssertTrue(recipe.contains("`\(field)"), "The tracker recipe does not name the item field \(field).")
        }
    }

    private var builtZen: URL { buildFolder.appendingPathComponent("zen") }

    private var shippedPages: URL {
        get throws {
            let bundle = try XCTUnwrap(BundledAgentFiles.bundles(beside: builtZen).first)
            return bundle.resources.appendingPathComponent(PageTemplate.resourceFolder)
        }
    }

    private func exists(_ path: String, in folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(path).path)
    }

    private func makeBundle(in folder: URL) throws {
        let pages = folder.appendingPathComponent("\(BundledAgentFiles.bundleName).bundle/Pages")
        for (path, text) in [
            ("spec/index.html", "page"), ("spec/RECIPE.md", "recipe"), ("kit/zen-kit.js", "kit"),
            ("markdown/markdown.js", "renderer"),
        ] {
            let file = pages.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
    }

    private func makeZen(at path: String) throws -> URL {
        let zen = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: zen.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: zen.path, contents: Data())
        return zen
    }

    func test_everyShippedTemplateCopiesItsPageItsRecipeAndTheKit() throws {
        for template in PageTemplate.allCases {
            let folder = root.appendingPathComponent(template.rawValue)

            try template.copy(to: folder, beside: builtZen)

            for path in ["index.html", "RECIPE.md", "kit/zen-kit.js", "kit/zen-kit.css", "kit/theme.css"] {
                XCTAssertTrue(exists(path, in: folder), "\(template.rawValue) lacks \(path)")
            }
        }
    }

    func test_onlyATemplateThatDrawsMarkdownCarriesTheRenderer() throws {
        let renderer = ["markdown-it.min.js", "prism.min.js", "mermaid.min.js", "markdown.js", "markdown.css"]
        for template in PageTemplate.allCases {
            let folder = root.appendingPathComponent(template.rawValue)

            try template.copy(to: folder, beside: builtZen)

            for file in renderer {
                XCTAssertEqual(
                    exists("vendor/\(file)", in: folder), template == .tracker || template == .spec,
                    "\(template.rawValue) vendor/\(file)")
            }
        }
    }

    func test_everyFileATemplatePageLoadsIsInItsCopy() throws {
        for template in PageTemplate.allCases {
            let folder = root.appendingPathComponent(template.rawValue)
            try template.copy(to: folder, beside: builtZen)
            let page = try String(contentsOf: folder.appendingPathComponent("index.html"), encoding: .utf8)

            let reference = try Regex(##"(?:src|href)="([^"#:]+)""##, as: (Substring, Substring).self)
            let loaded = page.matches(of: reference).map { String($0.output.1) }

            XCTAssertFalse(loaded.isEmpty, template.rawValue)
            for path in loaded {
                XCTAssertTrue(exists(path, in: folder), "\(template.rawValue) loads \(path), which its copy lacks")
            }
        }
    }

    func test_theAppReadsTheSameRendererATemplateCopies() throws {
        let folder = root.appendingPathComponent("spec")
        try PageTemplate.spec.copy(to: folder, beside: builtZen)

        for file in ["markdown-it.min.js", "prism.min.js", "mermaid.min.js", "markdown.js", "markdown.css"] {
            let copied = try String(contentsOf: folder.appendingPathComponent("vendor/\(file)"), encoding: .utf8)
            XCTAssertEqual(MarkdownRendererFiles.text(file, bundleIn: buildFolder), copied, file)
        }
        XCTAssertNil(MarkdownRendererFiles.text("markdown.js", bundleIn: root))
    }

    func test_copiesFromAPackagedAppAndFromBesideALinuxZen() throws {
        let app = try makeZen(at: "ZenTerm.app/Contents/MacOS/zen")
        try makeBundle(in: root.appendingPathComponent("ZenTerm.app/Contents/Resources"))
        let linux = try makeZen(at: "linux/bin/zen")
        try makeBundle(in: root.appendingPathComponent("linux/bin"))
        let link = root.appendingPathComponent("links/zen")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)

        for (name, zen) in [("app", app), ("linux", linux), ("link", link)] {
            let folder = root.appendingPathComponent("made/\(name)/page")

            try PageTemplate.spec.copy(to: folder, beside: zen)

            for path in ["index.html", "RECIPE.md", "kit/zen-kit.js", "vendor/markdown.js"] {
                XCTAssertTrue(exists(path, in: folder), "\(name) lacks \(path)")
            }
        }
    }

    func test_aCopyFromAReadOnlyInstallCanBeEdited() throws {
        let zen = try makeZen(at: "linux/bin/zen")
        try makeBundle(in: root.appendingPathComponent("linux/bin"))
        let page = root.appendingPathComponent("linux/bin/\(BundledAgentFiles.bundleName).bundle/Pages/spec/index.html")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: page.path)
        let folder = root.appendingPathComponent("page")

        try PageTemplate.spec.copy(to: folder, beside: zen)

        let copied = folder.appendingPathComponent("index.html").path
        let mode = try FileManager.default.attributesOfItem(atPath: copied)[.posixPermissions] as? Int
        XCTAssertEqual(try XCTUnwrap(mode) & 0o200, 0o200)
    }

    func test_anExistingFolderIsRefusedAndLeftAsItWas() throws {
        let folder = root.appendingPathComponent("mine")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: folder.appendingPathComponent("notes.txt"))

        XCTAssertThrowsError(try PageTemplate.tracker.copy(to: folder, beside: builtZen)) { error in
            XCTAssertEqual(error as? PageTemplateError, .folderExists(folder.path))
        }

        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["notes.txt"])
    }

    func test_aZenWithNoBundleBesideItSaysSoAndWritesNothing() throws {
        let folder = root.appendingPathComponent("page")

        XCTAssertThrowsError(try PageTemplate.tracker.copy(to: folder, beside: try makeZen(at: "bare/zen"))) { error in
            XCTAssertEqual(error as? PageTemplateError, .notBundled)
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func test_aBundleThatLacksPartOfATemplateFailsAndLeavesNoHalfPage() throws {
        let zen = try makeZen(at: "partial/zen")
        try makeBundle(in: root.appendingPathComponent("partial"))
        let bundle = root.appendingPathComponent("partial/\(BundledAgentFiles.bundleName).bundle")
        try FileManager.default.removeItem(at: bundle.appendingPathComponent("Pages/markdown"))
        let folder = root.appendingPathComponent("page")

        XCTAssertThrowsError(try PageTemplate.spec.copy(to: folder, beside: zen)) { error in
            guard case .copyFailed(folder.path, _) = error as? PageTemplateError else {
                return XCTFail("\(error)")
            }
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        let left = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.contains("page") }
        XCTAssertEqual(left, [])
    }

    func test_aNewTrackerNamesNoSpecAndNoDesigns_soItShowsNoTabBar() throws {
        let tracker = try shippedPages.appendingPathComponent("tracker")
        let data = try JSONSerialization.jsonObject(
            with: Data(contentsOf: tracker.appendingPathComponent("data.json")))
        let fields = try XCTUnwrap(data as? [String: Any])

        XCTAssertNil(fields["spec"])
        XCTAssertNil(fields["designs"])
        XCTAssertFalse(exists("spec.md", in: tracker))
        XCTAssertFalse(exists("boards", in: tracker))
        let page = try String(contentsOf: tracker.appendingPathComponent("index.html"), encoding: .utf8)
        XCTAssertTrue(page.contains("<nav hidden>"))
    }

    func test_noShippedPageFileAssumesAnIssueTrackerACodeHostOrThisRepo() throws {
        let pages = try shippedPages
        let assumed = [
            "Linear", "linear.app", "GitHub", "github.com", "zen-term/", "praxis-labs", "ZEN-", "zen-doc",
            "page-templates",
        ]
        let files = try XCTUnwrap(FileManager.default.enumerator(at: pages, includingPropertiesForKeys: nil))
        var read = 0
        for case let file as URL in files where file.hasDirectoryPath == false {
            guard !file.path.contains("/\(PageTemplate.rendererFolder)/") else { continue }
            let text = try String(contentsOf: file, encoding: .utf8)
            read += 1
            for word in assumed {
                XCTAssertFalse(text.contains(word), "\(file.lastPathComponent) says \(word)")
            }
        }
        XCTAssertGreaterThan(read, 20)
        let guide = try XCTUnwrap(ZenGuide.show.text(beside: builtZen))
        for word in assumed {
            XCTAssertFalse(guide.contains(word), "zen guide show says \(word)")
        }
    }

    func test_aPrivateCopyIsReadableByTheUserAlone() throws {
        let page = root.appendingPathComponent("page")

        try PageTemplate.spec.copy(to: page, isPrivate: true, beside: builtZen)

        let files = FileManager.default
        func mode(_ path: String) throws -> Int? {
            try files.attributesOfItem(atPath: page.appendingPathComponent(path).path)[.posixPermissions] as? Int
        }
        for folder in ["", "kit", "vendor"] { XCTAssertEqual(try mode(folder), 0o700, folder) }
        for file in ["index.html", "kit/zen-kit.js", "vendor/mermaid.min.js"] {
            XCTAssertEqual(try mode(file), 0o600, file)
        }
    }

    func test_theShowGuideNamesEveryTemplate_andSaysATemplateIsNotRequired() throws {
        let guide = try XCTUnwrap(ZenGuide.show.text(beside: builtZen))

        for template in PageTemplate.allCases {
            XCTAssertTrue(guide.contains("`\(template.rawValue)`"), template.rawValue)
        }
        XCTAssertTrue(guide.contains("zen page new"))
        XCTAssertTrue(guide.contains("never a required format"))
    }
}
