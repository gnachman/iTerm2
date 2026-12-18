//
//  KittyAnimation.swift
//  iTerm2SharedARC
//
//  The frames of an animated kitty graphics image and the state of its animation, as kitty keeps
//  them in its graphics.c (the Frame and Image structs and the code under “Animation”). A frame
//  is either a whole image or a rectangle composed over a background: a color, or another frame.
//  Every frame's pixels are kept here as RGBA, four bytes a pixel, unpremultiplied. kitty keeps a
//  frame with no alpha channel (f=24) in three bytes a pixel and treats it as opaque; here such a
//  frame has an alpha of 255 and is marked opaque, and composing onto an opaque frame keeps its
//  alpha at 255, so the results are the same.
//
//  Used only on the mutation queue, or on the main thread while the threads are joined.
//

import CoreGraphics
import Foundation

final class KittyAnimation {
    // kitty's gap, in milliseconds, for a frame whose z key is absent or 0.
    static let defaultGap: UInt32 = 40

    // The bytes a frame takes besides its pixels, which count against the budget with them.
    static let frameOverhead = MemoryLayout<Frame>.stride

    // kitty gives up composing a frame on a chain of base frames longer than this.
    private static let maximumChainLength = 32

    struct Frame {
        // Unique within the image. The root frame's id is 1 until it is deleted.
        var id: UInt32
        // width * height * 4 bytes of RGBA.
        var pixels: Data
        // The rectangle the pixels cover, in the image's pixels from its top left.
        var x: Int
        var y: Int
        var width: Int
        var height: Int
        // Milliseconds to show this frame before the next. 0 makes it a gapless frame, which is
        // skipped when the animation runs.
        var gap: UInt32
        // The id of the frame this one is composed over, or 0 for a frame composed over its
        // background color.
        var baseFrameId: UInt32
        // The background color as 0xRRGGBBAA, used when there is no base frame and the frame does
        // not cover the whole image.
        var backgroundColor: UInt32
        // Whether the pixels are alpha blended over what is beneath them rather than replacing it.
        var alphaBlends: Bool
        // Whether the frame has no alpha channel (f=24). Every alpha byte is then 255.
        var isOpaque: Bool

        // The bytes the frame counts for: its pixels and the frame itself.
        var byteCount: Int {
            return pixels.count + KittyAnimation.frameOverhead
        }
    }

    // Pixels for the whole image, composed from a frame and the frames beneath it.
    struct Canvas {
        var pixels: Data
        var isOpaque: Bool
    }

    enum State {
        case stopped
        // Running, but at the last frame it waits for more frames instead of looping.
        case loading
        case running
    }

    // The image's size in pixels.
    let width: Int
    let height: Int
    // The color space the pixels are in.
    let colorSpace: CGColorSpace

    // frames[0] is the root frame, frame number 1. Frame number n is frames[n - 1].
    private(set) var frames: [Frame]
    // An index into frames.
    private(set) var currentFrameIndex = 0
    private var frameIdCounter: UInt32 = 1
    // The sum of the frames' gaps, in milliseconds.
    private(set) var duration: UInt64 = 0
    private(set) var state = State.stopped
    // The number of times to play the frames, or 0 to loop forever.
    private(set) var maximumLoops: UInt32 = 0
    private(set) var currentLoop: UInt32 = 0
    // When the current frame was first shown, in seconds on the clock the caller uses.
    private(set) var currentFrameShownAt: TimeInterval = 0
    // Whether a placement of the image was visible the last time this was checked. Like kitty,
    // only an image that is drawn moves on to its next frame.
    var isDrawn = false

    var frameCount: Int {
        return frames.count
    }

    // The bytes the frames count for (see Frame.byteCount). Kept up to date as frames change, so
    // that checking the budget does not visit every frame.
    private(set) var byteCount = 0

    // The bytes a whole frame counts for.
    private var wholeFrameByteCount: Int {
        return width * height * 4 + Self.frameOverhead
    }

