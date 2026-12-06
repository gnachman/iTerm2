//
//  KittyFeatureQueryTests.swift
//  ModernTests
//
//  Feature queries of the kitty graphics protocol: a query (a=q) with e=<action> asks which keys
//  the terminal supports for that action. kitty 0.51.1 answers it in grman_handle_command
//  (graphics.c) with the keys supported_keys_for_query echoes, before it loads any data and
//  without touching an upload in progress. Every expected reply below was observed from kitty
//  0.51.1 itself, driven headless (its own Screen and GraphicsManager, no window), and is quoted
//  byte for byte, except where a comment says iTerm2 leaves a key out because it does not
//  support it.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

final class KittyFeatureQueryTests: XCTestCase {
    private final class Delegate: NSObject, KittyImageControllerDelegate {
        var reports = [String]()
        func kittyImageControllerReport(message: String) {
            reports.append(message)
        }
        func kittyImageControllerPlacementsDidChange() {}
        func kittyImageControllerCursorCoord() -> VT100GridAbsCoord {
            return VT100GridAbsCoord(x: 0, y: 0)
        }
        func kittyImageControllerMoveCursor(dx: Int, dy: Int) {}
        func kittyImageControllerCellSize() -> NSSize {
            return NSSize(width: 10, height: 20)
        }
        func kittyImageControllerScreenAbsLine() -> Int64 {
            return 0
        }
    }

    // KittyImageController.delegate is weak, so the tests keep their delegates alive here.
    private var delegates = [Delegate]()

    private func makeController() -> (KittyImageController, Delegate) {
        let delegate = Delegate()
        delegates.append(delegate)
        let controller = KittyImageController()
        controller.delegate = delegate
        return (controller, delegate)
    }

    // Sends the APC body `control`, followed by `payload` in base64 when it is given.
    private func send(_ controller: KittyImageController,
                      _ control: String,
                      _ payload: Data? = nil,
                      file: StaticString = #filePath,
                      line: UInt = #line) {
        let apc = payload.map { control + ";" + $0.base64EncodedString() } ?? control
        guard let command = KittyImageCommand(apc) else {
            XCTFail("the parser refused \(apc)", file: file, line: line)
            return
        }
        controller.execute(command: command)
    }

    private func reply(_ body: String) -> String {
        return "\u{1B}_G" + body + "\u{1B}\\"
    }

    // The replies to each command, sent one at a time to a new controller.
    private func replies(_ commands: [String]) -> [[String]] {
        return commands.map { command in
            let (controller, delegate) = makeController()
            send(controller, command)
            return delegate.reports
        }
    }

    // Twelve bytes: a 2x2 image in RGB.
    private static let rgb2x2 = Data(0..<12)

    // MARK: - Replies

    // The protocol's own example. kitty: “ESC_Gi=31,e=T,C=1,U=1;OKESC\”, with C before U because
    // kitty lists the keys in its own order.
    func testDocumentedExampleReportsCursorPolicyAndUnicodePlaceholders() {
        XCTAssertEqual(replies(["a=q,i=31,e=T,U=1,C=1"]), [[reply("i=31,e=T,C=1,U=1;OK")]])
    }

    // Relative placements are detected with e=p (or e=T) and the P, Q, H and V keys.
    // kitty: “ESC_Gi=1,e=p,p=2,x=3,y=4,w=5,h=6,X=7,Y=8,c=9,r=10,C=1,U=1,z=-3,P=11,Q=12,H=-2,V=5;OKESC\”.
    func testEveryPlacementKeyIsReported() {
        let keys = "t=f,o=z,f=100,s=10,v=20,S=30,O=40,N=1,p=2,x=3,y=4,w=5,h=6,X=7,Y=8,c=9,r=10,C=1,U=1,z=-3,P=11,Q=12,H=-2,V=5"
        XCTAssertEqual(replies(["a=q,i=1,e=p," + keys]),
                       [[reply("i=1,e=p,p=2,x=3,y=4,w=5,h=6,X=7,Y=8,c=9,r=10,C=1,U=1,z=-3,P=11,Q=12,H=-2,V=5;OK")]])
    }

