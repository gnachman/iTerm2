import XCTest
@testable import iTerm2SharedARC

final class iTermFindPasteboardTests: XCTestCase {
    private class Pasteboard: iTermFindPasteboard {
        var query = "outer"
        var reads = 0

        override var stringValue: String! {
            reads += 1
            return query
        }
    }

    func testNestedUpdateReadsOnceAndPreservesTheOuterQuery() {
        let pasteboard = Pasteboard()
        let observers = [NSObject(), NSObject()]
        var queries = [String]()
        for observer in observers {
            pasteboard.addObserver(observer) { sender, query, _ in
                XCTAssertNil(sender)
                queries.append(query)
                if queries.count == 1 {
                    pasteboard.query = "inner"
                    pasteboard.updateObservers(nil, internallyGenerated: false)
                }
            }
        }
        withExtendedLifetime(observers) {
            pasteboard.updateObservers(nil, internallyGenerated: false)
        }

        // The notification center skips the observer that is already handling the outer update.
        XCTAssertEqual(queries, ["outer", "inner", "outer"])
        XCTAssertEqual(pasteboard.reads, 2)
    }
}