    // Whether the frames can take `growth` more bytes and stay within `byteLimit`.
    private func fits(_ growth: Int, within byteLimit: Int) -> Bool {
        return growth <= 0 || byteCount + growth <= byteLimit
    }

    // The next frame id. kitty's counter wraps, and 0 means no frame.
    private func nextFrameId() -> UInt32 {
        frameIdCounter &+= 1
        if frameIdCounter == 0 {
            frameIdCounter = 1
        }
        return frameIdCounter
    }

    // `rootPixels` is width * height * 4 bytes of RGBA.
    init(rootPixels: Data, width: Int, height: Int, isOpaque: Bool, colorSpace: CGColorSpace) {
        self.width = width
        self.height = height
        self.colorSpace = colorSpace
        frames = [Frame(id: 1,
                        pixels: rootPixels,
                        x: 0,
                        y: 0,
                        width: width,
                        height: height,
                        gap: 0,
                        baseFrameId: 0,
                        backgroundColor: 0,
                        alphaBlends: false,
                        isOpaque: isOpaque)]
        byteCount = frames[0].byteCount
    }

    // MARK: - Frames

    // The frame number that a frame load (a=f) with r=`r` goes to, as kitty picks it: r when it
    // names a frame that exists, and otherwise, r=0 included, a new frame after the last.
    func resolvedFrameNumber(_ r: UInt32) -> UInt32 {
        return Self.resolvedFrameNumber(r, frameCount: frameCount)
    }

    static func resolvedFrameNumber(_ r: UInt32, frameCount: Int) -> UInt32 {
        let newFrameNumber = UInt32(clamping: frameCount + 1)
        return r == 0 || r > newFrameNumber ? newFrameNumber : r
    }

    private func frameIndex(forNumber number: UInt32) -> Int? {
        guard number >= 1, Int(number) <= frames.count else {
            return nil
        }
        return Int(number) - 1
    }

    // Frames get increasing ids as they are added and keep their order, so the ids are sorted
    // and a binary search finds one, unless the counter has wrapped.
    private func frameIndex(forId id: UInt32) -> Int? {
        var low = 0
        var high = frames.count
        while low < high {
            let middle = (low + high) / 2
            if frames[middle].id < id {
                low = middle + 1
            } else {
                high = middle
            }
        }
        if low < frames.count && frames[low].id == id {
            return low
        }
        return frames.firstIndex { $0.id == id }
    }

    // The pixels of a frame load, after its data was read and decoded.
    struct TransmittedFrame {
        var pixels: Data
        var width: Int
        var height: Int
        var isOpaque: Bool
    }

    // The keys of a frame load (a=f) that say where its pixels go and how.
    struct FrameKeys {
        var x: UInt32
        var y: UInt32
        // z: a gap in milliseconds when positive, a gapless frame when negative, and the default
        // gap (for a new frame) or no change (for an existing frame) when 0.
        var gap: Int32
        // X: 1 replaces what is beneath, anything else alpha blends.
        var blendMode: UInt32
        // Y: the background color as 0xRRGGBBAA.
        var backgroundColor: UInt32
        // c: the 1-based number of the frame a new frame is composed over, or 0 for none.
        var baseFrameNumber: UInt32
    }

    // What a change to the frames did, for the caller to update what is shown and saved.
    struct Change {
        // The current frame's pixels may have changed.
        var currentFrameChanged = false
        // The root frame's pixels may have changed.
        var rootFrameChanged = false
    }

    enum LoadResult {
        case loaded(Change)
        case failed(String)
    }

