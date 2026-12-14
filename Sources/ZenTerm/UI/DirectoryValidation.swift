import Foundation

final class DirectoryValidation {
    private var pending: DispatchWorkItem?
    private var generation = 0
    private let isDirectory: @Sendable (URL) -> Bool

    init(isDirectory: @escaping @Sendable (URL) -> Bool = PathDisplay.isDirectory) {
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

    isolated deinit { pending?.cancel() }
}
