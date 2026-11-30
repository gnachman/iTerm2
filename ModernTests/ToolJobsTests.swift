//
//  ToolJobsTests.swift
//  ModernTests
//
//  Characterization tests for ToolJobs, the toolbelt's Jobs tool. It is a
//  view that hosts a job tree view controller, sized to fill the tool and set
//  up for the toolbelt (no animation, no visual effect background, a short
//  control strip, the toolbelt font), and that takes the current session's
//  shell pid and process info provider from the toolbelt's delegate whenever
//  the toolbelt refreshes it or the tree is about to refresh itself.
//
//  The toolbelt creates the tool from its registered class and reaches its
//  methods by selector, so the tests find the class by name and send its
//  methods through @objc protocols. The job tree view controller is found as
//  the next responder of the tool's one subview, and its settings are read by
//  key-value coding. The toolbelt's delegates are stand-ins that implement
//  only the selectors the tool sends, installed by key-value coding.
//

import XCTest
import ObjectiveC
import UniformTypeIdentifiers
@testable import iTerm2SharedARC

// The tool's methods, sent by selector as the toolbelt sends them.
@objc private protocol ToolJobsSelectors {
    @objc(updateJobs)
    func updateJobsBySelector()

    @objc(relayout)
    func relayoutBySelector()

    @objc(shutdown)
    func shutdownBySelector()

    @objc(fixCursor)
    func fixCursorBySelector()

    @objc(minimumHeight)
    func minimumHeightBySelector() -> CGFloat

    @objc(tableView:pasteboardWriterForRow:)
    func pasteboardWriterBySelector(_ tableView: NSTableView, row: Int) -> NSPasteboardWriting?
}

// The shared process cache, the job tree's default provider.
@objc private protocol ToolJobsProcessCacheSelectors {
    @objc(sharedInstance)
    func sharedInstanceBySelector() -> AnyObject
}

// The class method by which a tool whose instances answer
// -initWithFrame:URL:identifier: tells the toolbelt that it is not dynamic.
@objc private protocol ToolJobsDynamicToolSelectors {
    @objc(isDynamic)
    func isDynamicBySelector() -> Bool
}

// The job tree view controller's refresh, which runs its willRefresh block.
@objc private protocol ToolJobsTreeSelectors {
    @objc(periodicRefresh)
    func periodicRefreshBySelector()
}

// Stands in for the session's process info provider. The job tree asks it
// only for a pid's process info.
private final class ToolJobsFakeProvider: NSObject {
    @objc(processInfoForPid:)
    func processInfo(forPid pid: pid_t) -> AnyObject? {
        return nil
    }
}

// Stands in for the toolbelt view's delegate (the window).
private final class ToolJobsFakeToolbeltDelegate: NSObject {
    var pid: pid_t = 0
    var provider: AnyObject?
    var mouseCursorUpdates = 0

    @objc func toolbeltCurrentShellProcessId() -> pid_t {
        return pid
    }

    @objc func toolbeltCurrentShellProcessInfoProvider() -> AnyObject? {
        return provider
    }

    @objc func toolbeltUpdateMouseCursor() {
        mouseCursorUpdates += 1
    }
}

// Stands in for the tool wrapper's delegate (the toolbelt view), whose
// delegate is the window.
private final class ToolJobsFakeWrapperDelegate: NSObject {
    @objc var delegate: AnyObject?
}

final class ToolJobsTests: XCTestCase {
    private let frame = NSRect(x: 0, y: 0, width: 200, height: 300)

    private func sharedProcessCache() throws -> AnyObject {
        let cls: AnyObject = try XCTUnwrap(NSClassFromString("iTermProcessCache"))
        return try XCTUnwrap(cls.sharedInstanceBySelector?())
    }

