@testable import GhosttyTerminal
import Testing

/// Output holds the display link for as long as a program redraws; only a
/// scroll is worth an iPhone's 120 frames a second.
@MainActor
struct TerminalFrameRateTests {
    @Test
    func `an iPhone draws output at 60 and a scroll at 120`() {
        #expect(TerminalSurfaceCoordinator.frameRateRange(isPhone: true, isScrolling: false).maximum == 60)
        #expect(TerminalSurfaceCoordinator.frameRateRange(isPhone: true, isScrolling: true).maximum == 120)
    }

    @Test
    func `other devices keep 120 and nothing goes under 60`() {
        for isScrolling in [false, true] {
            #expect(TerminalSurfaceCoordinator.frameRateRange(isPhone: false, isScrolling: isScrolling).maximum == 120)
            #expect(TerminalSurfaceCoordinator.frameRateRange(isPhone: true, isScrolling: isScrolling).minimum == 60)
        }
    }

    @Test
    func `either scroll lifts the rate until both have ended`() {
        let core = TerminalSurfaceCoordinator()
        let resting = core.currentFrameRateRange.maximum
        core.isHostScrolling = true
        #expect(core.currentFrameRateRange.maximum == 120)
        core.isScrolling = true
        core.isScrolling = false
        #expect(core.currentFrameRateRange.maximum == 120)
        core.isHostScrolling = false
        #expect(core.currentFrameRateRange.maximum == resting)
    }

    @Test
    func `a scroll holds the display link with no frame owed, and its end lets go`() {
        let core = TerminalSurfaceCoordinator()
        core.isAttached = { true }
        func idle() {
            // The first draws; the rest find nothing to do.
            for frame in 1 ... 40 {
                let at = Double(frame) / 120
                core.tick(context: .init(duration: 1 / 120, timestamp: at, targetTimestamp: at + 1 / 120))
            }
        }
        core.isHostScrolling = true
        idle()
        #expect(core.holdsDisplayLink)
        core.isHostScrolling = false
        idle()
        #expect(!core.holdsDisplayLink)
    }
}
