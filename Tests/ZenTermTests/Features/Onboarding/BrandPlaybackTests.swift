import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct BrandPlaybackTests {
    @Test func occlusionExcludesHiddenTimeAndCancellationIsFinal() {
        var playback = BrandPlayback(.full)
        playback.update(visible: false, reduced: false, at: 0)
        #expect(!playback.playing)
        playback.update(visible: true, reduced: false, at: 10)
        playback.update(visible: true, reduced: false, at: 11)
        playback.update(visible: false, reduced: false, at: 12)
        #expect(!playback.playing)
        #expect(playback.age(at: 40) == 2)
        playback.update(visible: true, reduced: false, at: 50)
        #expect(playback.age(at: 51) == 3)
        playback.cancel(at: 51)
        #expect(playback.age(at: 52) == 3)
        playback.update(visible: true, reduced: false, at: 60)
        #expect(!playback.playing)
    }

    @Test func finishSharesTheDismissalClocksTimeline() {
        var playback = BrandPlayback(.finish)
        playback.update(visible: true, reduced: false, at: 0)
        #expect(playback.age(at: 0) == 0)
        #expect(playback.age(at: Motion.Brand.resolution) == Motion.Brand.resolution)
    }

    @Test func reduceMotionSettlesWithoutReplaying() {
        var playback = BrandPlayback(.finish)
        playback.update(visible: true, reduced: false, at: 0)
        #expect(playback.age(at: 1) == 1)
        playback.update(visible: true, reduced: true, at: 1)
        #expect(playback.settled)
        #expect(!playback.playing)
        playback.update(visible: true, reduced: false, at: 2)
        #expect(!playback.playing)
    }
}
