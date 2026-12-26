import Foundation
import Testing
import ZenTermTestSupport

@testable import PageKit

@Suite(.leakChecked)
struct PageMenuLayoutTests {
    private static let web = URL(string: "https://example.com/docs")!
    private static let loopback = URL(string: "http://localhost:3000/")!
    private static let file = URL(fileURLWithPath: "/notes/plan.md")
    private static let link = [
        item("Open Link", "OpenLink"), item("Open Link in New Window", "OpenLinkInNewWindow"),
        item("Download Linked File", "DownloadLinkedFile"), item("Copy Link", "CopyLink"), separator,
        item("Share…", "ShareMenu"),
    ]
    private static let background = [item("Back", "GoBack"), item("Reload", "Reload"), separator]
    private static let separator = PageMenuLayout.Item(identifier: nil, isSeparator: true)

    private static func item(_ title: String, _ name: String) -> PageMenuLayout.Item {
        PageMenuLayout.Item(identifier: "WKMenuItemIdentifier" + name, title: title)
    }

    private static func titles(_ items: [PageMenuLayout.Item], _ state: PageMenuState) -> [String]? {
        PageMenuLayout.entries(for: items, state: state)?.map {
            switch $0 {
            case .kept(let index): items[index].title
            case .separator: "-"
            case .link(_, let title, _): title
            case .page(let action): action.title
            }
        }
    }

    @Test func aLinkOpensInATabAPaneOrTheBrowserAndNeverANewWindow() {
        let titles = Self.titles(Self.link, PageMenuState(address: Self.web, canOpenBeside: true))
        #expect(
            titles == [
                "Open Link", "Open Link in New Tab", "Open Link in New Pane Right", "Open Link in Browser", "Copy Link",
                "Download Linked File", "-", "Share…",
            ])
    }

    @Test func everyLinkItemRunsWebKitsNewWindowItem() {
        let entries = PageMenuLayout.entries(
            for: Self.link, state: PageMenuState(address: Self.web, canOpenBeside: true))
        let carriers = entries?.compactMap { entry -> Int? in
            guard case .link(_, _, let carrier) = entry else { return nil }
            return carrier
        }
        #expect(carriers == [1, 1, 1, 1])
    }

    @Test func aLinkOffersNoPaneWithoutRoom() {
        let titles = Self.titles(Self.link, PageMenuState(address: Self.web))
        #expect(titles?.contains("Open Link in New Pane Right") == false)
        #expect(titles?.contains("Open Link in New Tab") == true)
    }

    @Test(arguments: [(loopback, URL?.none), (loopback, file)])
    func aLinkOnAnotherMachinesPageOffersNoBrowser(address: URL, file: URL?) {
        let state = PageMenuState(address: address, file: file, isOnAnotherMachine: true)
        #expect(Self.titles(Self.link, state)?.contains("Open Link in Browser") == false)
    }

    @Test func aLinkOnASiteReachedFromAnotherMachineOffersTheBrowser() {
        let state = PageMenuState(address: Self.web, isOnAnotherMachine: true)
        #expect(Self.titles(Self.link, state)?.contains("Open Link in Browser") == true)
    }

    @Test func imagesMediaAndFramesOpenInATab() {
        let items = [
            Self.item("Open Image in New Window", "OpenImageInNewWindow"), Self.item("Download Image", "DownloadImage"),
            Self.item("Copy Image", "CopyImage"), Self.item("Open Video in New Window", "OpenMediaInNewWindow"),
            Self.item("Download Video", "DownloadMedia"), Self.item("Open Frame in New Window", "OpenFrameInNewWindow"),
        ]
        let entries = PageMenuLayout.entries(for: items, state: PageMenuState(address: Self.web))
        #expect(
            entries == [
                .link(.open(.newTab), title: "Open Image in New Tab", carrier: 0),
                .link(.download, title: "Download Image", carrier: 0), .kept(2),
                .link(.open(.newTab), title: "Open Video in New Tab", carrier: 3),
                .link(.download, title: "Download Video", carrier: 3),
                .link(.open(.newTab), title: "Open Frame in New Tab", carrier: 5),
            ])
    }

    @Test func aDownloadWithNoNewWindowItemToRunIsGone() {
        let items = [Self.item("Download Linked File", "DownloadLinkedFile"), Self.item("Copy Link", "CopyLink")]
        #expect(Self.titles(items, PageMenuState(address: Self.web)) == ["Copy Link"])
    }

    @Test func anItemWebKitDisabledIsNeverOfferedEnabled() {
        var items = Self.link
        items[2].isEnabled = false
        #expect(Self.titles(items, PageMenuState(address: Self.web))?.contains("Download Linked File") == false)
        items[1].isEnabled = false
        #expect(Self.titles(items, PageMenuState(address: Self.web)) == ["Open Link", "Copy Link", "-", "Share…"])
    }

    @Test func aWebPageOffersItsAddressAndTheBrowser() {
        #expect(
            Self.titles(Self.background, PageMenuState(address: Self.web))
                == ["Back", "Reload", "-", "Copy Page Address", "Open in Browser", "-"])
    }

    @Test func aLocalFileOffersFinderInPlaceOfTheBrowser() {
        #expect(
            Self.titles(Self.background, PageMenuState(address: Self.loopback, file: Self.file))
                == [
                    "Back", "Reload", "-", "Copy Page Address", "Show in Finder", "Open in Default App", "Copy Path",
                    "-",
                ])
    }

    @Test func anotherMachinesPagesOpenInNoAppHere() {
        #expect(
            Self.titles(Self.background, PageMenuState(address: Self.loopback, isOnAnotherMachine: true))
                == ["Back", "Reload", "-", "Copy Page Address", "-"])
        #expect(
            Self.titles(
                Self.background, PageMenuState(address: Self.loopback, file: Self.file, isOnAnotherMachine: true))
                == ["Back", "Reload", "-", "Copy Page Address", "Copy Path", "-"])
    }

    @Test func aBlankPageOffersOnlyWhatWebKitDid() {
        #expect(Self.titles(Self.background, PageMenuState(address: nil)) == ["Back", "Reload", "-"])
    }

    @Test func aMenuEndingInReloadStillTakesThePageItems() {
        let titles = Self.titles([Self.item("Reload", "Reload")], PageMenuState(address: Self.web))
        #expect(titles == ["Reload", "-", "Copy Page Address", "Open in Browser"])
    }

    @Test func aMenuWithoutKnownIdentifiersStaysWebKits() {
        let items = [
            PageMenuLayout.Item(identifier: nil, title: "Open Link in New Window"), Self.separator,
            PageMenuLayout.Item(identifier: "forwardContextMenuAction:", title: "Stop"),
        ]
        #expect(PageMenuLayout.entries(for: items, state: PageMenuState(address: Self.web)) == nil)
    }
}