    // Loads a frame as kitty's handle_animation_frame_load_command does once the data is read.
    // `frameNumber` is resolved (see resolvedFrameNumber(_:)). The caller has checked that the
    // transmitted pixels are no larger than the image. The frames may hold at most `byteLimit`
    // bytes afterward.
    func load(_ transmitted: TransmittedFrame,
              frameNumber: UInt32,
              keys: FrameKeys,
              byteLimit: Int = .max,
              now: TimeInterval) -> LoadResult {
        let gap: UInt32 = keys.gap > 0 ? UInt32(keys.gap) : (keys.gap < 0 ? 0 : Self.defaultGap)
        var frame = Frame(id: 0,
                          pixels: transmitted.pixels,
                          x: Int(keys.x),
                          y: Int(keys.y),
                          width: transmitted.width,
                          height: transmitted.height,
                          gap: gap,
                          baseFrameId: 0,
                          backgroundColor: keys.backgroundColor,
                          alphaBlends: keys.blendMode != 1 && !transmitted.isOpaque,
                          isOpaque: transmitted.isOpaque)
        if Int(frameNumber) == frames.count + 1 {
            if !fits(transmitted.pixels.count + Self.frameOverhead, within: byteLimit) {
                // The frames count against the budget the images share, so an image whose frames
                // alone would take more than all of it can get no more.
                return .failed("ENOSPC:Cache size exceeded cannot add new frames")
            }
            frame.id = nextFrameId()
            if keys.baseFrameNumber != 0 {
                guard let baseIndex = frameIndex(forNumber: keys.baseFrameNumber) else {
                    return .failed("EINVAL:No frame with number: \(keys.baseFrameNumber) found")
                }
                let base = frames[baseIndex]
                if base.baseFrameId != 0 && referenceChainIsTooLong(from: base) {
                    // As in kitty, a frame that would take a long chain of frames to draw is
                    // made into a whole frame now.
                    guard var canvas = self.canvas(ofFrameAt: baseIndex) else {
                        return .failed("EINVAL:Failed to get data from frame referenced by frame: \(frameNumber)")
                    }
                    guard fits(wholeFrameByteCount, within: byteLimit) else {
                        return .failed("ENOSPC:Cache size exceeded cannot add new frames")
                    }
                    Self.compose(over: frame, onto: &canvas, width: width, height: height)
                    frame.pixels = canvas.pixels
                    frame.isOpaque = canvas.isOpaque
                    frame.x = 0
                    frame.y = 0
                    frame.width = width
                    frame.height = height
                } else {
                    frame.baseFrameId = base.id
                }
            }
            frames.append(frame)
            byteCount += frame.byteCount
            duration += UInt64(frame.gap)
            return .loaded(Change())
        }
        guard let index = frameIndex(forNumber: frameNumber) else {
            return .failed("EINVAL:No frame with number: \(frameNumber) found")
        }
        if keys.gap != 0 {
            changeGap(ofFrameAt: index, to: Int64(frame.gap))
        }
        guard var canvas = self.canvas(ofFrameAt: index) else {
            return .failed("EINVAL:No data associated with frame number: \(frameNumber)")
        }
        guard fits(wholeFrameByteCount - frames[index].byteCount, within: byteLimit) else {
            return .failed("ENOSPC:Failed to cache data for image frame")
        }
        Self.compose(over: frame, onto: &canvas, width: width, height: height)
        makeWhole(frameAt: index, canvas: canvas)
        var change = Change()
        change.rootFrameChanged = index == 0
        if index == currentFrameIndex {
            change.currentFrameChanged = true
            currentFrameShownAt = now
        }
        return .loaded(change)
    }

    // Replaces a frame's pixels with a whole canvas, so it no longer depends on other frames.
    private func makeWhole(frameAt index: Int, canvas: Canvas) {
        byteCount += canvas.pixels.count - frames[index].pixels.count
        frames[index].pixels = canvas.pixels
        frames[index].isOpaque = canvas.isOpaque
        frames[index].alphaBlends = false
        frames[index].baseFrameId = 0
        frames[index].backgroundColor = 0
        frames[index].x = 0
        frames[index].y = 0
        frames[index].width = width
        frames[index].height = height
    }

    // kitty's reference_chain_too_large: following the frame's base frames would compose five or
    // more frames, or more than twice the image's area.
    private func referenceChainIsTooLong(from start: Frame) -> Bool {
        let limit = width * height * 2
        var frame = start
        var drawnArea = frame.width * frame.height
        var count = 1
        while drawnArea < limit && count < 5 {
            guard frame.baseFrameId != 0, let index = frameIndex(forId: frame.baseFrameId) else {
                break
            }
            frame = frames[index]
            drawnArea += frame.width * frame.height
            count += 1
        }
        return count >= 5 || drawnArea >= limit
    }

