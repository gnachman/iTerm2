//
//  SettingsOpenPerformanceTests.swift
//  ModernTests
//
//  Baseline for how long the Settings window takes to load. Loading the nib
//  runs every pane's awakeFromNib, which is what the Settings rewrite
//  (docs/settings-rewrite.md) aims to make lazy. This only reports numbers; it
//  sets no baseline, so it can't fail on a slow machine. It's opt-in because
//  each iteration loads the whole 11,000-line PreferencePanel.xib:
//
//    TEST_RUNNER_ITERM2_SETTINGS_PERF=1 tools/run_tests.expect \
//        ModernTests/SettingsOpenPerformanceTests
//
//  ModernTests run under ASan, which inflates the numbers. For realistic
//  numbers, add these tests to ModernTests/Benchmark.xctestplan (no
//  diagnostics) and run xcodebuild with -testPlan Benchmark.
//

import XCTest
@testable import iTerm2SharedARC

final class SettingsOpenPerformanceTests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ITERM2_SETTINGS_PERF"] == "1",
                          "Set TEST_RUNNER_ITERM2_SETTINGS_PERF=1 to measure Settings window loading")
    }

    func testLoadWindow() {
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        options.invocationOptions = [.manuallyStart, .manuallyStop]
        measure(metrics: [XCTClockMetric()], options: options) {
            let tracker = SettingsPanelTracker()
            autoreleasepool {
                // A fresh panel each time, so every iteration loads the nib.
                let panel = PreferencePanel(profileModel: ProfileModel.sharedInstance(),
                                            editCurrentSessionMode: false)
                startMeasuring()
                // Accessing the window loads the nib: this is the measured work.
                _ = panel.window
                stopMeasuring()
                tracker.track(panel)
                panel.close()
            }
            // Free this panel's objects before the next iteration. Otherwise their controls
            // still observe the did-load notification and slow down the next load.
            XCTAssertEqual(tracker.survivorsAfterDeferredReleases(), [])
        }
    }
}

// Guards the measurement above: anything that outlives a closed panel keeps
// observing global notifications and slows every later load. Opt-in like the
// measurement, because each test loads the whole nib.
final class SettingsPanelLifetimeTests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ITERM2_SETTINGS_PERF"] == "1",
                          "Set TEST_RUNNER_ITERM2_SETTINGS_PERF=1 to check Settings panel lifetimes")
    }

    func testClosedPanelAndItsViewControllersAndControlsAreDeallocated() {
        let tracker = SettingsPanelTracker()
        autoreleasepool {
            let panel = PreferencePanel(profileModel: ProfileModel.sharedInstance(),
                                        editCurrentSessionMode: false)
            _ = panel.window
            tracker.track(panel)
            panel.close()
        }
        XCTAssertGreaterThan(tracker.viewControllerCount, 0, "Expected to track view controllers")
        XCTAssertGreaterThan(tracker.controlCount, 0, "Expected to track controls")
        XCTAssertEqual(tracker.survivorsAfterDeferredReleases(), [],
                       "Objects from a closed Settings panel are still alive")
    }
}

/// Weakly tracks a panel, its pane view controllers, and one control per view controller.
private final class SettingsPanelTracker {
    private let weakObjects = NSPointerArray.weakObjects()
    private(set) var viewControllerCount = 0
    private(set) var controlCount = 0

    func track(_ panel: PreferencePanel) {
        add(panel)
        guard let contentView = panel.window?.contentView else {
            return
        }
        for viewController in SettingsPanes.viewControllers(under: contentView) {
            add(viewController)
            viewControllerCount += 1
            if let control = viewController.keyMap.keyEnumerator().nextObject() as? NSView {
                add(control)
                controlCount += 1
            }
        }
    }

    /// Closing a panel doesn't free its view controllers right away: they go away once the
    /// run loop turns. Returns the class names of anything still alive after turning it.
    /// Each turn only handles work that is already ready, so if this starts failing,
    /// something now holds these objects longer (a real regression), not a slow machine.
    func survivorsAfterDeferredReleases() -> [String] {
        SettingsPanes.turnRunLoop(until: { survivors.isEmpty })
        return survivors
    }

    private var survivors: [String] {
        // Reading a weak pointer autoreleases the object. Without this pool, checking would
        // keep every survivor alive until the test ends.
        autoreleasepool {
            (0..<weakObjects.count).compactMap { weakObjects.pointer(at: $0) }.map {
                String(describing: type(of: Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue()))
            }
        }
    }

    private func add(_ object: AnyObject) {
        weakObjects.addPointer(Unmanaged.passUnretained(object).toOpaque())
    }
}
