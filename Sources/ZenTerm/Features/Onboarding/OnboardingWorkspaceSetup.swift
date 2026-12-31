import Foundation
import WorktreeKit

final class OnboardingWorkspaceSetup {
    typealias Row = OnboardingWorkspaceList.Row
    typealias Session = OnboardingWorkspaceList.Session

    struct Access {
        var session: () -> Session = { Session() }
        var load: (@escaping ([Workspace]) -> Void) -> Void = { $0([]) }
        var loadRemote: (@escaping ([Row]) -> Void) -> Void = { $0([]) }
        var validate: ([URL], @escaping (Set<URL>) -> Void) -> Void = { folders, done in
            Task { @MainActor in done(await Self.existingFolders(folders)) }
        }
        var commit: ([URL], Set<URL>, [Workspace]) -> Bool = { _, _, _ in true }
        var start: (Launch, [URL], Set<URL>, [Workspace]) -> Bool = { _, _, _, _ in false }

        @concurrent
        private static func existingFolders(_ folders: [URL]) async -> Set<URL> {
            Set(folders.filter { DirectoryValidation.isDirectory($0) })
        }
    }

    enum Launch: Equatable {
        case agent(OnboardingAgentStart)
        case lesson(OnboardingLesson)

        var target: OnboardingAgentStart.Target? {
            if case .agent(let request) = self { request.target } else { nil }
        }
    }

    private let access: Access
    private let save: ([URL]) -> Void
    private(set) var folders: [URL]
    private var configured: [Row]?
    private var remote: [Row] = []
    private var readingRemote = false
    private var entries: [Workspace] = []
    private var read = 0
    private var completion: (() -> Void)?
    private var launch: (request: Launch, refused: () -> Void)?
    private var finishRead: Int?
    private var checkingFolders = false
    private var visit = 0
    var onChange: () -> Void = {}
    var isFinishing: Bool { completion != nil }
    var list: OnboardingWorkspaceList {
        OnboardingWorkspaceList(
            session: access.session(), configured: configured.map { $0 + remote }, folders: folders,
            readingRemote: readingRemote)
    }

    var isReady: Bool { access.session().isReady }

    var agentTarget: OnboardingAgentStart.Target? {
        let session = access.session()
        return OnboardingAgentStart.Target.resolve(
            folders: folders, in: session, known: session.rows + (configured ?? []))
    }

    init(folders: [URL] = [], access: Access = Access(), save: @escaping ([URL]) -> Void = { _ in }) {
        self.access = access
        self.save = save
        var seen: Set<String> = []
        self.folders = folders.map(\.standardizedFileURL).filter { seen.insert($0.path).inserted }
    }

    func refresh() {
        read += 1
        let request = read
        readingRemote = true
        access.load { [weak self] local in
            guard let self, self.read == request else { return }
            entries = local
            configured = local.map { Row(folder: $0.path, name: $0.title, state: .closed) }
            if isFinishing { finishRead = request }
            changed()
        }
        access.loadRemote { [weak self] rows in
            guard let self, self.read == request else { return }
            remote = rows
            readingRemote = false
            onChange()
        }
    }

    func add(_ urls: [URL], includingOpen: Bool = false) {
        guard !isFinishing else { return }
        let open = includingOpen ? [] : Set(access.session().rows.filter { $0.state == .open }.map(\.address))
        var seen = Set(folders.map(\.path))
        let choices = urls.map(\.standardizedFileURL).filter {
            !open.contains(OnboardingWorkspaceList.Address($0)) && seen.insert($0.path).inserted
        }
        guard !choices.isEmpty else { return }
        folders += choices
        picked()
    }

    func remove(_ address: OnboardingWorkspaceList.Address) {
        guard !isFinishing, list.rows.contains(where: { $0.address == address && $0.isChosen }),
            let index = folders.firstIndex(where: { $0.path == address.path })
        else { return }
        folders.remove(at: index)
        picked()
    }

    private func picked() {
        save(folders)
        onChange()
    }

    func finish(_ then: @escaping () -> Void) {
        guard !isFinishing else { return }
        completion = then
        if !folders.isEmpty { refresh() }
        changed()
    }

    func start(_ request: Launch, then done: @escaping () -> Void, refused: @escaping () -> Void) {
        guard !isFinishing else { return }
        guard request.target == nil || request.target == agentTarget else { return refused() }
        launch = (request, refused)
        completion = done
        refresh()
        changed()
    }

    func changed() {
        onChange()
        guard let done = completion else { return }
        let session = access.session()
        if folders.isEmpty, launch == nil {
            guard session.hasWindow else { return }
            completion = nil
            return done()
        }
        guard session.isReady, finishRead == read, !checkingFolders else { return }
        validate()
    }

    private func validate() {
        let request = visit
        checkingFolders = true
        let paths =
            if let folder = launch?.request.target?.folder, !folders.contains(folder) {
                folders + [folder]
            } else {
                folders
            }
        access.validate(paths) { [weak self] existing in
            guard let self, request == visit else { return }
            checkingFolders = false
            guard finishRead == read, access.session().isReady else { return changed() }
            apply(existing)
        }
    }

    private func apply(_ existing: Set<URL>) {
        guard let done = completion else { return }
        completion = nil
        if let launch {
            self.launch = nil
            let isUnchanged = launch.request.target.map { $0 == agentTarget && existing.contains($0.folder) } ?? true
            if isUnchanged, access.start(launch.request, folders, existing, entries) {
                done()
            } else {
                launch.refused()
                onChange()
            }
        } else if access.commit(folders, existing, entries) {
            done()
        } else {
            completion = done
        }
    }

    func cancel() {
        launch = nil
        completion = nil
        visit += 1
        checkingFolders = false
        finishRead = nil
    }
}