    private func changeGap(ofFrameAt index: Int, to gap: Int64) {
        let previous = UInt64(frames[index].gap)
        let newGap = UInt32(clamping: max(0, gap))
        frames[index].gap = newGap
        duration = previous < duration ? duration - previous : 0
        duration += UInt64(newGap)
    }

    enum DeleteResult {
        // The image has only its root frame. kitty frees the image for d=F.
        case onlyRootFrame
        // The frames composed over the frame could not be made whole, or would not fit in
        // `byteLimit` once whole, so nothing was deleted.
        case refused
        case deleted(Change)
    }

    // Deletes a frame as kitty's handle_delete_frame_command does. `r` is the delete command's r
    // key: the frame number, with 0 meaning the root frame and a number past the last frame
    // meaning the last frame. The frames composed over the deleted frame are made whole first, as
    // kitty's promote_dependents_to_keyframes does, so they still draw; the frames may hold at
    // most `byteLimit` bytes afterward.
    func deleteFrame(_ r: UInt32, byteLimit: Int = .max, now: TimeInterval) -> DeleteResult {
        let extraFrameCount = frames.count - 1
        guard extraFrameCount > 0 else {
            return .onlyRootFrame
        }
        let frameNumber = max(1, min(UInt32(clamping: extraFrameCount + 1), r))
        let index = Int(frameNumber) - 1
        let victimId = frames[index].id
        let dependents = frames.indices.filter { frames[$0].baseFrameId == victimId }
        let growth = dependents.reduce(0) { $0 + wholeFrameByteCount - frames[$1].byteCount } - frames[index].byteCount
        guard fits(growth, within: byteLimit) else {
            return .refused
        }
        let canvases = dependents.map { canvas(ofFrameAt: $0) }
        guard !canvases.contains(where: { $0 == nil }) else {
            return .refused
        }
        for (dependent, canvas) in zip(dependents, canvases) {
            makeWhole(frameAt: dependent, canvas: canvas!)
        }
        var change = Change()
        change.rootFrameChanged = index == 0
        let removedGap = UInt64(frames[index].gap)
        byteCount -= frames.remove(at: index).byteCount
        duration = removedGap < duration ? duration - removedGap : 0
        // As in kitty 0.51.1, the current index stays where it is unless it is past the last
        // frame or after the deleted frame, which moves it back with the frames after the deleted
        // one. Only when another frame takes the current one's place is it shown anew; a frame
        // made whole above draws as it did.
        if currentFrameIndex > frames.count - 1 || currentFrameIndex == index {
            currentFrameIndex = min(currentFrameIndex, frames.count - 1)
            change.currentFrameChanged = true
            currentFrameShownAt = now
        } else if currentFrameIndex > index {
            currentFrameIndex -= 1
        }
        return .deleted(change)
    }

    // The keys of an animation control command (a=a).
    struct ControlKeys {
        // s: 1 stops, 2 runs while waiting for more frames at the end, 3 runs, others leave it.
        var state: UInt32
        // r and z: the frame whose gap z sets, when both are nonzero.
        var frameNumber: UInt32
        var gap: Int32
        // c: the frame to make current.
        var currentFrameNumber: UInt32
        // v: the number of loops plus one, or 0 to leave it as it is. 1 loops forever.
        var loops: UInt32
    }

