//
//  iTermCapturedStack.swift
//  iTerm2
//

import Foundation

// A call stack recorded for a debugging aid that runs in beta builds on every dispatch. Recording keeps
// only return addresses, which takes microseconds. Looking up symbol names takes milliseconds, so that
// happens only when `description` is called, which is when an assertion fails.
@objc(iTermCapturedStack)
final class iTermCapturedStack: NSObject {
    private struct Frames {
        let label: String?
        let addresses: [UnsafeMutableRawPointer?]
        // How many of the recorder's own frames to leave out, after this class's frames.
        let skip: Int
    }

    // Deeper frames are left out. The interesting ones are near the top.
    private static let maxFrames = 128
    // Part of the mangled name of every method of this class, including the @objc thunks, and of nothing
    // else. A plain “iTermCapturedStack” would match other names, such as iTermCapturedStackTests.
    private static let mangledClassName = "18iTermCapturedStackC"

    // How many of the stacks that led here to keep. A chain of dispatches that never ends, such as a read
    // loop, would otherwise keep every stack it ever recorded.
    @objc static let maxAncestors = 8

    private let frames: Frames
    // The most recent first.
    private let ancestors: [Frames]

    // Records the caller's stack. `skip` is how many of the caller's own frames to leave out, for a helper
    // that records its caller's stack. `parent` is the stack that led to the caller, if any. `label` names
    // where it was recorded, such as a queue.
    @objc(initWithLabel:parent:skip:)
    init(label: String?, parent: iTermCapturedStack?, skip: Int) {
        var buffer = [UnsafeMutableRawPointer?](repeating: nil, count: Self.maxFrames)
        let count = Int(backtrace(&buffer, Int32(Self.maxFrames)))
        // Which frames are this initializer's depends on how it was compiled, so they're found by name
        // in `description` rather than counted here.
        frames = Frames(label: label, addresses: Array(buffer[0..<max(0, count)]), skip: max(0, skip))
        if let parent {
            ancestors = Array(([parent.frames] + parent.ancestors).prefix(Self.maxAncestors))
        } else {
            ancestors = []
        }
        super.init()
    }

    @objc var numberOfStacks: Int {
        return 1 + ancestors.count
    }

    // Each stack's label, if any, then a line per frame, like +[NSThread callStackSymbols]. Stacks are
    // separated by a blank line, the most recent first.
    override var description: String {
        return ([frames] + ancestors).map { frames in
            let lines = Self.symbolicate(frames.addresses)
                .drop { $0.contains(Self.mangledClassName) }
                .dropFirst(frames.skip)
            if let label = frames.label {
                return ([label] + Array(lines)).joined(separator: "\n")
            }
            return Array(lines).joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    private static func symbolicate(_ addresses: [UnsafeMutableRawPointer?]) -> [String] {
        if addresses.isEmpty {
            return []
        }
        var copy = addresses
        guard let symbols = backtrace_symbols(&copy, Int32(copy.count)) else {
            return copy.map { String(describing: $0) }
        }
        defer {
            free(symbols)
        }
        return (0..<copy.count).map { i in
            symbols[i].map { String(cString: $0) } ?? "?"
        }
    }
}
