import AppKit

enum FolderPanel {
    static func choose(
        in host: NSWindow?, from start: URL, multiple: Bool = false, completion: @escaping ([URL]) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = multiple
        panel.prompt = "Choose"
        panel.directoryURL = start
        let handle: (NSApplication.ModalResponse) -> Void = { response in
            completion(response == .OK ? panel.urls : [])
        }
        if let host {
            panel.beginSheetModal(for: host, completionHandler: handle)
        } else {
            panel.begin(completionHandler: handle)
        }
    }
}
