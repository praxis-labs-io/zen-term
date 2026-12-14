import Testing

@testable import ZenTermAppTestSupport

extension Trait where Self == ReducedMotion {
    static var reducedMotion: Self { Self() }
    static var scopedMotion: Self { Self(enabled: nil) }
}