    // kitty for e=T: “ESC_Gi=1,e=T,t=f,o=z,f=100,s=10,v=20,S=30,O=40,N=1,p=2,x=3,y=4,w=5,h=6,X=7,
    // Y=8,c=9,r=10,C=1,U=1,z=-3,P=11,Q=12,H=-2,V=5;OKESC\”, and for e=t:
    // “ESC_Gi=1,e=t,t=f,o=z,f=100,s=10,v=20,S=30,O=40,N=1;OKESC\”. iTerm2 leaves out N=1: it
    // reads the usage hint but nothing uses it.
    func testEveryTransmissionKeyIsReportedExceptUsageHints() {
        let keys = "t=f,o=z,f=100,s=10,v=20,S=30,O=40,N=1,p=2,x=3,y=4,w=5,h=6,X=7,Y=8,c=9,r=10,C=1,U=1,z=-3,P=11,Q=12,H=-2,V=5"
        XCTAssertEqual(replies(["a=q,i=1,e=T," + keys, "a=q,i=1,e=t," + keys]),
                       [[reply("i=1,e=T,t=f,o=z,f=100,s=10,v=20,S=30,O=40,p=2,x=3,y=4,w=5,h=6,X=7,Y=8,c=9,r=10,C=1,U=1,z=-3,P=11,Q=12,H=-2,V=5;OK")],
                        [reply("i=1,e=t,t=f,o=z,f=100,s=10,v=20,S=30,O=40;OK")]])
    }

    // kitty for e=q with t=s: “ESC_Gi=1,e=q,t=s,f=24,s=10,v=20;OKESC\”.
    func testQueryActionReportsTransmissionKeys() {
        XCTAssertEqual(replies(["a=q,i=1,e=q,t=s,f=24,s=10,v=20"]), [[reply("i=1,e=q,t=s,f=24,s=10,v=20;OK")]])
    }

    // kitty for e=d: “ESC_Gi=1,e=d,d=I,p=2,x=3,y=4,z=-5;OKESC\”; the w, h, c and r keys mean
    // nothing to a deletion and are not reported.
    func testDeletionKeysAreReported() {
        XCTAssertEqual(replies(["a=q,i=1,e=d,d=I,p=2,x=3,y=4,z=-5,w=5,h=6,c=9,r=10"]),
                       [[reply("i=1,e=d,d=I,p=2,x=3,y=4,z=-5;OK")]])
    }

    // Every deletion letter but f and F is reported. kitty reports each letter, including
    // “ESC_Gi=1,e=d,d=f;OKESC\”; iTerm2 has no animation frames, so d=f and d=F are left out.
    func testDeletionLettersAreReportedExceptAnimationFrames() {
        let letters = Array("aAiInNpPqQrRxXyYzZcC")
        XCTAssertEqual(replies(letters.map { "a=q,i=1,e=d,d=\($0)" }),
                       letters.map { [reply("i=1,e=d,d=\($0);OK")] })
        XCTAssertEqual(replies(["a=q,i=1,e=d,d=f", "a=q,i=1,e=d,d=F"]),
                       [[reply("i=1,e=d;OK")], [reply("i=1,e=d;OK")]])
    }

    // kitty answers an action letter it does not know without e: “ESC_Gi=31;OKESC\” for e=z and
    // for e=Q.
    func testUnknownActionIsAnsweredWithoutE() {
        XCTAssertEqual(replies(["a=q,i=31,e=z,U=1", "a=q,i=31,e=Q"]),
                       [[reply("i=31;OK")], [reply("i=31;OK")]])
    }

    // iTerm2 has no animation: it refuses a=f and a=c and ignores a=a, so it answers a query
    // about them as kitty answers an action it does not know. kitty supports them and answers
    // “ESC_Gi=1,e=f,t=f,o=z,f=32,s=10,v=20,S=30,O=40,N=1,x=3,y=4,c=9,r=10,z=-3,X=1,Y=8;OKESC\”,
    // “ESC_Gi=1,e=a,s=3,v=4,r=10,c=9,z=-3;OKESC\” and
    // “ESC_Gi=1,e=c,r=10,c=9,x=3,y=4,w=5,h=6,X=7,Y=8,C=1;OKESC\”.
    func testAnimationActionsAreReportedAsUnsupported() {
        XCTAssertEqual(replies(["a=q,i=1,e=f,t=f,o=z,f=32,s=10,v=20,S=30,O=40,N=1,x=3,y=4,c=9,r=10,z=-3,X=1,Y=8,w=5,h=6",
                                "a=q,i=1,e=a,s=3,v=4,r=10,c=9,z=-3,x=1",
                                "a=q,i=1,e=c,r=10,c=9,x=3,y=4,w=5,h=6,X=7,Y=8,C=1,z=1"]),
                       [[reply("i=1;OK")], [reply("i=1;OK")], [reply("i=1;OK")]])
    }

