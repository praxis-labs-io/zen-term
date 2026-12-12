import Foundation

extension WindowController {
    // A web pane lives only in this app, so the app closes it with its parent even where the server closes terminals.
    func closePages(childOf parents: [Int]) {
        let parents = Set(parents)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let children = self.pages().filter { $0.page.record.parent.map(parents.contains) == true }
            for child in children { self.removePane(child.page.token, in: child.tab) }
        }
    }
}
