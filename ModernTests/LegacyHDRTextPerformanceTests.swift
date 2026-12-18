//
//  LegacyHDRTextPerformanceTests.swift
//  ModernTests
//
//  How long the legacy renderer takes to draw a full 200 by 60 screen at Retina scale with HDR
//  text off and on at several brightnesses, for several kinds of content. At high brightness the
//  boost is drawn in up to three passes, and this measures what those passes cost. It also counts
//  the boost calls, the passes they draw and the transparency layers those passes use in one
//  frame. The numbers are printed, not checked.
//

import XCTest
import AppKit
@testable import iTerm2SharedARC

final class LegacyHDRTextPerformanceTests: LegacyCursorDrawingTestCase {
    override class var rows: Int32 { 60 }
    private static let benchmarkColumns: Int32 = 200
    private static let scale = 2
    private static let warmUpFrames = 3
    private static let timedFrames = 25
    // nil is HDR text off.
    private static let brightnesses: [CGFloat?] = [nil, 3, 4.95, 8, 16]

    // Runs only when ITERM_HDR_TEXT_BENCHMARK is set (TEST_RUNNER_ITERM_HDR_TEXT_BENCHMARK=1 for
    // tools/run_tests.expect), because it takes a minute and checks nothing.
    override func setUpWithError() throws {
        try super.setUpWithError()
        guard ProcessInfo.processInfo.environment["ITERM_HDR_TEXT_BENCHMARK"] != nil else {
            throw XCTSkip("Set ITERM_HDR_TEXT_BENCHMARK to measure HDR text in the legacy renderer")
        }
    }

    // MARK: - Counting

    // Counts calls of the HDR text boost and the passes they draw. The method has the selector of
    // iTermTextDrawingHelper's private boost method, so the Objective-C runtime calls it instead;
    // it counts and then calls the superclass's implementation with a draw block that counts
    // passes.
    final class CountingHelper: FadingHelper {
        var boostCalls = 0
        var passes = 0
        var layers = 0

        typealias Draw = @convention(block) (CGColor?) -> Void
        typealias Boost = @convention(c) (AnyObject, Selector, CGColor?, CGContext?, CGRect, Draw) -> Void
        private static let boostSelector = NSSelectorFromString("drawHDRTextBoostForColor:inContext:groupBounds:draw:")

        @objc(drawHDRTextBoostForColor:inContext:groupBounds:draw:)
        func countingBoost(_ color: CGColor?, inContext ctx: CGContext?, groupBounds: CGRect, draw: @escaping Draw) {
            boostCalls += 1
            let grouped = !groupBounds.isNull
            let counting: Draw = { [unowned self] boostColor in
                self.passes += 1
                if grouped {
                    self.layers += 1
                }
                draw(boostColor)
            }
            let implementation = class_getMethodImplementation(iTermTextDrawingHelper.self, Self.boostSelector)
            let boost = unsafeBitCast(implementation, to: Boost.self)
            boost(self, Self.boostSelector, color, ctx, groupBounds, counting)
        }
    }

    private var counting = false

    override func makeHelper() -> iTermTextDrawingHelper {
        return counting ? CountingHelper() : FadingHelper()
    }

    // MARK: - Content

    private struct Content {
        var name: String
        var rows: [String]
        var boldAllowed = false
        var font: NSFont?
    }

    private static func repeated(_ unit: String, toWidth width: Int, unitWidth: Int) -> String {
        return String(repeating: unit, count: width / unitWidth)
    }

    private static func contents() -> [Content] {
        let width = Int(benchmarkColumns)
        let rows = Int(Self.rows)
        let ascii = repeated("abcdefghij", toWidth: width, unitWidth: 10)
        let colors = ["255;128;0", "128;255;128", "128;192;255", "255;255;128", "255;128;255", "192;192;192"]
        // Changes color every four cells, like syntax-highlighted code.
        let colored = (0..<(width / 4)).map { i in
            "\u{1B}[38;2;\(colors[i % colors.count])m" + "abcd"
        }.joined() + "\u{1B}[m"
        // Box-drawing characters from U+2500 to U+257F, all different along a row.
        let boxGrid = (0..<width).map { i in
            String(Character(Unicode.Scalar(0x2500 + UInt32(i % 0x80))!))
        }.joined()
        // A tmux-like layout: horizontal borders every ten rows, vertical ones every 40 columns.
        let tmux: [String] = (0..<rows).map { row in
            if row % 10 == 0 {
                return (0..<width).map { $0 % 40 == 0 ? "\u{253C}" : "\u{2500}" }.joined()
            }
            return (0..<width).map { $0 % 40 == 0 ? "\u{2502}" : "a" }.joined()
        }
        let cjk = repeated("\u{6F22}\u{5B57}", toWidth: width, unitWidth: 4)
        let accented = repeated("\u{E9}\u{E8}\u{EA}\u{EB}\u{E0}\u{E2}\u{F4}\u{FB}\u{E7}\u{EF}", toWidth: width, unitWidth: 10)
        let full: (String, Int) -> [String] = { Array(repeating: $0, count: $1) }
        return [
            Content(name: "ascii", rows: full(ascii, rows)),
            Content(name: "bold", rows: full("\u{1B}[1m" + ascii, rows), boldAllowed: true),
            Content(name: "fakeBold(Monaco)", rows: full("\u{1B}[1m" + ascii, rows), boldAllowed: true,
                    font: NSFont(name: "Monaco", size: 12)),
            Content(name: "colored4", rows: full(colored, rows)),
            Content(name: "boxGrid", rows: full(boxGrid, rows)),
            Content(name: "tmux", rows: tmux),
            Content(name: "fullBlock", rows: full(repeated("\u{2588}", toWidth: width, unitWidth: 1), rows)),
            Content(name: "underline", rows: full("\u{1B}[4m" + ascii, rows)),
            Content(name: "curlyUnderline", rows: full("\u{1B}[4:3m" + ascii, rows)),
            Content(name: "cjk", rows: full(cjk, rows)),
            Content(name: "accented", rows: full(accented, rows)),
        ]
    }

