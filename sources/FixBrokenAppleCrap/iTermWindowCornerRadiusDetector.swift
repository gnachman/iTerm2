//
//  iTermWindowCornerRadiusDetector.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 2/8/26.
//

import Foundation
import AppKit
import CoreGraphics

@objc(iTermWindowCornerRadiusDetector)
class iTermWindowCornerRadiusDetector: NSObject {

    // Track windows that are currently transitioning to/from fullscreen.
    // Detection is skipped during these transitions because the window is animating.
    private static var windowsTransitioningFullScreen = MutableAtomicObject(Set<Int>())

    // Private queue for corner radius detection
    private static let detectionQueue = DispatchQueue(label: "com.iterm2.cornerRadiusDetection",
                                                       qos: .userInitiated,
                                                       attributes: .concurrent)

    // In-flight detection tracking to merge redundant requests
    private struct WindowInfo {
        let windowID: CGWindowID
        let backingScaleFactor: CGFloat
        weak var window: NSWindow?
    }

    private struct InFlightDetection {
        var windows: [WindowInfo]
        var completions: [(CGFloat, Bool) -> Void]
        // How many attempts have failed since a window last joined.
        var failedAttempts = 0
    }

    private static var inFlightDetections = MutableAtomicObject([String: InFlightDetection]())

    // Attempts come 50, 100, 200, 400, 800 and 1600 ms apart. A radius needs
    // two attempts in a row, so a window that is at rest within 1.5 s is
    // measured: long enough to outlast a window server animation, during
    // which captures are rejected.
    private static let maxAttempts = 7

    @objc static func windowWillTransitionFullScreen(_ window: NSWindow) {
        RLog("windowWillTransitionFullScreen windowNumber=\(window.windowNumber)")
        windowsTransitioningFullScreen.mutate { set in
            var newSet = set
            newSet.insert(window.windowNumber)
            return newSet
        }
    }

    @objc static func windowDidTransitionFullScreen(_ window: NSWindow) {
        RLog("windowDidTransitionFullScreen windowNumber=\(window.windowNumber)")
        windowsTransitioningFullScreen.mutate { set in
            var newSet = set
            newSet.remove(window.windowNumber)
            return newSet
        }
    }

    @objc static func windowDidClose(_ window: NSWindow) {
        RLog("windowDidClose windowNumber=\(window.windowNumber)")
        windowsTransitioningFullScreen.mutate { set in
            var newSet = set
            newSet.remove(window.windowNumber)
            return newSet
        }
    }

    private static func isTransitioningFullScreen(_ window: NSWindow) -> Bool {
        let result = windowsTransitioningFullScreen.access { $0.contains(window.windowNumber) }
        DLog("isTransitioningFullScreen windowNumber=\(window.windowNumber) result=\(result)")
        return result
    }

    /// Best-effort window corner radius (in points) to use before screenshot
    /// detection has produced a value, or if detection fails outright. Once
    /// detection succeeds for a window configuration its measured value is cached
    /// and supersedes this. macOS 26 (Tahoe) uses noticeably rounder window
    /// corners than earlier releases, so a single hardcoded constant would leave
    /// the heavy window border arc clipped against the system mask there.
    @objc static var fallbackCornerRadius: CGFloat {
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 {
            return 16
        }
        return 12
    }

    @objc static func cachedCornerRadius(for window: NSWindow) -> NSNumber? {
        // Lion-style fullscreen windows always have square corners
        if window.styleMask.contains(.fullScreen) {
            DLog("cachedCornerRadius returning 0 for fullscreen window \(window.windowNumber)")
            return NSNumber(value: 0)
        }

        let key = cacheKey(for: window)
        guard let cache = iTermUserDefaults.windowCornerRadiusCache else {
            DLog("cachedCornerRadius no cache, returning nil for window \(window.windowNumber) key=\(key)")
            return nil
        }
        let result = cache[key]
        DLog("cachedCornerRadius window=\(window.windowNumber) key=\(key) result=\(result?.description ?? "nil")")
        return result
    }