    // The indexed color formats are reported for a transmission, and not for an animation
    // frame. kitty: “ESC_Gi=1,e=t,f=8;OKESC\”, “ESC_Gi=1,e=T,f=16;OKESC\”,
    // “ESC_Gi=1,e=q,f=8;OKESC\” and, for e=f with f=8, “ESC_Gi=1,e=f;OKESC\”, which iTerm2
    // answers without e because it has no animation.
    func testIndexedFormatsAreReported() {
        XCTAssertEqual(replies(["a=q,i=1,e=t,f=8", "a=q,i=1,e=T,f=16", "a=q,i=1,e=q,f=8", "a=q,i=1,e=f,f=8"]),
                       [[reply("i=1,e=t,f=8;OK")], [reply("i=1,e=T,f=16;OK")], [reply("i=1,e=q,f=8;OK")],
                        [reply("i=1;OK")]])
    }

    // A key whose value is not supported is left out. kitty: “ESC_Gi=1,e=T;OKESC\” for C=2, U=2
    // and N=2 (only 1 means anything for C and U); “ESC_Gi=1,e=t;OKESC\” for f=99 and for f=0
    // (f=0 is the default, RGBA); “ESC_Gi=1,e=t,v=10000;OKESC\” for s=10001 and v=10000 (the
    // largest width or height is 10000); and “ESC_Gi=1,e=t,f=32;OKESC\” for f=32.
    func testUnsupportedValuesAreLeftOut() {
        XCTAssertEqual(replies(["a=q,i=1,e=T,C=2,U=2,N=2",
                                "a=q,i=1,e=t,f=99",
                                "a=q,i=1,e=t,f=0",
                                "a=q,i=1,e=t,s=10001,v=10000",
                                "a=q,i=1,e=t,f=32",
                                "a=q,i=1,e=t,t=d,o=z"]),
                       [[reply("i=1,e=T;OK")],
                        [reply("i=1,e=t;OK")],
                        [reply("i=1,e=t;OK")],
                        [reply("i=1,e=t,v=10000;OK")],
                        [reply("i=1,e=t,f=32;OK")],
                        [reply("i=1,e=t,t=d,o=z;OK")]])
    }

    // The reply names only the image id: a placement id in the query is reported only as a key
    // of an action that has placements. kitty: “ESC_Gi=31,e=T,p=3,U=1;OKESC\” and
    // “ESC_Gi=31,e=t,f=24;OKESC\”.
    func testPlacementIdIsReportedAsAKeyOnly() {
        XCTAssertEqual(replies(["a=q,i=31,p=3,e=T,U=1", "a=q,i=31,p=7,e=t,f=24"]),
                       [[reply("i=31,e=T,p=3,U=1;OK")], [reply("i=31,e=t,f=24;OK")]])
    }

    // A payload and m=1 are ignored. kitty: “ESC_Gi=31,e=t,f=24,s=1,v=1;OKESC\” and
    // “ESC_Gi=31,e=t,f=24;OKESC\”.
    func testPayloadAndMoreFlagAreIgnored() {
        let (controller, delegate) = makeController()
        send(controller, "a=q,i=31,e=t,f=24,s=1,v=1", Data([1, 2, 3]))
        send(controller, "a=q,i=31,e=t,m=1,f=24")
        XCTAssertEqual(delegate.reports, [reply("i=31,e=t,f=24,s=1,v=1;OK"), reply("i=31,e=t,f=24;OK")])
        XCTAssertEqual(controller.storedImageCount, 0)
    }

    // As for any query, a feature query with no image id gets no reply, even when it names an
    // image number, and one that names both is refused. kitty: nothing for “a=q,e=T,U=1” and “a=q,I=5,e=T,U=1”, and “ESC_Gi=1,I=5;EINVAL:
    // Must not specify both image id and image numberESC\” for “a=q,i=1,I=5,e=T,U=1”, also with
    // q=1, and nothing with q=2.
    func testImageIdIsRequiredAndNumberIsRefusedWithIt() {
        let both = reply("i=1,I=5;EINVAL:Must not specify both image id and image number")
        XCTAssertEqual(replies(["a=q,e=T,U=1",
                                "a=q,I=5,e=T,U=1",
                                "a=q,i=1,I=5,e=T,U=1",
                                "a=q,i=1,I=5,e=T,U=1,q=1",
                                "a=q,i=1,I=5,e=T,U=1,q=2"]),
                       [[], [], [both], [both], []])
    }

