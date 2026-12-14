import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct PageChipTests {
    private func chip(_ name: String, contentType: String? = nil) -> ProcessIcon {
        ProcessIcon.forPage(file: URL(fileURLWithPath: "/notes/\(name)"), contentType: contentType)
    }

    private func brand(_ fill: UInt32) -> ProcessIcon.Look {
        let color = { (hex: UInt32) in
            TerminalColor(red: UInt8(hex >> 16 & 0xFF), green: UInt8(hex >> 8 & 0xFF), blue: UInt8(hex & 0xFF))
        }
        return .brand(fill: color(fill), glyph: color(0xFFFFFF))
    }

    @Test func aSite_keepsTheWebChip() {
        #expect(ProcessIcon.forPage(file: nil, contentType: "text/html") == .web)
    }

    @Test func aSiteWithAFavicon_drawsIt_inTheWebChipsPlace() {
        let favicon = NSImage(size: NSSize(width: 16, height: 16))
        let chip = ProcessIcon.forPage(file: nil, contentType: "text/html", favicon: favicon)
        #expect(chip.look == .favicon(favicon))
        #expect(chip.image === favicon)
        #expect(chip.name == ProcessIcon.web.name)
    }

    @Test func aFile_keepsItsKindsChip_thoughItsPageHasAFavicon() {
        let favicon = NSImage(size: NSSize(width: 16, height: 16))
        let file = URL(fileURLWithPath: "/notes/index.html")
        #expect(ProcessIcon.forPage(file: file, contentType: "text/html", favicon: favicon) == chip("index.html"))
    }

    @Test func markdown_takesTheMarkdownBrandChip() {
        for name in ["README.md", "notes.markdown", "LOUD.MD"] {
            #expect(chip(name).mark == "markdown", "\(name)")
            #expect(chip(name).look == brand(0x000000), "\(name)")
        }
    }

    @Test func html_takesTheHTML5BrandChip() {
        for name in ["index.html", "old.htm"] {
            #expect(chip(name).mark == "html5", "\(name)")
            #expect(chip(name).look == brand(0xE34F26), "\(name)")
        }
    }

    @Test func json_takesTheJSONBrandChip() {
        #expect(chip("package.json").mark == "json")
        #expect(chip("package.json").look == brand(0x000000))
    }

    @Test func anImage_takesTheBlueImageKind() {
        for name in ["a.png", "a.jpg", "a.jpeg", "a.gif", "a.webp", "a.svg"] {
            #expect(chip(name).mark == "image", "\(name)")
            #expect(chip(name).look == .neutral && chip(name).hue == .blue, "\(name)")
        }
    }

    @Test func aVideo_takesTheBlueFilmKind() {
        for name in ["a.mp4", "a.mov", "a.webm"] {
            #expect(chip(name).mark == "film", "\(name)")
            #expect(chip(name).look == .neutral && chip(name).hue == .blue, "\(name)")
        }
    }

    @Test func everyOtherFile_includingPDF_takesTheBlueDocumentKind() {
        for name in ["paper.pdf", "notes.txt", "Makefile"] {
            #expect(chip(name).mark == "file-text", "\(name)")
            #expect(chip(name).look == .neutral && chip(name).hue == .blue, "\(name)")
        }
    }

    @Test func aFileWithNoKnownExtension_fallsBackToTheTypeTheServerSent() {
        #expect(chip("served", contentType: "text/markdown; charset=utf-8").mark == "markdown")
        #expect(chip("served", contentType: "text/html").mark == "html5")
        #expect(chip("served", contentType: "application/json").mark == "json")
        #expect(chip("served", contentType: "image/png").mark == "image")
        #expect(chip("served", contentType: "video/mp4").mark == "film")
        #expect(chip("served", contentType: "application/pdf").mark == "file-text")
    }

    @Test func theExtension_winsOverTheTypeTheServerSent() {
        #expect(chip("README.md", contentType: "text/html").mark == "markdown")
    }
}