    @objc static func detectCornerRadius(for window: NSWindow,
                                         completion: @escaping (CGFloat, Bool) -> Void) {
        DLog("detectCornerRadius called for window \(window.windowNumber) styleMask=\(window.styleMask.rawValue)")

        // Lion-style fullscreen windows always have square corners
        if window.styleMask.contains(.fullScreen) {
            DLog("detectCornerRadius returning 0 for fullscreen window \(window.windowNumber)")
            completion(0, true)
            return
        }

        // Don't detect during fullscreen transitions - the window is animating
        if isTransitioningFullScreen(window) {
            DLog("detectCornerRadius skipping - window \(window.windowNumber) is transitioning fullscreen")
            completion(0, false)
            return
        }

        guard let windowID = CGWindowID(exactly: window.windowNumber), windowID != 0 else {
            RLog("detectCornerRadius failed - invalid windowID for window \(window.windowNumber)")
            completion(0, false)
            return
        }

        // Capture window dimensions and cache key on main thread
        let backingScale = window.backingScaleFactor
        let cacheKeyValue = cacheKey(for: window)
        let windowInfo = WindowInfo(windowID: windowID, backingScaleFactor: backingScale, window: window)

        // Check if there's already an in-flight detection for this cache key
        var shouldStartDetection = false
        inFlightDetections.mutate { dict in
            var newDict = dict
            if var existing = newDict[cacheKeyValue] {
                // Add this window and completion to existing detection
                DLog("detectCornerRadius merging request for key \(cacheKeyValue)")
                existing.completions.append(completion)
                if !existing.windows.contains(where: { $0.windowID == windowID }) {
                    existing.windows.append(windowInfo)
                    // The new window may be animating; give it the full backoff.
                    existing.failedAttempts = 0
                }
                newDict[cacheKeyValue] = existing
                shouldStartDetection = false
            } else {
                // Create new in-flight detection
                RLog("detectCornerRadius starting new detection for key \(cacheKeyValue)")
                newDict[cacheKeyValue] = InFlightDetection(windows: [windowInfo], completions: [completion])
                shouldStartDetection = true
            }
            return newDict
        }

        if shouldStartDetection {
            attemptDetection(cacheKey: cacheKeyValue)
        }
    }

