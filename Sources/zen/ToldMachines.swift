import Foundation

// The server id of the machine each agent session was last told the person types from, one file per session id, so
// two sessions never share one.
struct ToldMachines {
    static let kept = 64

    static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ZenTerm/told-machines", isDirectory: true)
    }

    let folder: URL

    init(folder: URL = Self.folder) {
        self.folder = folder
    }

    // Reading a record marks it used, so pruning keeps a session that stays on one machine.
    func machine(told session: String) -> String? {
        guard let file = file(for: session), let data = try? Data(contentsOf: file) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        let machine = String(decoding: data, as: UTF8.self)
        return machine.isEmpty ? nil : machine
    }

    func remember(_ machine: String, told session: String) {
        guard let file = file(for: session) else { return }
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Data(machine.utf8).write(to: file, options: .atomic)
        } catch {
            return
        }
        prune()
    }

    // A session id names a file, so one that could name another path is refused.
    private func file(for session: String) -> URL? {
        guard !session.isEmpty, session.count <= 128, session.first != ".",
            session.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) })
        else { return nil }
        return folder.appendingPathComponent(session)
    }

    private func prune() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let dated = names.map { name in
            let file = folder.appendingPathComponent(name)
            let modified = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
            return (file, modified ?? .distantPast)
        }
        for (file, _) in dated.sorted(by: { $0.1 < $1.1 }).dropLast(Self.kept) {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
