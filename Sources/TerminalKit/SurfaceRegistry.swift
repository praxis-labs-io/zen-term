#if DEBUG
    import Foundation

    /// Holds every surface weakly under the owner named when it was made, with the shell session each closed
    /// surface had. A test's leak check reads it. Debug builds only.
    public enum SurfaceRegistry {
        private struct Entry {
            weak var surface: AnyObject?
            let owner: AnyHashable
        }

        private static let lock = NSLock()
        private static var entries: [ObjectIdentifier: Entry] = [:]
        private static var sessions: [AnyHashable: Set<pid_t>] = [:]

        private static var namesOwner: (() -> AnyHashable?)?

        /// Names the owner of a surface being made. `nil` leaves the surface out of the registry.
        public static var ownerOfNewSurface: (() -> AnyHashable?)? {
            get { lock.withLock { namesOwner } }
            set { lock.withLock { namesOwner = newValue } }
        }

        public static func add(_ surface: AnyObject) {
            guard let owner = ownerOfNewSurface?() else { return }
            lock.withLock { entries[ObjectIdentifier(surface)] = Entry(surface: surface, owner: owner) }
        }

        static func record(shellSession session: pid_t?, of surface: AnyObject) {
            guard let session else { return }
            lock.withLock {
                guard let owner = entries[ObjectIdentifier(surface)]?.owner else { return }
                sessions[owner, default: []].insert(session)
            }
        }

        /// The owner's surfaces that are still alive.
        public static func surfaces(of owner: AnyHashable) -> [AnyObject] {
            lock.withLock { entries.values.filter { $0.owner == owner }.compactMap(\.surface) }
        }

        /// The shell sessions the owner's closed surfaces had.
        public static func shellSessions(of owner: AnyHashable) -> Set<pid_t> {
            lock.withLock { sessions[owner] ?? [] }
        }

        /// Drops everything held for the owner.
        public static func forget(_ owner: AnyHashable) {
            lock.withLock {
                entries = entries.filter { $0.value.owner != owner }
                sessions[owner] = nil
            }
        }
    }
#endif