    // One animation control command with the same effect, on an image with only its root frame,
    // as `earlier` followed by `later`: the last state, loop count and root frame gap given.
    // Making a frame current has no effect on such an image. Lets the caller keep what the
    // commands set without making an animation, and so a copy of the image's pixels.
    static func combined(_ earlier: ControlKeys?, _ later: ControlKeys) -> ControlKeys {
        let setsState = (1...3).contains(later.state)
        let setsRootGap = later.frameNumber == 1 && later.gap != 0
        return ControlKeys(state: setsState ? later.state : earlier?.state ?? 0,
                           frameNumber: setsRootGap ? 1 : earlier?.frameNumber ?? 0,
                           gap: setsRootGap ? later.gap : earlier?.gap ?? 0,
                           currentFrameNumber: 0,
                           loops: later.loops != 0 ? later.loops : earlier?.loops ?? 0)
    }

    // Whether the animation is in a state that runs and has frames to run through.
    var runs: Bool {
        return state != .stopped && frames.count > 1
    }

    // Carries out an animation control command as kitty's handle_animation_control_command does.
    func control(_ keys: ControlKeys, now: TimeInterval) -> Change {
        var change = Change()
        if keys.frameNumber != 0, keys.gap != 0, let index = frameIndex(forNumber: keys.frameNumber) {
            changeGap(ofFrameAt: index, to: Int64(keys.gap))
        }
        if keys.currentFrameNumber != 0,
           let index = frameIndex(forNumber: keys.currentFrameNumber),
           index != currentFrameIndex {
            currentFrameIndex = index
            currentFrameShownAt = now
            change.currentFrameChanged = true
        }
        if keys.state != 0 {
            let previous = state
            switch keys.state {
            case 1:
                state = .stopped
            case 2:
                state = .loading
            case 3:
                state = .running
            default:
                break
            }
            if state != .stopped && previous == .stopped {
                currentFrameShownAt = now
                isDrawn = true
            }
            currentLoop = 0
        }
        if keys.loops != 0 {
            maximumLoops = keys.loops - 1
        }
        return change
    }

    // The keys of a composition (a=c).
    struct CompositionKeys {
        // r: the source frame. c: the destination frame.
        var sourceFrameNumber: UInt32
        var destinationFrameNumber: UInt32
        // x and y: the destination rectangle's top left. X and Y: the source rectangle's.
        var destinationX: UInt32
        var destinationY: UInt32
        var sourceX: UInt32
        var sourceY: UInt32
        // w and h: the rectangles' size, the image's when 0.
        var width: UInt32
        var height: UInt32
        // C: 0 alpha blends, anything else replaces.
        var composeMode: UInt32
    }

    enum CompositionResult {
        case composed(Change)
        case failed(String)
    }

    // Composes a rectangle of one frame onto another as kitty's handle_compose_command does.
    // `imageId` is the image's id, which some errors name. The frames may hold at most
    // `byteLimit` bytes afterward.
    func compose(_ keys: CompositionKeys,
                 imageId: UInt32,
                 byteLimit: Int = .max,
                 now: TimeInterval) -> CompositionResult {
        guard let sourceIndex = frameIndex(forNumber: keys.sourceFrameNumber) else {
            return .failed("ENOENT:No source frame number \(keys.sourceFrameNumber) exists in image id: \(imageId)")
        }
        guard let destinationIndex = frameIndex(forNumber: keys.destinationFrameNumber) else {
            return .failed("ENOENT:No destination frame number \(keys.destinationFrameNumber) exists in image id: \(imageId)")
        }
        let rectWidth = keys.width != 0 ? Int(keys.width) : width
        let rectHeight = keys.height != 0 ? Int(keys.height) : height
        let destinationX = Int(keys.destinationX)
        let destinationY = Int(keys.destinationY)
        let sourceX = Int(keys.sourceX)
        let sourceY = Int(keys.sourceY)
        if destinationX + rectWidth > width || destinationY + rectHeight > height {
            return .failed("EINVAL:The destination rectangle is out of bounds")
        }
        if sourceX + rectWidth > width || sourceY + rectHeight > height {
            return .failed("EINVAL:The source rectangle is out of bounds")
        }
        if sourceIndex == destinationIndex {
            let xOverlaps = max(sourceX, destinationX) < min(sourceX, destinationX) + rectWidth
            let yOverlaps = max(sourceY, destinationY) < min(sourceY, destinationY) + rectHeight
            if xOverlaps && yOverlaps {
                return .failed("EINVAL:The source and destination rectangles overlap and the src and destination frames are the same")
            }
        }
        guard let source = canvas(ofFrameAt: sourceIndex) else {
            return .failed("EINVAL:Failed to get data for src frame: \(keys.sourceFrameNumber - 1)")
        }
        guard var destination = canvas(ofFrameAt: destinationIndex) else {
            return .failed("EINVAL:Failed to get data for destination frame: \(keys.destinationFrameNumber - 1)")
        }
        guard fits(wholeFrameByteCount - frames[destinationIndex].byteCount, within: byteLimit) else {
            return .failed("ENOSPC:Failed to store image data in cache")
        }
        let blends = keys.composeMode == 0 && !source.isOpaque
        Self.copyRectangle(from: source.pixels,
                           at: (sourceX, sourceY),
                           to: &destination,
                           at: (destinationX, destinationY),
                           size: (rectWidth, rectHeight),
                           stride: width,
                           blends: blends)
        makeWhole(frameAt: destinationIndex, canvas: destination)
        var change = Change()
        change.rootFrameChanged = destinationIndex == 0
        if destinationIndex == currentFrameIndex {
            change.currentFrameChanged = true
            currentFrameShownAt = now
        }
        return .composed(change)
    }

