import AppLog
import PageKit

// The table a page shows a CSV or TSV file as.
enum TablePage {
    nonisolated static let table: PageTable? = {
        guard let parser = PageTheme.resource("csv", "js", in: "page"),
            let renderer = PageTheme.resource("table", "js", in: "page"),
            let stylesheet = PageTheme.resource("table", "css", in: "page")
        else {
            Log.warning("the table renderer is missing from the app's resources", category: .surface)
            return nil
        }
        return PageTable(renderer: parser + "\n" + renderer, stylesheet: stylesheet)
    }()
}
