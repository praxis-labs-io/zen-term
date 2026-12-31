import Foundation

final class DirectoryValidation {
    private var pending: DispatchWorkItem?
    private var generation = 0
    private let isDirectory: @Sendable (URL) -> Bool

    init(isDirectory: @escaping @Sendable (URL) -> Bool = DirectoryValidation.isDirectory) {
        self.isDirectory = isDirectory
    }

    func check(_ resolve: @escaping @Sendable () -> URL?, completion: @escaping (URL?, Bool) -> Void) {
        cancel()
        let generation = self.generation
        let check = DispatchWorkItem { [weak self, isDirectory] in
            let url = resolve()
            let exists = url.map(isDirectory) ?? true
            DispatchQueue.main.async {
                guard let self, self.generation == generation else { return }
                self.pending = nil
                completion(url, exists)
            }
        }
        pending = check
        ConfigLoader.validationQueue.async(execute: check)
    }

    func cancel() {
        generation += 1
        pending?.cancel()
        pending = nil
    }

    nonisolated static func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }

    isolated deinit { pending?.cancel() }
}