    private func makeScreen(_ content: Content) -> VT100Screen {
        let screen = makeScreen(columns: Self.benchmarkColumns)
        var input = ""
        for (i, row) in content.rows.enumerated() {
            input += goto(i + 1, 1) + row + "\u{1B}[m"
        }
        feed(screen, input)
        return screen
    }

    // MARK: - Drawing

    private func options(_ content: Content, brightness: CGFloat?) -> Options {
        var options = Options(cursorVisible: false, columns: Self.benchmarkColumns)
        options.scale = Self.scale
        options.boldAllowed = content.boldAllowed
        options.font = content.font
        options.trueColorText = true
        if let brightness {
            options.hdrText = true
            options.hdrTextBrightness = brightness
        }
        return options
    }

    // A floating-point bitmap in plain sRGB at Retina scale, which clamps set colors as a view's
    // drawRect: context does and keeps sums above 1.0.
    private func makeContext(_ prepared: Prepared) -> CGContext {
        let width = prepared.width * Self.scale
        let height = prepared.height * Self.scale
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let context = CGContext(data: nil,
                                width: width,
                                height: height,
                                bitsPerComponent: 32,
                                bytesPerRow: width * 16,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: bitmapInfo)!
        context.scaleBy(x: CGFloat(Self.scale), y: CGFloat(Self.scale))
        return context
    }

    // Draws one frame and returns how long it took in milliseconds.
    private func drawFrame(_ prepared: Prepared, _ context: CGContext) -> Double {
        context.saveGState()
        context.setBlendMode(.copy)
        context.setFillColor(CGColor(gray: 0, alpha: 0))
        context.fill(CGRect(x: 0, y: 0, width: prepared.width, height: prepared.height))
        context.restoreGState()
        let graphicsContext = NSGraphicsContext(cgContext: context, flipped: false)
        let start = DispatchTime.now().uptimeNanoseconds
        draw(prepared, in: graphicsContext, virtualOffset: 0)
        let end = DispatchTime.now().uptimeNanoseconds
        return Double(end - start) / 1e6
    }

    private struct Timing {
        var cold: Double
        var median: Double
        var low: Double
        var high: Double
    }

    private func time(_ screen: VT100Screen, _ options: Options) -> Timing {
        let prepared = prepare(screen, cursor: .block, images: false, options: options)
        let context = makeContext(prepared)
        let cold = drawFrame(prepared, context)
        for _ in 0..<Self.warmUpFrames {
            _ = drawFrame(prepared, context)
        }
        let times = (0..<Self.timedFrames).map { _ in drawFrame(prepared, context) }.sorted()
        return Timing(cold: cold,
                      median: times[times.count / 2],
                      low: times[times.count / 10],
                      high: times[times.count * 9 / 10])
    }

    private func count(_ screen: VT100Screen, _ options: Options) -> (calls: Int, passes: Int, layers: Int) {
        counting = true
        defer { counting = false }
        let prepared = prepare(screen, cursor: .block, images: false, options: options)
        let helper = prepared.helper as! CountingHelper
        let context = makeContext(prepared)
        _ = drawFrame(prepared, context)
        return (helper.boostCalls, helper.passes, helper.layers)
    }

    private static func format(_ value: Double) -> String {
        return String(format: "%.2f", value)
    }

    func testFrameTimes() {
        print("HDRPERF content brightness cold_ms median_ms p10_ms p90_ms x_off x_b3 boost_calls passes layers")
        for content in Self.contents() {
            let screen = makeScreen(content)
            var off: Double?
            var atThree: Double?
            for brightness in Self.brightnesses {
                let options = options(content, brightness: brightness)
                let timing = time(screen, options)
                let counts = count(screen, options)
                if brightness == nil {
                    off = timing.median
                }
                if brightness == 3 {
                    atThree = timing.median
                }
                let ratioToOff = off.map { Self.format(timing.median / $0) } ?? "-"
                let ratioToThree = atThree.map { Self.format(timing.median / $0) } ?? "-"
                let label = brightness.map { "\($0)" } ?? "off"
                print("HDRPERF \(content.name) \(label) \(Self.format(timing.cold)) \(Self.format(timing.median)) "
                      + "\(Self.format(timing.low)) \(Self.format(timing.high)) \(ratioToOff) \(ratioToThree) "
                      + "\(counts.calls) \(counts.passes) \(counts.layers)")
            }
        }
    }
}