    // MARK: - Running

    // Whether the animation can move to another frame: kitty's image_is_animatable.
    var isAnimatable: Bool {
        return state != .stopped && frames.count > 1 && isDrawn && duration > 0 &&
            (maximumLoops == 0 || currentLoop < maximumLoops)
    }

    struct Advance {
        // Whether another frame became current.
        var changed = false
        // When the frame after the current one is due, or nil when none will be without a
        // command.
        var nextFrameAt: TimeInterval?
    }

    // Moves to the frame that should be shown at `now`, as kitty's scan_active_animations does
    // for one image. Gapless frames are skipped over. In the loading state the animation waits at
    // the last frame, and once the loops are used up it stays where it is.
    func advance(now: TimeInterval) -> Advance {
        var result = Advance()
        guard isAnimatable else {
            return result
        }
        var nextFrameAt = currentFrameShownAt + Self.seconds(frames[currentFrameIndex].gap)
        if now >= nextFrameAt {
            var index = currentFrameIndex
            repeat {
                let next = (index + 1) % frames.count
                if next == 0 {
                    if state == .loading {
                        return result
                    }
                    currentLoop &+= 1
                    if maximumLoops != 0 && currentLoop >= maximumLoops {
                        return result
                    }
                }
                index = next
                // kitty keeps the index it reached even when it then stops short.
                currentFrameIndex = index
            } while frames[index].gap == 0
            result.changed = true
            currentFrameShownAt = now
            nextFrameAt = now + Self.seconds(frames[index].gap)
        }
        result.nextFrameAt = nextFrameAt
        return result
    }

    private static func seconds(_ milliseconds: UInt32) -> TimeInterval {
        return TimeInterval(milliseconds) / 1000
    }

    // MARK: - Composing

    // The pixels of the current frame, or nil when they cannot be composed.
    func currentFrameCanvas() -> Canvas? {
        return canvas(ofFrameAt: currentFrameIndex)
    }

    // The pixels of the root frame, or nil when they cannot be composed.
    func rootFrameCanvas() -> Canvas? {
        return canvas(ofFrameAt: 0)
    }

    // The whole image as frame `index` shows it: kitty's get_coalesced_frame_data. nil when a
    // base frame is missing or the chain of base frames is too long.
    func canvas(ofFrameAt index: Int) -> Canvas? {
        return canvas(ofFrameAt: index, depth: 0)
    }