    private func unitClass() throws -> NSView.Type {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("ToolJobs"))
        return try XCTUnwrap(cls as? NSView.Type)
    }

    private func makeTool() throws -> NSView {
        return try unitClass().init(frame: frame)
    }

    private func tree(of tool: NSView) throws -> NSViewController {
        XCTAssertEqual(tool.subviews.count, 1)
        let view = try XCTUnwrap(tool.subviews.first)
        return try XCTUnwrap(view.nextResponder as? NSViewController)
    }

    private struct Hosted {
        let wrapper: NSView
        let tool: NSView
        let wrapperDelegate: ToolJobsFakeWrapperDelegate
        let toolbeltDelegate: ToolJobsFakeToolbeltDelegate
    }

    // Puts the tool where a tool wrapper finds it (the wrapper is the tool's
    // superview's superview) and gives the wrapper stand-in delegates.
    private func hostedTool() throws -> Hosted {
        let tool = try makeTool()
        let wrapper = iTermToolWrapper(frame: frame)
        let container = NSView(frame: frame)
        wrapper.addSubview(container)
        container.addSubview(tool)
        let wrapperDelegate = ToolJobsFakeWrapperDelegate()
        let toolbeltDelegate = ToolJobsFakeToolbeltDelegate()
        wrapperDelegate.delegate = toolbeltDelegate
        wrapper.setValue(wrapperDelegate, forKey: "delegate")
        XCTAssertTrue(tool.toolWrapper() === wrapper)
        return Hosted(wrapper: wrapper,
                      tool: tool,
                      wrapperDelegate: wrapperDelegate,
                      toolbeltDelegate: toolbeltDelegate)
    }

    func testClassProtocolsAndSelectors() throws {
        let cls = try unitClass()
        XCTAssertTrue(cls.superclass() === NSView.self)
        for name in ["ToolbeltTool", "NSComboBoxDelegate", "NSTableViewDelegate", "NSTableViewDataSource"] {
            let proto = try XCTUnwrap(NSProtocolFromString(name), name)
            XCTAssertTrue(class_conformsToProtocol(cls, proto), name)
        }
        let instanceMethods = [
            "initWithFrame:": "@48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16",
            "updateJobs": "v16@0:8",
            "relayout": "v16@0:8",
            "shutdown": "v16@0:8",
            "fixCursor": "v16@0:8",
            "isFlipped": "B16@0:8",
            "minimumHeight": "d16@0:8",
            "resizeSubviewsWithOldSize:": "v32@0:8{CGSize=dd}16",
            "tableView:pasteboardWriterForRow:": "@32@0:8@16q24",
            "killable": "B16@0:8",
            "setKillable:": "v20@0:8B16",
        ]
        for (name, encoding) in instanceMethods {
            let method = try XCTUnwrap(class_getInstanceMethod(cls, NSSelectorFromString(name)), name)
            XCTAssertEqual(String(cString: try XCTUnwrap(method_getTypeEncoding(method), name)), encoding, name)
        }
        let classMethod = try XCTUnwrap(class_getClassMethod(cls, NSSelectorFromString("supportedProfileTypes")))
        XCTAssertEqual(String(cString: try XCTUnwrap(method_getTypeEncoding(classMethod))), "Q16@0:8")
    }

    func testSupportedProfileTypesIsTerminalOnly() throws {
        let cls = try XCTUnwrap(try unitClass() as? ToolbeltTool.Type)
        XCTAssertEqual(cls.supportedProfileTypes, ProfileType.terminal)
    }

    func testFlippedWithAMinimumHeightOf76() throws {
        let tool = try makeTool()
        XCTAssertTrue(tool.isFlipped)
        let minimumHeight = (tool as AnyObject).minimumHeightBySelector?()
        XCTAssertEqual(minimumHeight, 76)
    }

    func testTheJobTreeIsSetUpForTheToolbelt() throws {
        let tool = try makeTool()
        let controller = try tree(of: tool)
        XCTAssertEqual(controller.value(forKey: "pid") as? Int32, 1)
        XCTAssertEqual(controller.value(forKey: "animateChanges") as? Bool, false)
        XCTAssertEqual(controller.value(forKey: "useVisualEffectView") as? Bool, false)
        XCTAssertEqual(controller.value(forKey: "toolbarHeight") as? CGFloat, 28)
        XCTAssertEqual(controller.value(forKey: "controlsBottomMargin") as? CGFloat, 0)
        XCTAssertEqual(controller.value(forKey: "font") as? NSFont, NSFont.it_toolbelt())
        let cache = try sharedProcessCache()
        XCTAssertTrue(controller.value(forKey: "processInfoProvider") as AnyObject === cache)
        XCTAssertNotNil(controller.value(forKey: "willRefresh"))
    }

    func testTheJobTreeFillsTheTool() throws {
        let tool = try makeTool()
        let view = try XCTUnwrap(tool.subviews.first)
        XCTAssertEqual(view.frame, tool.bounds)
    }

    func testRelayoutMakesTheJobTreeFillTheToolAgain() throws {
        let tool = try makeTool()
        let view = try XCTUnwrap(tool.subviews.first)
        view.frame = NSRect(x: 5, y: 6, width: 7, height: 8)
        (tool as AnyObject).relayoutBySelector?()
        XCTAssertEqual(view.frame, tool.bounds)
    }

    func testResizingTheToolResizesTheJobTree() throws {
        let tool = try makeTool()
        let view = try XCTUnwrap(tool.subviews.first)
        view.frame = NSRect(x: 5, y: 6, width: 7, height: 8)
        let oldSize = tool.frame.size
        tool.setFrameSize(NSSize(width: 150, height: 250))
        tool.resizeSubviews(withOldSize: oldSize)
        XCTAssertEqual(view.frame, NSRect(x: 0, y: 0, width: 150, height: 250))
    }

    func testUpdateJobsWithoutAToolWrapperChangesNothing() throws {
        let tool = try makeTool()
        let controller = try tree(of: tool)
        (tool as AnyObject).updateJobsBySelector?()
        XCTAssertEqual(controller.value(forKey: "pid") as? Int32, 1)
        let cache = try sharedProcessCache()
        XCTAssertTrue(controller.value(forKey: "processInfoProvider") as AnyObject === cache)
    }

    func testUpdateJobsTakesThePidAndProviderFromTheToolbelt() throws {
        let hosted = try hostedTool()
        let controller = try tree(of: hosted.tool)
        let provider = ToolJobsFakeProvider()
        hosted.toolbeltDelegate.pid = 4242
        hosted.toolbeltDelegate.provider = provider
        (hosted.tool as AnyObject).updateJobsBySelector?()
        XCTAssertEqual(controller.value(forKey: "pid") as? Int32, 4242)
        XCTAssertTrue(controller.value(forKey: "processInfoProvider") as AnyObject === provider)
    }

    // A window with no current session has no provider to give, and the
    // tool passes that nil on to the job tree.
    func testUpdateJobsPassesOnANilProvider() throws {
        let hosted = try hostedTool()
        let controller = try tree(of: hosted.tool)
        hosted.toolbeltDelegate.pid = 0
        hosted.toolbeltDelegate.provider = nil
        (hosted.tool as AnyObject).updateJobsBySelector?()
        XCTAssertEqual(controller.value(forKey: "pid") as? Int32, 0)
        XCTAssertNil(controller.value(forKey: "processInfoProvider"))
    }

    func testUpdateJobsWithAWrapperButNoToolbeltDelegateChangesNothing() throws {
        let hosted = try hostedTool()
        let controller = try tree(of: hosted.tool)
        hosted.wrapperDelegate.delegate = nil
        (hosted.tool as AnyObject).updateJobsBySelector?()
        XCTAssertEqual(controller.value(forKey: "pid") as? Int32, 1)
        let cache = try sharedProcessCache()
        XCTAssertTrue(controller.value(forKey: "processInfoProvider") as AnyObject === cache)
    }

    func testEachPeriodicRefreshOfTheTreeAsksTheToolbeltAgain() throws {
        let hosted = try hostedTool()
        let controller = try tree(of: hosted.tool)
        let first = ToolJobsFakeProvider()
        let second = ToolJobsFakeProvider()
        hosted.toolbeltDelegate.pid = 4242
        hosted.toolbeltDelegate.provider = first
        (controller as AnyObject).periodicRefreshBySelector?()
        XCTAssertEqual(controller.value(forKey: "pid") as? Int32, 4242)
        XCTAssertTrue(controller.value(forKey: "processInfoProvider") as AnyObject === first)

        hosted.toolbeltDelegate.pid = 4243
        hosted.toolbeltDelegate.provider = second
        (controller as AnyObject).periodicRefreshBySelector?()
        XCTAssertEqual(controller.value(forKey: "pid") as? Int32, 4243)
        XCTAssertTrue(controller.value(forKey: "processInfoProvider") as AnyObject === second)
    }

    func testFixCursorAsksTheToolbeltUntilShutdown() throws {
        let hosted = try hostedTool()
        let tool = hosted.tool as AnyObject
        tool.fixCursorBySelector?()
        XCTAssertEqual(hosted.toolbeltDelegate.mouseCursorUpdates, 1)
        tool.fixCursorBySelector?()
        XCTAssertEqual(hosted.toolbeltDelegate.mouseCursorUpdates, 2)
        tool.shutdownBySelector?()
        tool.fixCursorBySelector?()
        XCTAssertEqual(hosted.toolbeltDelegate.mouseCursorUpdates, 2)
    }

    // This mirrors -[iTermToolbeltView classIsDynamic:], which cannot be
    // called here without a toolbelt view, whose initializer builds every
    // configured tool and writes user defaults. That method treats a tool
    // class as dynamic, made only with a URL and an identifier from the
    // dynamic tools registry, when its instances answer
    // -initWithFrame:URL:identifier:, unless +isDynamic returns NO. The Jobs
    // tool is built in and must be made with -initWithFrame:.
    func testTheToolbeltDoesNotTreatTheToolAsDynamic() throws {
        let cls = try unitClass()
        guard class_respondsToSelector(cls, NSSelectorFromString("initWithFrame:URL:identifier:")) else {
            return
        }
        let metaclass: AnyClass = try XCTUnwrap(object_getClass(cls))
        XCTAssertTrue(class_respondsToSelector(metaclass, NSSelectorFromString("isDynamic")))
        let isDynamic = (cls as AnyObject).isDynamicBySelector?()
        XCTAssertEqual(isDynamic, false)
    }

    // A tool outside any wrapper has no toolbelt to ask, so fixCursor finds
    // no delegate and leaves the tool as it was.
    func testFixCursorWithoutAToolWrapperDoesNothing() throws {
        let tool = try makeTool()
        let treeView = try XCTUnwrap(tool.subviews.first)
        let frame = treeView.frame
        XCTAssertNil(tool.toolWrapper())
        let sent: Void? = (tool as AnyObject).fixCursorBySelector?()
        XCTAssertNotNil(sent)
        XCTAssertEqual(tool.subviews, [treeView])
        XCTAssertEqual(treeView.frame, frame)
    }

    // The tool keeps no list of process infos, so the pasteboard item for
    // any row holds the pid 0.
    func testThePasteboardWriterForAnyRowHoldsZero() throws {
        let tool = try makeTool() as AnyObject
        for row in [0, 3] {
            let writer = try XCTUnwrap(tool.pasteboardWriterBySelector?(NSTableView(), row: row) as? NSPasteboardItem)
            XCTAssertEqual(writer.string(forType: NSPasteboard.PasteboardType(UTType.utf8PlainText.identifier)), "0")
            XCTAssertEqual(writer.types, [NSPasteboard.PasteboardType(UTType.utf8PlainText.identifier)])
        }
    }

    func testKillableStartsFalseAndCanBeSet() throws {
        let tool = try makeTool()
        XCTAssertEqual(tool.value(forKey: "killable") as? Bool, false)
        tool.setValue(true, forKey: "killable")
        XCTAssertEqual(tool.value(forKey: "killable") as? Bool, true)
    }
}
