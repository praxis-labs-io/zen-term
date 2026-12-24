import Sparkle
import os

@testable import ZenTerm

final class RecordedReplies: Sendable {
    private let seen = OSAllocatedUnfairLock<[SPUUserUpdateChoice]>(initialState: [])
    var choices: [SPUUserUpdateChoice] { seen.withLock { $0 } }
    var reply: AppUpdate.Reply { { [seen] choice in seen.withLock { $0.append(choice) } } }
}