    private func canvas(ofFrameAt index: Int, depth: Int) -> Canvas? {
        guard depth <= Self.maximumChainLength, frames.indices.contains(index) else {
            return nil
        }
        let frame = frames[index]
        if frame.baseFrameId == 0 {
            return standaloneCanvas(of: frame)
        }
        guard let baseIndex = frameIndex(forId: frame.baseFrameId),
              var canvas = canvas(ofFrameAt: baseIndex, depth: depth + 1) else {
            return nil
        }
        Self.compose(over: frame, onto: &canvas, width: width, height: height)
        return canvas
    }

    // A frame with no base frame, over its background color.
    private func standaloneCanvas(of frame: Frame) -> Canvas {
        if frame.width == width && frame.height == height && frame.x == 0 && frame.y == 0 {
            return Canvas(pixels: frame.pixels, isOpaque: frame.isOpaque)
        }
        let pixelCount = width * height
        var pixels = Data(count: pixelCount * 4)
        let color = frame.backgroundColor
        if color != 0 || frame.isOpaque {
            let r = UInt8((color >> 24) & 0xff)
            let g = UInt8((color >> 16) & 0xff)
            let b = UInt8((color >> 8) & 0xff)
            let a = frame.isOpaque ? 255 : UInt8(color & 0xff)
            pixels.withUnsafeMutableBytes { raw in
                let bytes = raw.bindMemory(to: UInt8.self)
                for i in 0..<pixelCount {
                    bytes[i * 4] = r
                    bytes[i * 4 + 1] = g
                    bytes[i * 4 + 2] = b
                    bytes[i * 4 + 3] = a
                }
            }
        }
        var canvas = Canvas(pixels: pixels, isOpaque: frame.isOpaque)
        Self.compose(over: frame, onto: &canvas, width: width, height: height)
        return canvas
    }

    // kitty's compose(): draws `frame`'s pixels at its offset onto a canvas the size of the image,
    // clipped to the canvas.
    private static func compose(over frame: Frame, onto canvas: inout Canvas, width: Int, height: Int) {
        let blends = frame.alphaBlends && !frame.isOpaque
        let columns = frame.x < width ? min(width - frame.x, frame.width) : 0
        let rows = frame.y < height ? min(height - frame.y, frame.height) : 0
        guard columns > 0, rows > 0 else {
            return
        }
        let underIsOpaque = canvas.isOpaque
        frame.pixels.withUnsafeBytes { overRaw in
            let over = overRaw.bindMemory(to: UInt8.self)
            canvas.pixels.withUnsafeMutableBytes { underRaw in
                let under = underRaw.bindMemory(to: UInt8.self)
                for row in 0..<rows {
                    let underRow = ((row + frame.y) * width + frame.x) * 4
                    let overRow = row * frame.width * 4
                    for column in 0..<columns {
                        combine(under: under, at: underRow + column * 4,
                                over: over, at: overRow + column * 4,
                                blends: blends, underIsOpaque: underIsOpaque)
                    }
                }
            }
        }
    }

    // kitty's compose_rectangles(): draws a rectangle of `source` onto a rectangle of the same
    // size in `destination`. Both are the image's size, `stride` pixels wide.
    private static func copyRectangle(from source: Data,
                                      at sourceOrigin: (Int, Int),
                                      to destination: inout Canvas,
                                      at destinationOrigin: (Int, Int),
                                      size: (Int, Int),
                                      stride: Int,
                                      blends: Bool) {
        let underIsOpaque = destination.isOpaque
        source.withUnsafeBytes { overRaw in
            let over = overRaw.bindMemory(to: UInt8.self)
            destination.pixels.withUnsafeMutableBytes { underRaw in
                let under = underRaw.bindMemory(to: UInt8.self)
                for row in 0..<size.1 {
                    let underRow = ((row + destinationOrigin.1) * stride + destinationOrigin.0) * 4
                    let overRow = ((row + sourceOrigin.1) * stride + sourceOrigin.0) * 4
                    for column in 0..<size.0 {
                        combine(under: under, at: underRow + column * 4,
                                over: over, at: overRow + column * 4,
                                blends: blends, underIsOpaque: underIsOpaque)
                    }
                }
            }
        }
    }

