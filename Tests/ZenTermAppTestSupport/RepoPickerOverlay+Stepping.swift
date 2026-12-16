#if DEBUG
    import AppKit

    @testable import ZenTerm

    extension RepoPickerOverlay {
        package func stepOntoAWorkspace() {
            let rows = rowViews.map { $0 as? WorkspacePickerRowView }
            let others = rows.indices.filter { rows[$0].map { $0.state != .current } ?? false }
            let target = others.first { rows[$0]?.state != nil } ?? others.first
            for _ in rows where target != nil && selected != target {
                _ = control(NSTextField(), textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
            }
        }
    }
#endif