    // Must be called on the main thread. Each attempt goes through the windows
    // waiting under the key until it can measure one, so a window that cannot
    // be measured, such as one in the Stage Manager strip, does not hold up
    // one that can.
    //
    // A radius is used once two attempts in a row measure it for the same
    // window. A window that grows past its size and back as it opens has the
    // right size for a moment on the way, with a smaller corner.
    // `unconfirmed` holds what the attempt before this one measured.
    private static func attemptDetection(cacheKey cacheKeyValue: String,
                                          unconfirmed: [CGWindowID: CGFloat] = [:]) {
        var candidates: [(windowInfo: WindowInfo, expectedPixelSize: CGSize)] = []
        for windowInfo in inFlightDetections.access({ $0[cacheKeyValue]?.windows ?? [] }) {
            guard let window = windowInfo.window else {
                continue
            }
            // Read on every attempt so that a resize between retries is not
            // mistaken for a transformed capture.
            candidates.append((windowInfo,
                               CGSize(width: window.frame.width * windowInfo.backingScaleFactor,
                                      height: window.frame.height * windowInfo.backingScaleFactor)))
        }
        candidates.sort { unconfirmed[$0.windowInfo.windowID] != nil && unconfirmed[$1.windowInfo.windowID] == nil }
        guard !candidates.isEmpty else {
            DLog("detectCornerRadius no windows left for key \(cacheKeyValue)")
            finishDetection(forCacheKey: cacheKeyValue, radius: nil)
            return
        }

        detectionQueue.async {
            var measured: [CGWindowID: CGFloat] = [:]
            for candidate in candidates {
                let windowID = candidate.windowInfo.windowID
                guard let radius = detectRadius(windowID: windowID,
                                                 backingScaleFactor: candidate.windowInfo.backingScaleFactor,
                                                 expectedPixelSize: candidate.expectedPixelSize) else {
                    continue
                }
                measured[windowID] = radius
                if unconfirmed[windowID] == radius {
                    DispatchQueue.main.async {
                        RLog("detectCornerRadius completed for key \(cacheKeyValue) radius=\(radius)")
                        var cache = iTermUserDefaults.windowCornerRadiusCache ?? [:]
                        cache[cacheKeyValue] = NSNumber(value: radius)
                        iTermUserDefaults.windowCornerRadiusCache = cache
                        finishDetection(forCacheKey: cacheKeyValue, radius: radius)
                    }
                    return
                }
                break
            }

            DispatchQueue.main.async {
                var failedAttempts: Int? = nil
                inFlightDetections.mutate { dict in
                    var newDict = dict
                    newDict[cacheKeyValue]?.failedAttempts += 1
                    failedAttempts = newDict[cacheKeyValue]?.failedAttempts
                    return newDict
                }
                guard let failedAttempts, failedAttempts < maxAttempts else {
                    DLog("detectCornerRadius max retries for key \(cacheKeyValue)")
                    finishDetection(forCacheKey: cacheKeyValue, radius: nil)
                    return
                }

                // Retry with exponential backoff: 50ms, 100ms, 200ms, ...
                let delayMs = 50 * (1 << (failedAttempts - 1))
                DLog("detectCornerRadius attempt \(failedAttempts) gave no confirmed radius for key \(cacheKeyValue), retrying in \(delayMs)ms")
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delayMs)) {
                    attemptDetection(cacheKey: cacheKeyValue, unconfirmed: measured)
                }
            }
        }
    }

    private static func finishDetection(forCacheKey cacheKeyValue: String, radius: CGFloat?) {
        var completions: [(CGFloat, Bool) -> Void] = []
        inFlightDetections.mutate { dict in
            var newDict = dict
            completions = newDict[cacheKeyValue]?.completions ?? []
            newDict.removeValue(forKey: cacheKeyValue)
            return newDict
        }
        for completion in completions {
            completion(radius ?? 0, radius != nil)
        }
    }

    @objc static func cacheKey(for window: NSWindow) -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let mask = window.styleMask.rawValue
        let titleVis = window.titleVisibility == .hidden ? 0 : 1
        let scale = window.backingScaleFactor
        return "mask_\(mask)_tv_\(titleVis)_os_\(version.majorVersion)_\(version.minorVersion)_scale_\(scale)"
    }

    // MARK: - Private

    private static func detectRadius(windowID: CGWindowID,
                                     backingScaleFactor: CGFloat,
                                     expectedPixelSize: CGSize) -> CGFloat? {
        guard let image = captureWindow(windowID: windowID) else {
            RLog("detectRadius failed - captureWindow returned nil for windowID=\(windowID)")
            return nil
        }
        guard captureHasWindowSize(imageWidth: image.width,
                                   imageHeight: image.height,
                                   expectedPixelSize: expectedPixelSize) else {
            RLog("detectRadius failed - captured \(image.width)x\(image.height) but expected \(expectedPixelSize) for windowID=\(windowID)")
            return nil
        }

        DLog("detectRadius captured image \(image.width)x\(image.height) backingScale=\(backingScaleFactor) for windowID=\(windowID)")

        // Analyze top-left corner region
        let cornerSize = min(50, image.width, image.height)
        guard let context = createBitmapContext(width: cornerSize, height: cornerSize),
              let croppedImage = image.cropping(to: CGRect(x: 0, y: 0,
                                                           width: cornerSize,
                                                           height: cornerSize)) else {
            DLog("detectRadius failed - could not create context or crop image")
            saveImageToTmp(image, windowID: windowID, suffix: "full")
            return nil
        }

        context.draw(croppedImage, in: CGRect(x: 0, y: 0, width: cornerSize, height: cornerSize))

        guard let data = context.data else {
            DLog("detectRadius failed - context.data is nil")
            saveImageToTmp(image, windowID: windowID, suffix: "full")
            return nil
        }
        let count = cornerSize * cornerSize * 4
        let buffer = data.bindMemory(to: UInt8.self, capacity: count)
        let rgba = Array(UnsafeBufferPointer(start: buffer, count: count))

        guard let radius = cornerRadiusInPoints(premultipliedRGBA: rgba,
                                                cornerSize: cornerSize,
                                                backingScaleFactor: backingScaleFactor) else {
            DLog("detectRadius failed - not enough edge points for windowID=\(windowID)")
            saveImageToTmp(image, windowID: windowID, suffix: "full")
            return nil
        }
        RLog("detectRadius radius(pt)=\(radius) for windowID=\(windowID)")
        return radius
    }

    /// While the window server animates a window (Stage Manager moving it
    /// between the strip and the stage, for example) the capture shows the
    /// window as it is drawn at that moment, scaled, and its corner measures
    /// larger or smaller than the real one.
    static func captureHasWindowSize(imageWidth: Int,
                                     imageHeight: Int,
                                     expectedPixelSize: CGSize) -> Bool {
        // A frame whose size in pixels is not a whole number is captured
        // rounded, so the two can differ by up to a pixel.
        let tolerance = 1.0
        return (abs(CGFloat(imageWidth) - expectedPixelSize.width) <= tolerance &&
                abs(CGFloat(imageHeight) - expectedPixelSize.height) <= tolerance)
    }

    /// Measure the window corner radius (in points) from a premultiplied-RGBA
    /// crop whose origin (0, 0) is the window's top-left corner.
    ///
    /// The window's rounded mask is encoded in the alpha channel: pixels outside
    /// the rounded corner are fully transparent (alpha 0) and pixels inside carry
    /// the window's own opacity. That is true regardless of how transparent the
    /// window is, so we must not assume the interior is opaque. The old code used
    /// a fixed alpha threshold of 180, which never triggered on a low-opacity
    /// window (a 10% window's interior alpha is only ~25) and made detection fail
    /// there entirely. Instead, threshold each row relative to that row's peak
    /// alpha: the 50%-of-peak crossing is the antialiased mask boundary at any
    /// opacity. Returns nil if too few edge points are found to fit a circle, or
    /// if the mask boundary never meets the left edge of the crop: then the crop
    /// does not start at the window's corner (an animating window can be drawn
    /// inset from the capture's origin) or the corner is larger than the crop,
    /// and the fit would not be a measurement of the corner.
    static func cornerRadiusInPoints(premultipliedRGBA rgba: [UInt8],
                                     cornerSize: Int,
                                     backingScaleFactor: CGFloat) -> CGFloat? {
        guard cornerSize > 0,
              backingScaleFactor > 0,
              rgba.count >= cornerSize * cornerSize * 4 else {
            return nil
        }

        // A row whose peak alpha is below this is treated as fully outside the
        // window (nothing but transparent fringe) and skipped.
        let minimumPeakAlpha = 8
        var edgePoints: [(x: Double, y: Double)] = []
        var reachedStraightEdge = false

        for y in 0..<cornerSize {
            var peak = 0
            for x in 0..<cornerSize {
                let alpha = Int(rgba[(y * cornerSize + x) * 4 + 3])
                if alpha > peak {
                    peak = alpha
                }
            }
            guard peak >= minimumPeakAlpha else { continue }

            let threshold = max(1, peak / 2)
            for x in 0..<cornerSize {
                let alpha = Int(rgba[(y * cornerSize + x) * 4 + 3])
                if alpha >= threshold {
                    edgePoints.append((x: Double(x), y: Double(y)))
                    break
                }
            }
            // Stop when we reach x=0 - we've passed the curved portion.
            if let lastPoint = edgePoints.last, lastPoint.x == 0 {
                reachedStraightEdge = true
                break
            }
        }

        guard reachedStraightEdge, edgePoints.count >= 3 else {
            return nil
        }

        // Find the radius that minimizes geometric error by trying all integer radii.
        // For a circle tangent to both axes, center is at (r, r) and radius is r.
        let radiusPixels = findBestRadius(points: edgePoints, maxRadius: cornerSize)
        return CGFloat(radiusPixels) / backingScaleFactor
    }

    /// Calculate sum of squared geometric errors for a given radius.
    /// For a circle centered at (r, r), the error for each point is |distance - r|.
    private static func sumOfSquaredErrors(points: [(x: Double, y: Double)],
                                           radius: Double) -> Double {
        var sse = 0.0
        for point in points {
            let dx = point.x - radius
            let dy = point.y - radius
            let dist = sqrt(dx * dx + dy * dy)
            let error = dist - radius
            sse += error * error
        }
        return sse
    }

    /// Find the radius that minimizes geometric SSE.
    ///
    /// Coarse pass at integer pixels, then check the two adjacent half-pixels.
    /// The integer pass alone is quantized to 1 px (0.5 pt at 2x); checking
    /// ±0.5 picks up masks whose true radius sits on a half-integer.
    private static func findBestRadius(points: [(x: Double, y: Double)],
                                       maxRadius: Int) -> Double {
        var bestRadius = 1.0
        var bestSSE = Double.infinity

        for r in 1...maxRadius {
            let radius = Double(r)
            let sse = sumOfSquaredErrors(points: points, radius: radius)
            if sse < bestSSE {
                bestSSE = sse
                bestRadius = radius
            }
        }

        let coarseBest = bestRadius
        for candidate in [coarseBest - 0.5, coarseBest + 0.5] {
            if candidate < 0.5 || candidate > Double(maxRadius) { continue }
            let sse = sumOfSquaredErrors(points: points, radius: candidate)
            if sse < bestSSE {
                bestSSE = sse
                bestRadius = candidate
            }
        }

        return bestRadius
    }

    // Separate function to isolate the deprecation warning
    @available(macOS, deprecated: 14.0, message: "Use ScreenCaptureKit instead")
    private static func captureWindow(windowID: CGWindowID) -> CGImage? {
        return CGWindowListCreateImage(
            .null,
            .optionIncludingWindow,
            windowID,
            [.boundsIgnoreFraming]
        )
    }

    private static func createBitmapContext(width: Int, height: Int) -> CGContext? {
        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    private static func saveImageToTmp(_ image: CGImage, windowID: CGWindowID, suffix: String) {
//    let url = URL(fileURLWithPath: "/tmp/corner_debug_\(windowID)_\(suffix).png")
//    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, kUTTypePNG, 1, nil) else {
//        DLog("failed to create image destination for \(url.path)")
//        return
//    }
//    CGImageDestinationAddImage(dest, image, nil)
//    if CGImageDestinationFinalize(dest) {
//        DLog("saved debug image to \(url.path)")
//    } else {
//        DLog("failed to save debug image to \(url.path)")
//    }
    }

    private static func saveCroppedImageToTmp(_ image: CGImage, windowID: CGWindowID) {
//      saveImageToTmp(image, windowID: windowID, suffix: "cropped")
    }
}
