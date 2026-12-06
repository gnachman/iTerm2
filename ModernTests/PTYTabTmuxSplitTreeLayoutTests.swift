//
//  PTYTabTmuxSplitTreeLayoutTests.swift
//  ModernTests
//
//  The set-tab-layout API call hands a tmux tab a split tree with a grid size
//  for each pane. The tab turns the tree into a tmux layout string and sends
//  tmux the new window size and a select-layout command. These drive a real
//  PTYTab with tmux sessions and a real TmuxController over a gateway that
//  records what it writes, with no window on screen.
//

import XCTest
@testable import iTerm2SharedARC

final class PTYTabTmuxSplitTreeLayoutTests: XCTestCase {
    private var tmux: TmuxRecordingGateway!
    private var controller: TmuxController!
    private var sessions = [PTYSession]()

    override func setUp() {
        super.setUp()
        tmux = TmuxRecordingGateway()
        controller = TmuxController(gateway: tmux.gateway,
                                    clientName: "split-tree-layout-test",
                                    profile: [:],
                                    profileModel: nil)
    }

    override func tearDown() {
        // -setTmuxPane: registers the session's task with the shared notifier.
        for session in sessions {
            if let task = session.shell as AnyObject as? iTermTask {
                TaskNotifier.sharedInstance().deregister(task)
            }
        }
        sessions = []
        TmuxControllerRegistry.sharedInstance().setController(nil, forClient: controller.clientName)
        controller = nil
        tmux = nil
        super.tearDown()
    }

    private func tmuxSession(pane: Int32) -> PTYSession {
        let session = PTYSession(synthetic: false)!
        session.view = SessionView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        session.setTmuxPane(pane)
        sessions.append(session)
        return session
    }

    // A tmux tab in window @1 whose root split view holds the given panes
    // side by side.
    private func makeTab(panes: [Int32]) -> (PTYTab, [PTYSession]) {
        let root = PTYSplitView(frame: NSRect(x: 0, y: 0, width: 601, height: 300))
        root.isVertical = true
        let map = NSMapTable<SessionView, PTYSession>.strongToStrongObjects()
        let tabSessions = panes.map { tmuxSession(pane: $0) }
        for session in tabSessions {
            root.addSubview(session.view!)
            map.setObject(session, forKey: session.view!)
        }
        let tab = PTYTab(root: root, sessions: map)!
        // A tmux tab gets its controller when it is opened from a tmux layout.
        tab.setValue(controller, forKey: "tmuxController_")
        tab.setValue(1, forKey: "tmuxWindow")
        for session in tabSessions {
            session.delegate = tab
        }
        return (tab, tabSessions)
    }

    private func sessionLink(guid: String, width: Int32, height: Int32) -> ITMSplitTreeNode_SplitTreeLink {
        let link = ITMSplitTreeNode_SplitTreeLink()
        link.session.uniqueIdentifier = guid
        link.session.gridSize.width = width
        link.session.gridSize.height = height
        return link
    }

    private func tree(vertical: Bool, links: [ITMSplitTreeNode_SplitTreeLink]) -> ITMSplitTreeNode {
        let node = ITMSplitTreeNode()
        node.vertical = vertical
        for link in links {
            node.linksArray.add(link)
        }
        return node
    }

    private var selectLayoutCommands: [String] {
        return tmux.written.filter { $0.hasPrefix("select-layout") }
    }

    // A tree naming a session the tab does not have cannot be turned into a
    // layout. The tab refuses it and tells tmux nothing.
    func testUnknownSessionIsRefusedAndNothingIsSentToTmux() {
        let (tab, tabSessions) = makeTab(panes: [0, 1])
        let requested = tree(vertical: true,
                             links: [sessionLink(guid: tabSessions[0].guid, width: 30, height: 20),
                                     sessionLink(guid: "no-such-session", width: 40, height: 20)])
        let writtenBefore = tmux.written

        XCTAssertFalse(tab.setSizesFrom(requested))

        XCTAssertEqual(tmux.written, writtenBefore)
    }

    // Control: a tree naming the tab's own sessions is accepted and sent to
    // tmux as a layout of two panes side by side.
    func testKnownSessionsAreSentToTmux() {
        let (tab, tabSessions) = makeTab(panes: [0, 1])
        let requested = tree(vertical: true,
                             links: [sessionLink(guid: tabSessions[0].guid, width: 30, height: 20),
                                     sessionLink(guid: tabSessions[1].guid, width: 40, height: 20)])

        XCTAssertTrue(tab.setSizesFrom(requested))

        XCTAssertEqual(selectLayoutCommands.count, 1, "\(tmux.written)")
        XCTAssertTrue(selectLayoutCommands.first?.contains("71x20,0,0{30x20,0,0,0,40x20,31,0,1}") ?? false,
                      "\(selectLayoutCommands)")
    }

    // A tab with one pane has a tree whose root holds a single session link.
    // tmux is sent that pane as the whole layout, not as a split with one
    // child.
    func testOnePaneTabIsSentAsALeaf() {
        let (tab, tabSessions) = makeTab(panes: [5])
        let requested = tree(vertical: false,
                             links: [sessionLink(guid: tabSessions[0].guid, width: 80, height: 24)])

        XCTAssertTrue(tab.setSizesFrom(requested))
        XCTAssertEqual(selectLayoutCommands.count, 1, "\(tmux.written)")
        XCTAssertTrue(selectLayoutCommands.first?.contains(",80x24,0,0,5\"") ?? false,
                      "\(selectLayoutCommands)")
    }

    // A root holding a single link to a nested node is the nested node's
    // layout.
    func testRootWithOneNestedNodeIsTheNestedNodesLayout() {
        let (tab, tabSessions) = makeTab(panes: [0, 1])
        let inner = tree(vertical: true,
                         links: [sessionLink(guid: tabSessions[0].guid, width: 30, height: 20),
                                 sessionLink(guid: tabSessions[1].guid, width: 40, height: 20)])
        let nodeLink = ITMSplitTreeNode_SplitTreeLink()
        nodeLink.node = inner
        let requested = tree(vertical: false, links: [nodeLink])

        XCTAssertTrue(tab.setSizesFrom(requested))
        XCTAssertEqual(selectLayoutCommands.count, 1, "\(tmux.written)")
        XCTAssertTrue(selectLayoutCommands.first?.contains(",71x20,0,0{30x20,0,0,0,40x20,31,0,1}\"") ?? false,
                      "\(selectLayoutCommands)")
    }
}
