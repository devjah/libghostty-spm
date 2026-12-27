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
}