    // q=1 suppresses the reply OK and q=2 every reply. kitty: nothing for either.
    func testQuietSuppressesTheReply() {
        XCTAssertEqual(replies(["a=q,i=31,e=T,U=1,q=1", "a=q,i=31,e=T,U=1,q=2"]), [[], []])
    }

    // The e key means nothing outside a query. kitty: “ESC_Gi=50;OKESC\”.
    func testFeatureKeyOnATransmissionIsIgnored() {
        XCTAssertEqual(replies(["a=t,i=50,e=T,U=1,f=24,s=1,v=1;AQID"]), [[reply("i=50;OK")]])
    }

    // MARK: - Uploads in progress

    // A feature query in the middle of a chunked upload is answered at once and the upload
    // completes. kitty: “ESC_Gi=41,e=T,U=1;OKESC\ESC_Gi=40;OKESC\ESC_Gi=40;OKESC\”, the last reply
    // being the put that shows the image loaded.
    func testFeatureQueryDoesNotDisturbAnUpload() {
        let (controller, delegate) = makeController()
        send(controller, "a=t,i=40,f=24,s=2,v=2,m=1", Self.rgb2x2.prefix(6))
        send(controller, "a=q,i=41,e=T,U=1")
        send(controller, "m=0", Self.rgb2x2.suffix(6))
        send(controller, "a=p,i=40,q=0")
        XCTAssertEqual(delegate.reports, [reply("i=41,e=T,U=1;OK"), reply("i=40;OK"), reply("i=40;OK")])
    }

    // With m=1 or a payload the feature query still leaves the upload alone. kitty:
    // “ESC_Gi=43,e=T,U=1;OKESC\ESC_Gi=42;OKESC\” and “ESC_Gi=45,e=t,f=24;OKESC\ESC_Gi=44;OKESC\”.
    func testFeatureQueryWithMoreFlagOrPayloadDoesNotDisturbAnUpload() {
        let (controller, delegate) = makeController()
        send(controller, "a=t,i=42,f=24,s=2,v=2,m=1", Self.rgb2x2.prefix(6))
        send(controller, "a=q,i=43,e=T,U=1,m=1")
        send(controller, "m=0", Self.rgb2x2.suffix(6))
        send(controller, "a=t,i=44,f=24,s=2,v=2,m=1", Self.rgb2x2.prefix(6))
        send(controller, "a=q,i=45,e=t,f=24", Data([255, 255, 255]))
        send(controller, "m=0", Self.rgb2x2.suffix(6))
        XCTAssertEqual(delegate.reports, [reply("i=43,e=T,U=1;OK"), reply("i=42;OK"),
                                          reply("i=45,e=t,f=24;OK"), reply("i=44;OK")])
    }

    // An upload begun by a query cannot complete, because the image a query loads is freed, and
    // the feature query does not change that. kitty: “ESC_Gi=83,e=t,f=24;OKESC\” and nothing
    // for the last chunk.
    func testFeatureQueryDuringAnUploadBegunByAQuery() {
        let (controller, delegate) = makeController()
        send(controller, "a=q,i=82,f=24,s=2,v=2,m=1", Self.rgb2x2.prefix(6))
        send(controller, "a=q,i=83,e=t,f=24")
        send(controller, "m=0", Self.rgb2x2.suffix(6))
        XCTAssertEqual(delegate.reports, [reply("i=83,e=t,f=24;OK")])
    }

    // A feature query in the middle of a chunked animation frame leaves the frame in progress, so
    // its last chunk gets the frame's reply. kitty, which supports animation:
    // “ESC_Gi=81,e=f,r=1;OKESC\ESC_Gi=80,r=2;OKESC\”. iTerm2 refuses frames, so the frame's reply
    // is its refusal, still naming frame 2, and the feature query is answered without e.
    func testFeatureQueryDoesNotDisturbARefusedAnimationFrame() {
        let (controller, delegate) = makeController()
        send(controller, "a=t,i=80,f=24,s=2,v=2,q=2", Self.rgb2x2)
        send(controller, "a=f,i=80,f=32,s=1,v=1,m=1", Data([1, 2]))
        send(controller, "a=q,i=81,e=f,r=1")
        send(controller, "a=f,m=0", Data([3, 4]))
        XCTAssertEqual(delegate.reports, [reply("i=81;OK"), reply("i=80,r=2;EINVAL:Animation is not supported")])
    }
}
