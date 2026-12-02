import XCTest
@testable import iTerm2SharedARC

// When writing a global agent prompt offers to add SubagentStart to an older hook install.
final class ClaudeCodeSubagentHookOfferTests: XCTestCase {
    private func shouldOffer(prompt: String = "Always run the tests.",
                             installed: Bool = true,
                             requiredHealthy: Bool = true,
                             everyEventHealthy: Bool = false,
                             offered: Bool = false) -> Bool {
        return ClaudeCodeSubagentHookOffer.shouldOffer(globalPrompt: prompt,
                                                       hookInstalled: installed,
                                                       requiredHealthy: requiredHealthy,
                                                       everyEventHealthy: everyEventHealthy,
                                                       offeredThisLaunch: offered)
    }

    // A working install from before SubagentStart, and a prompt that would miss subagents.
    func testOffersForAnOlderInstall() {
        XCTAssertTrue(shouldOffer())
    }

    // No prompt, or only whitespace, has nothing to deliver.
    func testNoOfferWithoutAPrompt() {
        XCTAssertFalse(shouldOffer(prompt: ""))
        XCTAssertFalse(shouldOffer(prompt: " \n\t"))
    }

    // Nothing to update where the hook isn't installed: that is the installer's job.
    func testNoOfferWithoutAnInstall() {
        XCTAssertFalse(shouldOffer(installed: false))
    }

    // A broken install gets the health monitor's repair prompt instead.
    func testNoOfferForABrokenInstall() {
        XCTAssertFalse(shouldOffer(requiredHealthy: false))
    }

    // An install with every event, SubagentStart included, needs nothing.
    func testNoOfferForACompleteInstall() {
        XCTAssertFalse(shouldOffer(everyEventHealthy: true))
    }

    // Once per launch: every edit of the prompt ends editing again.
    func testOffersOncePerLaunch() {
        XCTAssertFalse(shouldOffer(offered: true))
    }
}
