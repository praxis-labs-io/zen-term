import Foundation

enum FolioDocument: String {
    case app, design
    case card = "app mini"

    @concurrent nonisolated func data() async -> Data? {
        guard var html = PageTheme.resource("folio", "html", in: "page-examples") else { return nil }
        for weight in ["regular", "semibold"] {
            guard
                let url = ZenTermResources.bundle.url(
                    forResource: "inter-\(weight)", withExtension: "ttf", subdirectory: "Resources/Showcase"),
                let data = try? Data(contentsOf: url)
            else { return nil }
            html = html.replacingOccurrences(
                of: "{{\(weight.uppercased())}}", with: "data:font/ttf;base64," + data.base64EncodedString())
        }
        return Data(html.replacingOccurrences(of: "{{MODE}}", with: rawValue).utf8)
    }
}