    // One pixel of kitty's COPY_PIXELS. Over an opaque canvas only the color changes, as kitty
    // keeps such a canvas without an alpha channel.
    private static func combine(under: UnsafeMutableBufferPointer<UInt8>,
                                at u: Int,
                                over: UnsafeBufferPointer<UInt8>,
                                at o: Int,
                                blends: Bool,
                                underIsOpaque: Bool) {
        if !blends {
            under[u] = over[o]
            under[u + 1] = over[o + 1]
            under[u + 2] = over[o + 2]
            under[u + 3] = underIsOpaque ? 255 : over[o + 3]
            return
        }
        if underIsOpaque {
            // blend_on_opaque
            let alpha = Float(over[o + 3]) / 255
            let alphaOp = 1 - alpha
            for i in 0..<3 {
                under[u + i] = byte(Float(over[o + i]) * alpha + Float(under[u + i]) * alphaOp)
            }
            return
        }
        // alpha_blend
        guard over[o + 3] != 0 else {
            return
        }
        let destinationAlpha = Float(under[u + 3]) / 255
        let sourceAlpha = Float(over[o + 3]) / 255
        let alpha = sourceAlpha + destinationAlpha * (1 - sourceAlpha)
        under[u + 3] = byte(255 * alpha)
        if under[u + 3] == 0 {
            under[u] = 0
            under[u + 1] = 0
            under[u + 2] = 0
            return
        }
        for i in 0..<3 {
            under[u + i] = byte((Float(over[o + i]) * sourceAlpha +
                                 Float(under[u + i]) * destinationAlpha * (1 - sourceAlpha)) / alpha)
        }
    }

    // Truncates as kitty's (uint8_t) casts do. Clamped so that rounding can never trap.
    private static func byte(_ value: Float) -> UInt8 {
        return UInt8(min(255, max(0, value)))
    }
}

// The pixels of a bitmap as RGBA, four bytes a pixel, unpremultiplied, in the bitmap's own color
// space when it is RGB and in sRGB otherwise.
enum KittyBitmapPixels {
    static func colorSpace(of cgImage: CGImage) -> CGColorSpace {
        if let space = cgImage.colorSpace, space.model == .rgb {
            return space
        }
        return CGColorSpace(name: CGColorSpace.sRGB)!
    }

    static func rgba(of cgImage: CGImage, colorSpace: CGColorSpace) -> Data? {
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else {
            return nil
        }
        let bytesPerRow = width * 4
        let isBigEndian = cgImage.byteOrderInfo == .order32Big || cgImage.byteOrderInfo == .orderDefault
        if cgImage.bitsPerComponent == 8,
           cgImage.bitsPerPixel == 32,
           isBigEndian,
           cgImage.alphaInfo == .last,
           cgImage.bytesPerRow == bytesPerRow,
           cgImage.colorSpace == colorSpace,
           let data = cgImage.dataProvider?.data as Data?,
           data.count >= bytesPerRow * height {
            // Already unpremultiplied RGBA, as a raw transmission makes it: take the bytes as
            // they are, so no precision is lost.
            return Data(data.prefix(bytesPerRow * height))
        }
        var pixels = Data(count: bytesPerRow * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            guard let context = CGContext(data: buffer.baseAddress,
                                          width: width,
                                          height: height,
                                          bitsPerComponent: 8,
                                          bytesPerRow: bytesPerRow,
                                          space: colorSpace,
                                          bitmapInfo: info) else {
                return false
            }
            context.setBlendMode(.copy)
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else {
            return nil
        }
        unpremultiply(&pixels)
        return pixels
    }

    private static func unpremultiply(_ pixels: inout Data) {
        pixels.withUnsafeMutableBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            var i = 0
            while i + 3 < bytes.count {
                let alpha = Int(bytes[i + 3])
                if alpha != 0 && alpha != 255 {
                    for c in 0..<3 {
                        bytes[i + c] = UInt8(min(255, (Int(bytes[i + c]) * 255 + alpha / 2) / alpha))
                    }
                }
                i += 4
            }
        }
    }
}
