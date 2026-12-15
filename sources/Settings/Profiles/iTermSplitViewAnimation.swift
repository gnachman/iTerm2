//
//  iTermSplitViewAnimation.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/2/20.
//

import AppKit

// Moves one divider of a split view from a start position to an end position
// over the animation's duration, and runs a completion block when the
// animation reaches its end. NSSplitView's animator does not animate divider
// positions; see https://stackoverflow.com/questions/6315091
@objc(iTermSplitViewAnimation)
class iTermSplitViewAnimation: NSAnimation {
    @objc var splitView: NSSplitView
    @objc var dividerIndex: Int
    @objc var startPosition: CGFloat
    @objc var endPosition: CGFloat
    @objc var completion: (() -> Void)?

    @objc(initWithSplitView:dividerAtIndex:from:to:duration:completion:)
    init(splitView: NSSplitView,
         dividerAt dividerIndex: Int,
         from startPosition: CGFloat,
         to endPosition: CGFloat,
         duration: TimeInterval,
         completion: (() -> Void)?) {
        self.splitView = splitView
        self.dividerIndex = dividerIndex
        self.startPosition = startPosition
        self.endPosition = endPosition
        self.completion = completion
        super.init(duration: duration, animationCurve: .easeInOut)
        animationBlockingMode = .nonblocking
        frameRate = 60
    }

    // Instances are made only by the initializer above and are never
    // archived.
    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) is not supported")
    }

    // NSAnimation sets the progress on each frame. The divider follows the
    // progress as set, before NSAnimation clamps it to the range 0 to 1, and
    // the completion block runs each time the progress is set to exactly 1.
    override var currentProgress: NSAnimation.Progress {
        get {
            super.currentProgress
        }
        set {
            // The split view is an AppKit view, which only the main thread may
            // change. The animation is nonblocking, so it runs on the run loop
            // of the thread that started it, which is the main thread.
            it_betaAssert(Thread.isMainThread, "-[iTermSplitViewAnimation setCurrentProgress:] runs on the main thread only")
            super.currentProgress = newValue
            let distance = endPosition - startPosition
            let newPosition = startPosition + distance * CGFloat(newValue)
            splitView.setPosition(newPosition, ofDividerAt: dividerIndex)
            if newValue == 1.0, let completion {
                completion()
            }
        }
    }
}
