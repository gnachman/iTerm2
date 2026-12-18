//
//  CompanionProtocolVersionTests.swift
//  CompanionCore
//
//  The app-version compatibility verdict: who (if anyone) must upgrade, given
//  each side's (revision, minimumPeer). The two ends evaluate independently and
//  must agree on which app to upgrade.
//

import XCTest
@testable import CompanionProtocol

final class CompanionProtocolVersionTests: XCTestCase {
    private func eval(_ localRev: Int, _ localMin: Int, _ peerRev: Int, _ peerMin: Int)
        -> CompanionProtocolVersion.Compatibility {
        CompanionProtocolVersion.evaluate(localRevision: localRev, localMinimumPeer: localMin,
                                          peerRevision: peerRev, peerMinimumPeer: peerMin)
    }

    func testEqualRevisionsAreCompatible() {
        XCTAssertEqual(eval(5, 5, 5, 5), .compatible)
    }

    func testNewerPeerWithinOurFloorIsCompatible() {
        // Peer is ahead but still accepts us, and we accept it.
        XCTAssertEqual(eval(5, 3, 7, 4), .compatible)
    }

    func testPeerTooOldForUs() {
        // Peer revision (3) is below our minimumPeer (5): they must upgrade.
        XCTAssertEqual(eval(8, 5, 3, 1), .peerMustUpgrade)
    }

    func testWeAreTooOldForPeer() {
        // Our revision (3) is below the peer's minimumPeer (5): we must upgrade.
        XCTAssertEqual(eval(3, 1, 8, 5), .selfMustUpgrade)
    }

    func testBothOutOfRangeResolvesToSelfUpgradeOnEachSide() {
        // A's view: A.rev=3 < B.min=5 -> selfMustUpgrade.
        XCTAssertEqual(eval(3, 5, 4, 5), .selfMustUpgrade)
        // B's view of the same standoff: B.rev=4 < A.min=5 -> selfMustUpgrade.
        XCTAssertEqual(eval(4, 5, 3, 5), .selfMustUpgrade)
        // Each side tells its own user to upgrade the app in front of them - so
        // upgrading both resolves it, with no "upgrade the other one" deadlock.
    }

    func testVerdictsAreConsistentAcrossSides() {
        // A (rev 8, min 5) vs B (rev 3, min 1): A sees peerMustUpgrade (upgrade B),
        // B sees selfMustUpgrade (upgrade B). Both point at B.
        XCTAssertEqual(eval(8, 5, 3, 1), .peerMustUpgrade)
        XCTAssertEqual(eval(3, 1, 8, 5), .selfMustUpgrade)
    }

    func testAIDecouplingRevisionConstants() {
        // Revision 13 is the AI-decoupling revision, and it is additive: the peer
        // floor is unchanged, so no compatible pairing is broken by the bump.
        XCTAssertEqual(CompanionProtocolVersion.aiDecouplingRevision, 13)
        XCTAssertEqual(CompanionProtocolVersion.minimumPeer, 11)
    }

    func testModalAlertRevisionConstants() {
        // Revision 14 is the mac-status revision, and it is additive: the peer
        // floor is unchanged, so no compatible pairing is broken by the bump.
        XCTAssertEqual(CompanionProtocolVersion.modalAlertRevision, 14)
        XCTAssertEqual(CompanionProtocolVersion.minimumPeer, 11)
    }

    func testBrowserInputRevisionConstants() {
        // Revision 15 is the browser-input revision, and it is additive: the peer
        // floor is unchanged, so no compatible pairing is broken by the bump.
        XCTAssertEqual(CompanionProtocolVersion.browserInputRevision, 15)
        XCTAssertEqual(CompanionProtocolVersion.minimumPeer, 11)
        XCTAssertEqual(CompanionProtocolVersion.evaluate(peerRevision: 14, peerMinimumPeer: 11), .compatible)
    }

    func testLaunchPromptRevisionConstants() {
        // Revision 16 is the launch-prompt revision, and it is additive: the peer
        // floor is unchanged, so no compatible pairing is broken by the bump.
        XCTAssertEqual(CompanionProtocolVersion.launchPromptRevision, 16)
        XCTAssertEqual(CompanionProtocolVersion.minimumPeer, 11)
        XCTAssertEqual(CompanionProtocolVersion.evaluate(peerRevision: 15, peerMinimumPeer: 11), .compatible)
    }

    func testRowLayoutRevisionConstants() {
        // Revision 17 is the row-layout revision, and it is additive: the peer
        // floor is unchanged, so an older phone or mac still pairs.
        XCTAssertEqual(CompanionProtocolVersion.current, 17)
        XCTAssertEqual(CompanionProtocolVersion.rowLayoutRevision, 17)
        XCTAssertEqual(CompanionProtocolVersion.minimumPeer, 11)
        XCTAssertEqual(CompanionProtocolVersion.evaluate(peerRevision: 16, peerMinimumPeer: 11), .compatible)
        XCTAssertEqual(eval(16, 11, 17, 11), .compatible)
        XCTAssertEqual(eval(17, 11, 16, 11), .compatible)
    }

    func testModalAlertRevisionIsBackwardCompatibleWithPriorPeers() {
        // A current build still talks to peers at the last three shipped
        // revisions, and they to it.
        XCTAssertEqual(eval(14, 11, 11, 11), .compatible)
        XCTAssertEqual(eval(14, 11, 12, 11), .compatible)
        XCTAssertEqual(eval(14, 11, 13, 11), .compatible)
        XCTAssertEqual(eval(13, 11, 14, 11), .compatible)
    }

    func testAIDecouplingIsBackwardCompatibleWithPriorPeers() {
        // A current build still talks to a revision-11 or -12 peer (the last two
        // shipped revisions): the AI-decoupling change added no hard incompatibility.
        XCTAssertEqual(eval(13, 11, 11, 11), .compatible)
        XCTAssertEqual(eval(13, 11, 12, 11), .compatible)
        // And a current peer talking to a current build.
        XCTAssertEqual(eval(13, 11, 13, 11), .compatible)
    }
}
