//
//  KittyImage.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/15/24.
//

import Foundation
import Compression
import Darwin
import zlib

@objc(iTermKittyImageControllerDelegate)
protocol KittyImageControllerDelegate: AnyObject {
    func kittyImageControllerReport(message: String)
    func kittyImageControllerPlacementsDidChange()
    func kittyImageControllerCursorCoord() -> VT100GridAbsCoord
    func kittyImageControllerMoveCursor(dx: Int, dy: Int)
    // Note this size is in pixels, not points.
    func kittyImageControllerCellSize() -> NSSize
    func kittyImageControllerScreenAbsLine() -> Int64
}

@objc(iTermKittyImageController)
class KittyImageController: NSObject {
    @objc weak var delegate: KittyImageControllerDelegate?

    // Any thread. Each session's mutation queue may allocate concurrently.
    class AutoincrementingNumber {
        private let next = iTermAtomicInt64Create()
        deinit {
            iTermAtomicInt64Free(next)
        }
        func allocate() -> Int {
            return Int(iTermAtomicInt64Add(next, 1) - 1)
        }
    }

    fileprivate struct Image {
        private static let autoincrement = AutoincrementingNumber()
        let uniqueId = UUID()
        // Orders images by when they were first transmitted. An image retransmitted under its id
        // keeps the sequence it had, so it keeps its place among images with the same number.
        var sequence = Self.autoincrement.allocate()
        var metadata: KittyImageCommand.ImageTransmission
        var rawData: Data?
        var decompressedData: Data?
        var image: ReferenceContainer<iTermImage?>
        var cost: Int {
            guard let image = image.value else {
                return 0
            }
            return Int(image.size.width * image.size.height * 4) * image.images.count
        }
    }

    fileprivate struct Placement {
        var image: Image
        var placementId: UInt32

        // The key under which this placement's image lives in _images. An image with no id (i=0) is
        // addressed only by its image number and is stored under lastImageKey with metadata.identifier
        // == 0, so its key is not simply its identifier. The delete paths work in _images keys, so
        // they compare against this rather than metadata.identifier.
        var imageKey: UInt64 {
            image.metadata.identifier == 0 ? KittyImageController.lastImageKey : UInt64(image.metadata.identifier)
        }

        struct Displacement {
            var x: Int32
            var y: Int32
        }
        enum Origin {
            // The relative placement can be offset from the parent’s location by a specified number of
            // cells, using the H and V keys for horizontal and vertical displacement. Positive values
            // move right and down. Negative values move left and up. The origin is the top left cell of
            // the parent placement.
            case absolute(VT100GridAbsCoord)
            // To specify that a placement should be relative to another, use the
            // P=<image_id>,Q=<placement_id> keys, when creating the relative placement. For example:
            //
            // <ESC>_Ga=p,i=<image_id>,p=<placement_id>,P=<parent_img_id>,Q=<parent_placement_id><ESC>\
            //
            // This will create a relative placement that refers to the parent placement specified
            // by the P and Q keys. When the parent placement moves, the relative placement moves
            // along with it. The relative placement can be offset from the parent’s location by a
            // specified number of cells, using the H and V keys for horizontal and vertical
            // displacement. Positive values move right and down. Negative values move left and up.
            // The origin is the top left cell of the parent placement.
            case relative(parentPlacementIdentifier: UInt32,
                          parentImageIdentifier: UInt32,
                          displacement: Displacement)
        }
        var origin: Origin
        var parentPlacementIdentifier: UInt32? {
            switch origin {
            case .absolute:
                nil
            case .relative(parentPlacementIdentifier: let ppid, parentImageIdentifier: _, displacement: _):
                ppid
            }
        }

        var parentImageIdentifier: UInt32? {
            switch origin {
            case .absolute:
                nil
            case .relative(parentPlacementIdentifier: _, parentImageIdentifier: let piid, displacement: _):
                piid
            }
        }

        var pixelOffset: NSPoint?
        // The source rectangle from the x/y/w/h keys, resolved against the image at display time and
        // stored in pixels. It is not re-resolved on retransmit.
        var sourceRect: NSRect?

        // Size in cells. If both are nonnil, stretch to fit. If exactly one is nonnil, pick the other
        // to maintain aspect ratio.
        var rows: UInt32?
        var columns: UInt32?

        // Negative values go beneath text.
        // Negative z-index values below INT32_MIN/2 (-1,073,741,824) will be drawn under cells with
        // non-default background colors.
        // If two images with the same z-index overlap then the image with the lower id is
        // considered to have the lower z-index. If the images have the same z-index and the same
        // id, then the behavior is undefined.
        var zIndex: Int32

        // NOTE: Virtual placements can be deleted by a deletion command only when the d key is
        // equal to i, I, r, R, n or N. The key values a, c, p, q, x, y, z and their capital
        // variants never affect virtual placements because they do not have a physical location
        // on the screen
        var virtual: Bool

        // Placement ids are unique per image, not globally, so a placement is identified by the
        // pair (imageId, placementId). The finder takes both.
        typealias PlacementFinder = ((_ imageId: UInt32, _ placementId: UInt32) -> Placement?)


        func intersects(coord: VT100GridAbsCoord, cellSize: NSSize, finder: PlacementFinder) -> Bool {
            return (intersects(column: coord.x, cellSize: cellSize, finder: finder) &&
                    intersects(row: coord.y, cellSize: cellSize, finder: finder))
        }

        func intersects(column: Int32, cellSize: NSSize, finder: PlacementFinder) -> Bool {
            guard let rect = pixelRect(cellSize: cellSize, finder: finder) else {
                return false
            }
            let myRange: Range<CGFloat> = rect.xRange
            let queryMin: CGFloat = CGFloat(column) * cellSize.width
            // Add in CGFloat: column + 1 traps for Int32.max, which a delete command can supply.
            let queryMax: CGFloat = (CGFloat(column) + 1) * cellSize.width
            let queryRange = queryMin..<queryMax
            return myRange.overlaps(queryRange)
        }

        func intersects(row: Int64, cellSize: NSSize, finder: PlacementFinder) -> Bool {
            guard let rect = pixelRect(cellSize: cellSize, finder: finder) else {
                return false
            }
            let myRange = rect.yRange
            let queryMin: CGFloat = CGFloat(row) * cellSize.height
            let queryMax: CGFloat = (CGFloat(row) + 1) * cellSize.height
            let queryRange = queryMin..<queryMax
            return myRange.overlaps(queryRange)
        }

        private func pixelOrigin(cellSize: NSSize, finder: PlacementFinder) -> NSPoint? {
            let pixelOffset = self.pixelOffset ?? NSPoint.zero
            switch origin {
            case .absolute(let coord):
                return NSPoint(x: CGFloat(coord.x) * cellSize.width + pixelOffset.x,
                               y: CGFloat(coord.y) * cellSize.height + pixelOffset.y)
            case .relative(let parentPlacementIdentifier, let parentImageIdentifier, let displacement):
                guard let parent = finder(parentImageIdentifier, parentPlacementIdentifier) else {
                    return nil
                }
                guard let parentOrigin = parent.pixelOrigin(cellSize: cellSize, finder: finder) else {
                    return nil
                }
                return NSPoint(x: parentOrigin.x + CGFloat(displacement.x) * cellSize.width,
                               y: parentOrigin.y + CGFloat(displacement.y) * cellSize.height)
            }
        }

        // In pixels, not points.
        func pixelSize(forCellSize cellSize: NSSize) -> NSSize {
            if let rows, let columns {
                return NSSize(width: cellSize.width * CGFloat(columns),
                              height: cellSize.height * CGFloat(rows))
            }
            if let rows {
                let height = cellSize.height * CGFloat(rows)
                return NSSize(width: pixelWidth(forHeight: height),
                              height: height)
            }
            if let columns {
                let width = cellSize.width * CGFloat(columns)
                return NSSize(width: width,
                              height: pixelHeight(forWidth: width))
            }
            if image.metadata.width > 0 && image.metadata.height > 0 {
                return NSSize(width: CGFloat(image.metadata.width),
                              height: CGFloat(image.metadata.height))
            }
            if let sourceRect {
                return sourceRect.size
            }
            return image.image.value?.size ?? NSSize(width: 1, height: 1)
        }

        private func pixelWidth(forHeight height: CGFloat) -> CGFloat {
            if image.metadata.height == 0 || image.metadata.width == 0 {
                return 0
            }
            let aspectRatio = CGFloat(image.metadata.width) / CGFloat(image.metadata.height)
            return round(height * aspectRatio)
        }

        private func pixelHeight(forWidth width: CGFloat) -> CGFloat {
            if image.metadata.height == 0 || image.metadata.width == 0 {
                return 0
            }
            let aspectRatio = CGFloat(image.metadata.width) / CGFloat(image.metadata.height)
            return round(width / aspectRatio);
        }

        func pixelRect(cellSize: NSSize, finder: PlacementFinder) -> NSRect? {
            guard let pxStart = pixelOrigin(cellSize: cellSize, finder: finder) else {
                return nil
            }
            let pxSize = pixelSize(forCellSize: cellSize)
            return NSRect(origin: pxStart, size: pxSize)
        }

        func absRect(cellSize: NSSize, finder: PlacementFinder) -> VT100GridAbsCoordRange? {
            guard let pixelRect = self.pixelRect(cellSize: cellSize, finder: finder) else {
                return nil
            }
            return VT100GridAbsCoordRange(
                start: VT100GridAbsCoord(x: Int32(clamping: floor(pixelRect.minX / cellSize.width)),
                                         y: Int64(clamping: floor(pixelRect.minY / cellSize.height))),
                end: VT100GridAbsCoord(x: Int32(clamping: ceil(pixelRect.maxX / cellSize.width)),
                                       y: Int64(clamping: ceil(pixelRect.maxY / cellSize.height)) - 1))
        }
    }

    // Stores state for multipart transmissions.
    // Note: decodedData stores already base64-decoded binary data, not the base64 string.
    // This allows senders to base64-encode each chunk independently (which may include
    // padding in non-final chunks) rather than requiring a single base64 stream.
    private struct Accumulator {
        var transmission: KittyImageCommand.ImageTransmission
        var decodedData: Data
        var query: Bool
        var display: KittyImageCommand.ImageDisplay?
    }

    static let defaultImageCacheBudget = 320 * 1024 * 1024

    // Identifier -> Image. Looking an image up to display it counts as a use, so when the budget
    // fills the images evicted are those not displayed for longest. Scans over the whole cache
    // (allocating an identifier, finding an image by number) use peek so they don't count.
    private var _images: LRUDictionary<UInt64, Image>
    // Key under which an image transmitted without an id (i=0, addressed only by its image number I)
    // is stored. Its metadata.identifier is 0, so it cannot be its own key. Static so Placement can
    // derive its own _images key (see Placement.imageKey).
    fileprivate static let lastImageKey = UInt64(UInt32.max) + 1
    private var accumulator: Accumulator?
    private var placements = [Placement]()

    // The most image data accepted from one transmission: decoded chunks, inflated zlib output, a
    // file or a shared-memory object. It is the image cache budget (kitty's own storage quota is
    // the same 320 MB), because an image whose data alone exceeds the whole budget could not be
    // kept. Without it a program could make iTerm2 hold unbounded data: chunks are accumulated
    // without limit and deflate expands up to about 1032:1.
    private let maximumDataSize: Int
    private static let dataTooLargeError = "ENOSPC:Image data exceeds the storage quota"

    // kitty's reply to the chunk of a chunked transmission that would take its data past the limit.
    private static let chunkedDataTooLargeError = "EFBIG:Too much data"

    // Set by reallyExecuteTransmit(_:display:payload:query:preDecodedData:) when the reply to the
    // chunk it handled describes the transmission's first chunk: when the chunk was the final
    // chunk of a chunked transmission, and when the chunk was refused because the transmission's
    // data grew too large. The first chunk carries the image id, the image number and the
    // verbosity: the protocol requires later chunks to carry only m= and, optionally, q=.
    // executeTransmit clears it before handling each command.
    private var finishedChunkedTransmission: KittyImageCommand.ImageTransmission?

    // Set with finishedChunkedTransmission when a chunked transmission is complete. It holds the
    // display keys of the transmission's first chunk when that chunk was a transmit-and-display
    // (a=T), and nil otherwise.
    private var finishedChunkedDisplay: KittyImageCommand.ImageDisplay?

    // Set by reallyExecuteTransmit(_:display:payload:query:preDecodedData:) when the command it
    // handled must get no reply and display nothing. executeTransmit clears it before handling
    // each command.
    private var replySuppressed = false

    // Set by inflate(data:limit:) when it stops because the output would exceed the limit.
    private var inflateExceededLimit = false

    @objc override init() {
        _images = LRUDictionary<UInt64, Image>(maximumSize: Self.defaultImageCacheBudget)
        maximumDataSize = Self.defaultImageCacheBudget
        super.init()
    }

    // Construct with a specific image-cache budget. Production uses init() (the default budget); tests
    // pass a small budget so eviction can be exercised deterministically.
    init(imageCacheBudget: Int) {
        _images = LRUDictionary<UInt64, Image>(maximumSize: imageCacheBudget)
        maximumDataSize = imageCacheBudget
        super.init()
    }

    // Whether a placement with the given image id and placement id exists, regardless of whether it
    // currently resolves to a drawable position (draws() only reports visible ones). Used by tests to
    // observe placements that are present but not currently drawable; read-only, no side effects.
    func hasPlacement(imageID: UInt32, placementID: UInt32) -> Bool {
        return placements.contains { $0.image.metadata.identifier == imageID && $0.placementId == placementID }
    }

    @objc(executeCommand:)
    func execute(command: KittyImageCommand) {
        DLog("execute(command:) BEGIN - category=\(command.category) action=\(command.action) payloadLength=\(command.payload.count)")
        // The payload is decoded here, once, as kitty decodes it: up to the first character that is
        // not part of base64. Transmissions use these bytes, and other commands ignore them.
        let decodedPayload = KittyBase64.decodedPrefix(command.payload)
        switch command.category {
        case .imageTransmission(let imageTransmission):
            DLog("execute: .imageTransmission - id=\(imageTransmission.identifier) (0x\(String(imageTransmission.identifier, radix: 16))) imageNumber=\(imageTransmission.imageNumber) more=\(imageTransmission.more) medium=\(imageTransmission.medium) format=\(imageTransmission.format) compression=\(imageTransmission.compression) width=\(imageTransmission.width) height=\(imageTransmission.height) verbosity=\(imageTransmission.verbosity)")
            if command.action == .query && imageTransmission.identifier == 0 {
                // kitty ignores a query that names no image id, even one that names an image
                // number: it neither replies nor stores anything.
                DLog("execute: ignoring a query with no image id")
                break
            }
            let result = executeTransmit(imageTransmission,
                                display: nil,
                                payload: command.payload,
                                decodedPayload: decodedPayload,
                                query: command.action == .query)
            DLog("execute: .imageTransmission completed - result=\(result)")
        case .imageDisplay(let imageDisplay):
            DLog("execute: .imageDisplay - id=\(imageDisplay.identifier) (0x\(String(imageDisplay.identifier, radix: 16))) placement=\(imageDisplay.placement) createUnicodePlaceholder=\(imageDisplay.createUnicodePlaceholder) rows=\(imageDisplay.r) cols=\(imageDisplay.c) q=\(imageDisplay.q)")
            executeDisplay(imageDisplay)
        case .transmitAndDisplay(let imageTransmission, let imageDisplay):
            DLog("execute: .transmitAndDisplay - transmit.id=\(imageTransmission.identifier) (0x\(String(imageTransmission.identifier, radix: 16))) transmit.imageNumber=\(imageTransmission.imageNumber) transmit.more=\(imageTransmission.more) transmit.medium=\(imageTransmission.medium) transmit.format=\(imageTransmission.format) transmit.compression=\(imageTransmission.compression) transmit.verbosity=\(imageTransmission.verbosity)")
            DLog("execute: .transmitAndDisplay - display.id=\(imageDisplay.identifier) (0x\(String(imageDisplay.identifier, radix: 16))) display.placement=\(imageDisplay.placement) display.createUnicodePlaceholder=\(imageDisplay.createUnicodePlaceholder) display.rows=\(imageDisplay.r) display.cols=\(imageDisplay.c) display.q=\(imageDisplay.q)")
            DLog("execute: .transmitAndDisplay - hadAccumulator=\(accumulator != nil) savedDisplay=\(String(describing: accumulator?.display))")
            let transmitResult = executeTransmit(imageTransmission,
                                                 display: imageDisplay,
                                                 payload: command.payload,
                                                 decodedPayload: decodedPayload,
                                                 query: false)
            DLog("execute: .transmitAndDisplay - executeTransmit returned \(transmitResult)")
        case .animationFrameLoading(let animationFrameLoading):
            DLog("execute: .animationFrameLoading")
            executeLoadAnimationFrame(animationFrameLoading)
        case .animationFrameComposition(let animationFrameComposition):
            DLog("execute: .animationFrameComposition")
            executeComposeAnimationFrame(animationFrameComposition)
        case .animationControl(let animationControl):
            DLog("execute: .animationControl")
            executeControlAnimation(animationControl)
        case .deleteImage(let deleteImage):
            DLog("execute: .deleteImage - d='\(deleteImage.d)' imageId=\(deleteImage.imageId) placementId=\(deleteImage.placementId)")
            executeDeleteImage(deleteImage)
        }
        DLog("execute(command:) END")
    }

    @objc
    func clear() {
        RLog("clear(): removing all images and \(placements.count) placements")
        _images.removeAll()
        accumulator = nil
        let hadPlacements = !placements.isEmpty
        placements = []
        if hadPlacements {
            delegate?.kittyImageControllerPlacementsDidChange()
        }
    }

    // MARK: - Transmit

    private func allocateIdentifier() -> UInt32 {
        for i in 1..<UInt32.max {
            if _images.peek(UInt64(i)) == nil {
                return i
            }
        }
        return 0
    }

    // `decodedPayload` is `payload` decoded as KittyBase64.decodedPrefix decodes it.
    private func executeTransmit(_ command: KittyImageCommand.ImageTransmission,
                                 display: KittyImageCommand.ImageDisplay?,
                                 payload: String,
                                 decodedPayload: Data,
                                 query: Bool) -> Bool {
        DLog("executeTransmit BEGIN - id=\(command.identifier) (0x\(String(command.identifier, radix: 16))) imageNumber=\(command.imageNumber) more=\(command.more) allocationAllowed=\(command.allocationAllowed) query=\(query) payloadLength=\(payload.count) hasDisplay=\(display != nil)")
        var modifiedCommand = command
        if query {
            // kitty's reply to a query names only the image id.
            modifiedCommand.placement = 0
        }

        if command.allocationAllowed && command.imageNumber > 0 {
            // Have not yet recursed after allocating an image ID.
            DLog("executeTransmit: allocationAllowed && imageNumber > 0, checking identifier")
            if command.identifier > 0 {
                RLog("executeTransmit: ERROR - both i and I specified")
                // kitty refuses the command before it looks at m=, so even the first chunk of a
                // chunked transmission gets this reply.
                var refused = command
                refused.more = .finalChunk
                respondToTransmit(refused, error: Self.bothIdAndNumberError)
                return false
            }

            // Rewrite command to have an identifier and recurse.
            modifiedCommand.identifier = allocateIdentifier()
            DLog("executeTransmit: allocated identifier=\(modifiedCommand.identifier)")
            if modifiedCommand.identifier == 0 {
                RLog("executeTransmit: ERROR - out of identifiers")
                respondToTransmit(command, error: "ENOSPC:Out of identifiers")
                return false
            }
            modifiedCommand.allocationAllowed = false
        }

        DLog("executeTransmit: calling reallyExecuteTransmit with id=\(modifiedCommand.identifier) (0x\(String(modifiedCommand.identifier, radix: 16)))")
        finishedChunkedTransmission = nil
        finishedChunkedDisplay = nil
        replySuppressed = false
        let error = reallyExecuteTransmit(modifiedCommand,
                                          display: display,
                                          payload: payload,
                                          decodedPayload: decodedPayload,
                                          query: query)
        DLog("executeTransmit: reallyExecuteTransmit returned error=\(String(describing: error))")
        if replySuppressed {
            DLog("executeTransmit END - the command gets no reply")
            return false
        }
        if error == nil && modifiedCommand.more == .finalChunk {
            displayTransmittedImage(display: display, transmission: modifiedCommand)
        }
        // As in kitty, the reply to a transmit-and-display (a=T) describes the transmission alone:
        // when the image was loaded but could not be placed, the reply is still OK.
        respondToTransmit(responseTransmission(for: modifiedCommand), error: error)
        let result = error == nil
        DLog("executeTransmit END - returning \(result)")
        return result
    }

    // Displays the image of a transmission that has just been loaded completely, when the
    // transmission was a transmit-and-display (a=T). For a chunked transmission the display keys
    // are those of its first chunk when that chunk was a transmit-and-display, so a final chunk
    // that repeats a=T does not place the image a second time; otherwise they are those of the
    // command being handled. `transmission` is the command being handled. A failure to place the
    // image is not reported, because kitty's reply describes only the transmission.
    private func displayTransmittedImage(display: KittyImageCommand.ImageDisplay?,
                                         transmission: KittyImageCommand.ImageTransmission) {
        guard let display = finishedChunkedDisplay ?? display else {
            return
        }
        let identifier = (finishedChunkedTransmission ?? transmission).identifier
        let key = identifier != 0 ? UInt64(identifier) : Self.lastImageKey
        guard let image = _images[key] else {
            RLog("displayTransmittedImage: ERROR - no image for key=\(key) after transmission")
            return
        }
        let displayError = executeDisplay(display, image: image)
        DLog("displayTransmittedImage: executeDisplay returned error=\(String(describing: displayError))")
    }

    // Returns the transmission that the reply to `command` should describe. When the command
    // finished a chunked transmission, or was a chunk refused because the transmission's data grew
    // too large, this is the transmission's first chunk, because only the first chunk carries the
    // image id, the image number and the verbosity; a nonzero q= on the command replaces the first
    // chunk's verbosity. For any other command it is the command itself.
    private func responseTransmission(for command: KittyImageCommand.ImageTransmission) -> KittyImageCommand.ImageTransmission {
        guard var first = finishedChunkedTransmission else {
            return command
        }
        first.more = .finalChunk
        if command.verbosity != .normal {
            first.verbosity = command.verbosity
        }
        return first
    }

    // `decodedPayload` is `payload` decoded as KittyBase64.decodedPrefix decodes it. Chunks and
    // direct transmissions use it. The file, temporary file and shared memory media decode the
    // name in `payload` themselves.
    private func reallyExecuteTransmit(_ command: KittyImageCommand.ImageTransmission,
                                       display: KittyImageCommand.ImageDisplay?,
                                       payload: String,
                                       decodedPayload: Data,
                                       query: Bool,
                                       preDecodedData: Data? = nil) -> String? {
        DLog("reallyExecuteTransmit BEGIN - id=\(command.identifier) (0x\(String(command.identifier, radix: 16))) more=\(command.more) medium=\(command.medium) format=\(command.format) query=\(query) payloadLength=\(payload.count)")
        DLog("reallyExecuteTransmit: current accumulator state: \(accumulator == nil ? "nil" : "exists with id=\(accumulator!.transmission.identifier) (0x\(String(accumulator!.transmission.identifier, radix: 16))) decodedDataLength=\(accumulator!.decodedData.count) hasDisplay=\(accumulator!.display != nil)")")

        if let accumulator {
            // Validate this chunk belongs to the same image transmission.
            // Only reject if both have non-zero IDs that don't match.
            let idsMatch: Bool
            if command.identifier != 0 && accumulator.transmission.identifier != 0 {
                // Both have IDs - must match exactly
                idsMatch = command.identifier == accumulator.transmission.identifier
                DLog("reallyExecuteTransmit: both have non-zero IDs, idsMatch=\(idsMatch) (cmd.id=\(command.identifier) vs accum.id=\(accumulator.transmission.identifier))")
            } else {
                // At least one ID is 0 - assume they match (can't verify otherwise)
                idsMatch = true
                DLog("reallyExecuteTransmit: at least one ID is 0, assuming match (cmd.id=\(command.identifier), accum.id=\(accumulator.transmission.identifier))")
            }

            if !idsMatch {
                // Clear the abandoned accumulator. If the new command is a final chunk,
                // it's likely a new single-chunk transmission, so process it fresh rather
                // than returning an error. If it's expecting more chunks, return an error
                // since we can't know which transmission it belongs to.
                RLog("reallyExecuteTransmit: IDs don't match - clearing stale accumulator (accum.id=\(accumulator.transmission.identifier) (0x\(String(accumulator.transmission.identifier, radix: 16))), accum.decodedDataLength=\(accumulator.decodedData.count), cmd.id=\(command.identifier) (0x\(String(command.identifier, radix: 16))), cmd.more=\(command.more))")
                self.accumulator = nil
                if command.more == .expectMore {
                    DLog("reallyExecuteTransmit: returning error because new chunk expects more but accumulator was stale")
                    return "EINVAL:Image ID mismatch in chunked transmission"
                }
                DLog("reallyExecuteTransmit: falling through to process as new single-chunk transmission")
                // Fall through to process as a new single-chunk transmission
            } else if accumulator.query {
                // kitty loads nothing for a query sent in chunks. Its first chunk starts a load
                // with no image id, which kitty discards at once, so the next chunk refers to an
                // image that no longer exists: kitty drops that chunk and the load without a
                // reply, and any chunks after it begin a new transmission.
                DLog("reallyExecuteTransmit: dropping a chunk of a chunked query and the query with it")
                self.accumulator = nil
                replySuppressed = true
                return nil
            } else {
                // Each chunk is base64-decoded on its own and appended to the accumulated data,
                // so senders may encode each chunk independently (with padding in non-final
                // chunks).
                let chunkData = decodedPayload
                if command.more == .finalChunk {
                    finishedChunkedTransmission = accumulator.transmission
                }

                if accumulator.decodedData.count + chunkData.count > maximumDataSize {
                    // As in kitty, the chunk that would take the data past the limit is refused
                    // at once, with a reply naming the transmission's first chunk, and the
                    // transmission is forgotten, so any later chunks begin a new one.
                    RLog("reallyExecuteTransmit: abandoning chunked transmission id=\(accumulator.transmission.identifier): \(accumulator.decodedData.count) + \(chunkData.count) bytes exceeds \(maximumDataSize)")
                    self.accumulator = nil
                    finishedChunkedTransmission = accumulator.transmission
                    return Self.chunkedDataTooLargeError
                }
                if command.more == .expectMore {
                    DLog("reallyExecuteTransmit: appending decoded chunk to accumulator (chunkBytes=\(chunkData.count), new total bytes=\(accumulator.decodedData.count + chunkData.count))")
                    self.accumulator?.decodedData += chunkData
                    DLog("reallyExecuteTransmit END - returning nil (accumulating)")
                    return nil
                }

                // Processing final chunk of accumulated transmission
                DLog("reallyExecuteTransmit: processing final chunk of accumulated transmission")
                let combinedData = accumulator.decodedData + chunkData
                let accumulatedDataLength = accumulator.decodedData.count
                self.accumulator = nil
                finishedChunkedDisplay = accumulator.display
                var modifiedCommand = accumulator.transmission
                modifiedCommand.more = .finalChunk

                DLog("reallyExecuteTransmit: recursing with pre-decoded data (accum.bytes=\(accumulatedDataLength) + chunk.bytes=\(chunkData.count) = \(combinedData.count))")
                let result = reallyExecuteTransmit(modifiedCommand,
                                                   display: nil,
                                                   payload: "",
                                                   decodedPayload: Data(),
                                                   query: accumulator.query,
                                                   preDecodedData: combinedData)
                DLog("reallyExecuteTransmit END - returning result from recursive call: \(String(describing: result))")
                return result
            }
        } else if command.more == .expectMore {
            // First chunk of a new multipart transmission: start accumulating.
            let chunkData = decodedPayload
            DLog("reallyExecuteTransmit: no accumulator and more expected, creating new accumulator with id=\(command.identifier) (0x\(String(command.identifier, radix: 16))) decodedBytes=\(chunkData.count)")
            accumulator = Accumulator(transmission: command, decodedData: chunkData, query: query, display: display)
            DLog("reallyExecuteTransmit END - returning nil (new accumulator created)")
            return nil
        }

        DLog("reallyExecuteTransmit: processing single-chunk transmission via medium=\(command.medium)")
        let result: String?
        switch command.medium {
        case .direct:
            result = executeTransmitDirect(command,
                                           decodedData: preDecodedData ?? decodedPayload,
                                           wasChunked: preDecodedData != nil,
                                           query: query)
        case .file:
            result = executeTransmitFile(command, payload: payload, query: query)
        case .temporaryFile:
            result = executeTransmitTemporaryFile(command, payload: payload, query: query)
        case .sharedMemory:
            result = executeTransmitSharedMemory(command, payload: payload, query: query)
        }
        DLog("reallyExecuteTransmit END - medium handler returned error=\(String(describing: result))")
        return result
    }

    // Direct (the data is transmitted within the escape code itself). `decodedData` is the
    // payload already decoded from base64: the transmission's own payload, or for a chunked
    // transmission the data of all its chunks, in which case `wasChunked` is true.
    private func executeTransmitDirect(_ command: KittyImageCommand.ImageTransmission,
                                       decodedData: Data,
                                       wasChunked: Bool,
                                       query: Bool) -> String? {
        DLog("executeTransmitDirect BEGIN - id=\(command.identifier) (0x\(String(command.identifier, radix: 16))) format=\(command.format) compression=\(command.compression) decodedDataLength=\(decodedData.count) wasChunked=\(wasChunked)")
        let data: Data
        switch command.compression {
        case .zlib:
            guard let decompressed = inflate(data: decodedData) else {
                DLog("executeTransmitDirect: ERROR - could not decompress data (length=\(decodedData.count))")
                if inflateExceededLimit {
                    return Self.dataTooLargeError
                }
                return wasChunked ? "could not decompress payload" : "could not decode payload"
            }
            data = decompressed
        case .uncompressed:
            data = decodedData
        }
        DLog("executeTransmitDirect: decoded payload to \(data.count) bytes")
        let result = handle(command: command, data: data, query: query)
        DLog("executeTransmitDirect END - handle returned error=\(String(describing: result))")
        return result
    }

    private func handle(command: KittyImageCommand.ImageTransmission,
                        data: Data,
                        query: Bool) -> String? {
        DLog("handle BEGIN - id=\(command.identifier) (0x\(String(command.identifier, radix: 16))) format=\(command.format) dataLength=\(data.count) width=\(command.width) height=\(command.height)")
        let image = switch command.format {
        case .raw24:
            image(data: data, bpp: 3, width: command.width, height: command.height)
        case .raw32:
            image(data: data, bpp: 4, width: command.width, height: command.height)
        case .png:
            iTermImage.init(compressedData: data)
        }
        guard let image else {
            RLog("handle: ERROR - invalid payload, could not create image (format=\(command.format), dataLength=\(data.count))")
            return "invalid payload"
        }
        DLog("handle: created image with size=\(image.size)")
        transmissionDidFinish(image: Image(metadata: command, image: ReferenceContainer(image)),
                              query: query)
        DLog("handle END - success")
        return nil
    }

    private func transmissionDidFinish(image: Image, query: Bool) {
        // Coalesce placements-changed notifications: eviction and re-pointing each mutate placements,
        // but a single transmission should post one notification, not one per step. Each redundant
        // notification triggers a full draws() rebuild plus a redraw request in the delegate.
        var changed = false
        if query {
            // A query only checks that the image could be loaded. As in kitty, nothing is stored,
            // so no later command can display the queried image.
            DLog("transmissionDidFinish: not storing the image of a query")
            return
        }
        if image.metadata.identifier != 0 {
            DLog("transmissionDidFinish: storing image with identifier=\(image.metadata.identifier) (0x\(String(image.metadata.identifier, radix: 16))) cost=\(image.cost)")
            let key = UInt64(image.metadata.identifier)
            var image = image
            if let previous = _images.peek(key) {
                // Sending an image again under an id that is in use replaces its pixels but, as in
                // kitty, keeps its number and its place among images with the same number. The new
                // transmission has no number of its own: a command naming both an id and a number
                // is refused before it gets here, and an id chosen for a command that named only a
                // number is always one that no image has.
                image.metadata.imageNumber = previous.metadata.imageNumber
                image.sequence = previous.sequence
            }
            let evicted = handleEvictions(_images.insert(key: key, value: image, cost: image.cost))
            let repointed = repointPlacements(toReplacementImage: image)
            changed = evicted || repointed
        } else {
            DLog("transmissionDidFinish: storing image with lastImageKey")
            changed = handleEvictions(_images.insert(key: Self.lastImageKey, value: image, cost: image.cost))
        }
        DLog("transmissionDidFinish: total images in cache: \(_images.keys.count)")
        if changed {
            delegate?.kittyImageControllerPlacementsDidChange()
        }
    }

    // Returns whether any placements were removed.
    private func handleEvictions(_ kvps: [(UInt64, Image)]) -> Bool {
        var removedAny = false
        for kvp in kvps {
            kvp.1.image.value = nil
            // Drop the evicted image's OWN placements so they cannot resurrect via repointPlacements
            // when the id is later reused (their bitmap is gone and they can never draw again). Match
            // on the evicted Image's unique id, NOT its cache key: several id-less images share the
            // single lastImageKey slot, so keying on the slot would also remove the still-drawable
            // placements of earlier id-less images whose bitmaps are still alive. Do NOT use the
            // relative-child cascade here: eviction is internal memory pressure, not a user delete, so
            // it must not remove a live placement of a different, still-resident image just because it
            // was positioned relative to the evicted one (that child simply becomes unanchored until
            // its parent is displayed again). An explicit a=d delete does cascade.
            let indexes = placements.indexes { $0.image.uniqueId == kvp.1.uniqueId }
            if !indexes.isEmpty {
                placements.remove(at: indexes)
                removedAny = true
            }
        }
        return removedAny
    }

    // A placement captures the Image value that existed when it was displayed. When a program
    // retransmits under an image id that is already in use, a VIRTUAL placement (referenced by
    // Unicode placeholder cells) is a live reference to (imageID, placementID) and must reflect the
    // new bitmap, so we re-point virtual placements at it. This is the case issue 13028 is about, and
    // kitty renders it that way (confirmed: tests/kitty-stale-placement.sh).
    //
    // NON-virtual placements are deliberately NOT re-pointed: they were drawn at a fixed position as a
    // snapshot (the cursor advanced past them and later output, including scrollback, was laid out
    // around them). Re-pointing them would retroactively rewrite scrollback history -- a program that
    // reuses one id for a sequence of pictures (icat/frame tools hardcoding i=1) would have its whole
    // scrollback of that id collapse to the newest bitmap. They keep their captured bitmap instead.
    //
    // Returns whether any placement was re-pointed. Id-less images (identifier 0) are never
    // re-pointed because they cannot be retransmitted (there is no id to retransmit under).
    private func repointPlacements(toReplacementImage image: Image) -> Bool {
        let identifier = image.metadata.identifier
        // Only swap the image on virtual placements that have no source crop. A cropped placement's
        // sourceRect was resolved against the bitmap present at display time; re-pointing it onto a
        // differently-sized bitmap would leave a stale, possibly out-of-bounds crop, so a cropped
        // placement keeps its captured bitmap.
        var changed = false
        for i in placements.indices where placements[i].virtual
            && placements[i].sourceRect == nil
            && placements[i].image.metadata.identifier == identifier {
            placements[i].image = image
            changed = true
        }
        if changed {
            DLog("repointPlacements: re-pointed virtual placements of imageID=\(identifier) at the newly transmitted bitmap")
        }
        return changed
    }

    private func dataByAddingAlphaTo3bppData(_ data: Data, _ alpha: UInt8) -> Data {
        var rgbaData = Data(capacity: (data.count / 3) * 4)
        for i in stride(from: 0, to: data.count, by: 3) {
            rgbaData.append(contentsOf: data[i..<i+3])
            rgbaData.append(alpha)
        }
        return rgbaData
    }

    private func image(data rawData: Data, bpp: UInt, width: UInt, height: UInt) -> iTermImage? {
        DLog("image(data:bpp:width:height:): rawDataLength=\(rawData.count) bpp=\(bpp) width=\(width) height=\(height)")
        guard bpp == 3 || bpp == 4 else {
            DLog("image(data:bpp:width:height:): FAILED - invalid bpp=\(bpp) (must be 3 or 4)")
            return nil
        }

        let bytesPerPixel = 4
        // The dimensions come from the program's s and v keys. A product that does not fit in an
        // Int would trap, and no payload could hold that many bytes anyway.
        guard let widthInt = Int(exactly: width),
              let heightInt = Int(exactly: height),
              case let (bytesPerRow, rowOverflow) = widthInt.multipliedReportingOverflow(by: bytesPerPixel),
              case let (pixels, pixelsOverflow) = widthInt.multipliedReportingOverflow(by: heightInt),
              case let (unpaddedBytes, bytesOverflow) = pixels.multipliedReportingOverflow(by: Int(bpp)),
              !rowOverflow && !pixelsOverflow && !bytesOverflow else {
            DLog("image(data:bpp:width:height:): FAILED - dimensions too large (bpp=\(bpp) width=\(width) height=\(height))")
            return nil
        }

        guard rawData.count >= unpaddedBytes else {
            DLog("image(data:bpp:width:height:): FAILED - data too short: have \(rawData.count) bytes, need \(unpaddedBytes) bytes (bpp=\(bpp) * width=\(width) * height=\(height))")
            return nil
        }
        var data = rawData
        data.count = unpaddedBytes

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo: CGBitmapInfo = [.byteOrder32Big, CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue)]

        let rgbaData =
            if bpp == 4 {
                data
            } else {
                dataByAddingAlphaTo3bppData(data, 0xff)
            }

        guard let provider = CGDataProvider(data: rgbaData as CFData) else {
            DLog("image(data:bpp:width:height:): FAILED - could not create CGDataProvider")
            return nil
        }

        let cgImage = CGImage(
            width: widthInt,
            height: heightInt,
            bitsPerComponent: 8,
            bitsPerPixel: bytesPerPixel * 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent)

        guard let cgImage else {
            DLog("image(data:bpp:width:height:): FAILED - CGImage creation failed (width=\(width), height=\(height), bytesPerRow=\(bytesPerRow))")
            return nil
        }

        let nsimage = NSImage(cgImage: cgImage, size: NSSize(width: widthInt, height: heightInt))
        DLog("image(data:bpp:width:height:): success - created image \(width)x\(height)")
        return iTermImage(nativeImage: nsimage)
    }

    func inflate(data compressedData: Data) -> Data? {
        return inflate(data: compressedData, limit: maximumDataSize)
    }

    // Returns nil if the data is not a complete zlib stream, or if its output would exceed
    // `limit` bytes (then inflateExceededLimit is set).
    private func inflate(data compressedData: Data, limit: Int) -> Data? {
        DLog("inflate: compressedDataLength=\(compressedData.count) limit=\(limit)")
        inflateExceededLimit = false
        guard !compressedData.isEmpty, compressedData.count <= Int(uInt.max) else {
            DLog("inflate: FAILED - input length \(compressedData.count) is empty or too long")
            return nil
        }
        // zlib keeps a pointer into the input for the whole decompression, so all of it happens
        // inside withUnsafeBytes: the pointer is not valid once the closure returns.
        return compressedData.withUnsafeBytes { (input: UnsafeRawBufferPointer) -> Data? in
            var z = z_stream()
            z.zalloc = nil
            z.zfree = nil
            z.opaque = nil
            z.next_in = UnsafeMutablePointer<Bytef>(mutating: input.bindMemory(to: Bytef.self).baseAddress)
            z.avail_in = uInt(input.count)

            let initResult = inflateInit_(&z, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
            if initResult != Z_OK {
                DLog("inflate: FAILED inflateInit - result=\(initResult)")
                return nil
            }
            defer {
                inflateEnd(&z)
            }

            var decompressedData = Data()
            let bufferSize = 16384
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
            defer {
                buffer.deallocate()
            }

            while true {
                z.next_out = buffer
                z.avail_out = uInt(bufferSize)
                let result = zlib.inflate(&z, Z_NO_FLUSH)
                switch result {
                case Z_OK, Z_STREAM_END:
                    let bytesDecompressed = bufferSize - Int(z.avail_out)
                    if decompressedData.count + bytesDecompressed > limit {
                        RLog("inflate: FAILED - output exceeds \(limit) bytes")
                        inflateExceededLimit = true
                        return nil
                    }
                    decompressedData.append(buffer, count: bytesDecompressed)
                    if result == Z_STREAM_END {
                        DLog("inflate: success - decompressedLength=\(decompressedData.count)")
                        return decompressedData
                    }
                case Z_BUF_ERROR:
                    // No progress was possible. The output buffer is always empty here, so the
                    // input ran out before the stream ended: it was truncated. Calling again
                    // would return Z_BUF_ERROR forever.
                    DLog("inflate: FAILED - stream truncated (avail_in=\(z.avail_in))")
                    return nil
                default:
                    // Z_NEED_DICT, Z_STREAM_ERROR, Z_DATA_ERROR, Z_MEM_ERROR: not a usable stream.
                    DLog("inflate: FAILED during decompression - result=\(result)")
                    return nil
                }
            }
        }
    }

    func executeTransmitFile(_ command: KittyImageCommand.ImageTransmission,
                             payload: String,
                             query: Bool) -> String? {
        DLog("executeTransmitFile: id=\(command.identifier) (0x\(String(command.identifier, radix: 16))) payloadLength=\(payload.count)")
        let fileURL = Self.resolvedFileTransmissionURL(payload.base64Decoded ?? "")
        DLog("executeTransmitFile: fileURL=\(fileURL.path)")
        return handle(command: command, fileURL: fileURL, query: query)
    }

    // Resolves the path named by a t=f command: symlinks are followed and "." and ".." removed.
    // For a path that exists this also gives each component the case it has on disk and
    // removes a leading /private (so /private/etc/hosts and /tmp/../etc/hosts both become
    // /etc/hosts).
    static func resolvedFileTransmissionURL(_ path: String) -> URL {
        return URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.absoluteURL
    }

    func executeTransmitTemporaryFile(_ command: KittyImageCommand.ImageTransmission,
                                      payload: String,
                                      query: Bool) -> String? {
        DLog("executeTransmitTemporaryFile: id=\(command.identifier) (0x\(String(command.identifier, radix: 16))) payloadLength=\(payload.count)")
        let tempPath = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        let fileURL = URL(fileURLWithPath: payload.base64Decoded ?? "").resolvingSymlinksInPath().standardizedFileURL.absoluteURL
        DLog("executeTransmitTemporaryFile: fileURL=\(fileURL.path) tempPath=\(tempPath)")
        if !fileURL.path.hasPrefix("/tmp/") && !fileURL.path.hasPrefix(tempPath) {
            RLog("executeTransmitTemporaryFile: ERROR - invalid filename (not in /tmp/ or tempPath)")
            return "EBADF:Invalid filename"
        }
        guard fileURL.path.contains("tty-graphics-protocol") else {
            RLog("executeTransmitTemporaryFile: ERROR - bad filename (missing tty-graphics-protocol)")
            return "EBADF:Bad filename"
        }
        // Read through a descriptor opened without following a symlink, check that it is a regular
        // file, and only then delete it. Deleting by path before checking would remove a
        // directory with a matching name, recursively.
        let fd = open(fileURL.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else {
            RLog("executeTransmitTemporaryFile: ERROR - could not open: \(String(cString: strerror(errno)))")
            return "EBADF:Could not open file"
        }
        defer {
            close(fd)
        }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            RLog("executeTransmitTemporaryFile: ERROR - not a regular file")
            return "EBADF:Not a file"
        }
        // It is a regular file transmitted for us to consume, so it is deleted whatever happens
        // next. unlink never removes a directory.
        unlink(fileURL.path)
        guard Int64(st.st_size) <= Int64(maximumDataSize) else {
            RLog("executeTransmitTemporaryFile: ERROR - file is \(st.st_size) bytes, more than \(maximumDataSize)")
            return Self.dataTooLargeError
        }
        guard let content = try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).readToEnd() else {
            RLog("executeTransmitTemporaryFile: ERROR - read failed")
            return "EBADF:Could not read file"
        }
        return handle(command: command, data: content, query: query)
    }

    private func filenameIsSafe(fileURL: URL) -> Bool {
        return !Self.fileTransmissionPathIsDenied(fileURL.path)
    }

    // Directories that t=f refuses to read from, with everything inside them. Written as
    // resolvedFileTransmissionURL spells them, without /private.
    private static let deniedFileTransmissionDirectories: [[String]] = [
        ["dev"],
        ["system"],
        ["var", "db"],
        ["etc"],
        ["var", "root"],
        ["library", "keychains"],
    ]

    // Whether a t=f path, already resolved by resolvedFileTransmissionURL, lies in a part of the
    // filesystem that file transmission refuses to read. Static so tests can pass paths as data.
    //
    // Resolution removes "." and "..", follows symlinks, gives an existing path the case it has on
    // disk and removes a leading /private. This check also accepts the other spellings a path
    // can have on macOS so that it does not depend on that: it compares whole components (so
    // /etcetera is not /etc), ignores empty and "." components, ignores case (the startup volume
    // is case-insensitive), and treats /private/etc, /private/var and /private/tmp as /etc, /var
    // and /tmp, which are symlinks to them.
    static func fileTransmissionPathIsDenied(_ path: String) -> Bool {
        var components = path.lowercased().split(separator: "/").map(String.init).filter { $0 != "." }
        if components.count > 1 && components[0] == "private" && ["etc", "var", "tmp"].contains(components[1]) {
            components.removeFirst()
        }
        for dir in deniedFileTransmissionDirectories where components.starts(with: dir) {
            return true
        }
        // .ssh can appear anywhere in user home directories (e.g., /Users/foo/.ssh/)
        return components.contains(".ssh")
    }

    // The kitty specification: “all failures to read an image file, be it because the file does
    // not exist, is not readable, is not a regular file, lies in a sensitive location or is
    // smaller than the client claimed, must be reported with a single, identical, error
    // response.” Otherwise a program, perhaps on a remote host, could learn which paths exist.
    // The real reason goes to the log only.
    private static let fileReadFailedError = "EBADF:Failed to read image file"

    private func handle(command: KittyImageCommand.ImageTransmission,
                        fileURL: URL,
                        query: Bool) -> String? {
        DLog("handle(fileURL) BEGIN - id=\(command.identifier) (0x\(String(command.identifier, radix: 16))) fileURL=\(fileURL.path)")
        do {
            let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey])
            guard values.isRegularFile == true else {
                DLog("handle(fileURL): ERROR - not a regular file")
                return Self.fileReadFailedError
            }
            guard filenameIsSafe(fileURL: fileURL) else {
                RLog("handle(fileURL): ERROR - unsafe filename")
                return Self.fileReadFailedError
            }
            if let size = try fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize,
               size > maximumDataSize {
                RLog("handle(fileURL): ERROR - file is \(size) bytes, more than \(maximumDataSize)")
                return Self.fileReadFailedError
            }
            let content = try Data(contentsOf: fileURL)
            DLog("handle(fileURL): read \(content.count) bytes from file")
            if let error = handle(command: command, data: content, query: query) {
                RLog("handle(fileURL): ERROR - \(error)")
                return Self.fileReadFailedError
            }
            return nil
        } catch {
            RLog("handle(fileURL): ERROR - \(error.localizedDescription)")
            return Self.fileReadFailedError
        }
    }

    private enum SharedMemoryError: Error {
        case tooLarge
    }

    func executeTransmitSharedMemory(_ command: KittyImageCommand.ImageTransmission,
                                     payload: String,
                                     query: Bool) -> String? {
        DLog("executeTransmitSharedMemory: id=\(command.identifier) (0x\(String(command.identifier, radix: 16))) payloadLength=\(payload.count)")
        do {
            guard let name = payload.base64Decoded else {
                RLog("executeTransmitSharedMemory: ERROR - invalid name (base64 decode failed)")
                return "EBADF:Invalid name"
            }
            DLog("executeTransmitSharedMemory: shm name=\(name)")
            let data = try readPOSIXSharedMemory(named: name)
            DLog("executeTransmitSharedMemory: read \(data.count) bytes from shared memory")
            return handle(command: command, data: data, query: query)
        } catch SharedMemoryError.tooLarge {
            RLog("executeTransmitSharedMemory: ERROR - object is larger than \(maximumDataSize) bytes")
            return Self.dataTooLargeError
        } catch {
            // The reply is written to the PTY's input, so it must never contain error text,
            // which can quote attacker-chosen names. The real reason goes to the log only.
            RLog("executeTransmitSharedMemory: ERROR - \(error.localizedDescription)")
            return "EBADF:Failed to read shared memory"
        }
    }

    /// Reads a POSIX shared memory object and then unlinks and closes it.
    /// - Parameter name: The shm object name, with or without a leading "/".
    /// - Returns: The contents as `Data`.
    /// - Throws: A POSIX error if any step fails.
    func readPOSIXSharedMemory(named name: String) throws -> Data {
        let fd = FileManager.default.it_shmOpen(name, oflag: O_RDONLY, mode: 0)
        if fd == -1 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EINVAL)
        }

        var unlinkDone = false
        defer {
            if !unlinkDone {
                _ = shm_unlink(name)
            }
            _ = close(fd)
        }

        var st = stat()
        if fstat(fd, &st) == -1 {
            let err = errno
            _ = shm_unlink(name)
            unlinkDone = true
            throw POSIXError(POSIXErrorCode(rawValue: err) ?? .EINVAL)
        }

        let size = Int(st.st_size)
        if size > maximumDataSize {
            _ = shm_unlink(name)
            unlinkDone = true
            throw SharedMemoryError.tooLarge
        }
        if size == 0 {
            _ = shm_unlink(name)
            unlinkDone = true
            return Data()
        }

        let ptr = mmap(nil, size, PROT_READ, MAP_SHARED, fd, 0)
        if ptr == MAP_FAILED {
            let err = errno
            _ = shm_unlink(name)
            unlinkDone = true
            throw POSIXError(POSIXErrorCode(rawValue: err) ?? .EINVAL)
        }

        defer {
            _ = munmap(ptr, size)
        }

        let data = Data(bytes: ptr!, count: size)

        _ = shm_unlink(name)
        unlinkDone = true

        return data
    }
    // Removes control characters from a free-text status/error message before it
    // is embedded in a Kitty graphics protocol response. The response is written
    // to the PTY's input stream, so any attacker-influenced message (notably
    // error strings derived from NSError.localizedDescription, which can contain
    // a literal newline when the offending file path does) must not carry a
    // control character: a raw newline would be delivered to the shell as if
    // typed, allowing command injection. Error strings are fixed text, so
    // stripping shell metacharacters as title reports do is unnecessary here.
    private static func sanitizedResponseMessage(_ string: String) -> String {
        return (string as NSString).replacingControlCharactersWithSpace()
    }

    // The reply to a command that names both an image id (i=) and an image number (I=), which
    // kitty refuses whatever the action.
    private static let bothIdAndNumberError = "EINVAL:Must not specify both image id and image number"

    // Builds a reply in kitty's format: "i=<id>" when the image id is nonzero, then ",I=<number>"
    // when the image number is nonzero, then ",p=<placement>" when the placement id is nonzero,
    // then ",r=<frame>" when the frame number is nonzero (only replies to the animation commands
    // a=f and a=a pass one), then ";" and the message, all inside an APC sequence. The comma
    // before I=, p= and r= is written even when nothing comes before it, so a reply naming only a
    // number begins with a comma, as kitty's does. A command that names neither an image id nor
    // an image number gets no reply, because the reply arrives on the program's input and
    // nothing in it would tell the program which command it answers; this returns nil for such a
    // command.
    private static func response(identifier: UInt32,
                                 imageNumber: UInt32,
                                 placement: UInt32,
                                 frameNumber: UInt32 = 0,
                                 error: String?) -> String? {
        guard identifier != 0 || imageNumber != 0 else {
            return nil
        }
        var keys = ""
        if identifier != 0 {
            keys += "i=\(identifier)"
        }
        if imageNumber != 0 {
            keys += ",I=\(imageNumber)"
        }
        if placement != 0 {
            keys += ",p=\(placement)"
        }
        if frameNumber != 0 {
            keys += ",r=\(frameNumber)"
        }
        let message = error.map { sanitizedResponseMessage($0) } ?? "OK"
        return "\u{1B}_G" + keys + ";" + message + "\u{1B}\\"
    }

    func respondToTransmit(_ imageTransmission: KittyImageCommand.ImageTransmission,
                           error: String?) {
        DLog("respondToTransmit: id=\(imageTransmission.identifier) (0x\(String(imageTransmission.identifier, radix: 16))) more=\(imageTransmission.more) verbosity=\(imageTransmission.verbosity) error=\(String(describing: error))")
        if imageTransmission.more == .expectMore {
            // This is undocumented by the spec.
            DLog("respondToTransmit: more=expectMore, not sending response")
            return
        }
        switch imageTransmission.verbosity {
        case .normal:
            break
        case .query:
            if error == nil {
                DLog("respondToTransmit: verbosity=query with no error, NOT sending response")
                return
            }
        case .quiet:
            DLog("respondToTransmit: verbosity=quiet, NOT sending response (error would have been: \(String(describing: error)))")
            return
        }
        guard let message = Self.response(identifier: imageTransmission.identifier,
                                          imageNumber: imageTransmission.imageNumber,
                                          placement: imageTransmission.placement,
                                          error: error) else {
            DLog("respondToTransmit: the command names neither an image id nor an image number, NOT sending response")
            return
        }
        DLog("respondToTransmit: sending response: \(message)")
        delegate?.kittyImageControllerReport(message: message)
    }

    // MARK: - Display

    func executeDisplay(_ command: KittyImageCommand.ImageDisplay) {
        DLog("executeDisplay BEGIN - identifier=\(command.identifier) (0x\(String(command.identifier, radix: 16))) placement=\(command.placement) createUnicodePlaceholder=\(command.createUnicodePlaceholder) rows=\(command.r) cols=\(command.c) q=\(command.q)")
        DLog("executeDisplay: _images has \(_images.keys.count) images, keys=\(_images.keys.map { "0x\(String($0, radix: 16))" })")
        if command.identifier != 0 && command.number != 0 {
            RLog("executeDisplay: ERROR - both i and I specified")
            respondToDisplay(error: Self.bothIdAndNumberError,
                             identifier: command.identifier,
                             imageNumber: command.number,
                             placement: command.placement,
                             q: command.q)
            return
        }
        if command.identifier == 0 && command.number == 0 {
            // kitty displays nothing and sends no reply when a put names no image.
            DLog("executeDisplay: ignoring a put with neither an image id nor an image number")
            return
        }
        if let error = Self.virtualPlacementParentError(command) {
            // kitty refuses a virtual placement that names a parent image before it looks for the
            // image.
            RLog("executeDisplay: ERROR - virtual placement cannot have parent")
            respondToDisplay(error: error,
                             identifier: command.identifier,
                             imageNumber: command.number,
                             placement: command.placement,
                             q: command.q)
            return
        }
        // kitty's reply when no image has the id or number the command names.
        let notFoundError = "ENOENT:Put command refers to non-existent image with id: \(command.identifier) and number: \(command.number)"
        if command.identifier != 0 {
            // The spec alludes to multiple images having the same ID but doesn't say what to do
            // when you try to display that ID ("Delete newest image with the specified number…")
            if let image = _images[UInt64(command.identifier)] {
                DLog("executeDisplay: found image for identifier=\(command.identifier) (0x\(String(command.identifier, radix: 16))), imageSize=\(image.image.value?.size ?? .zero)")
                let displayError = executeDisplay(command, image: image)
                DLog("executeDisplay: executeDisplay(command, image:) returned error=\(String(describing: displayError))")
                respondToDisplay(error: displayError,
                                 identifier: command.identifier,
                                 imageNumber: 0,
                                 placement: command.placement,
                                 q: command.q)
            } else {
                RLog("executeDisplay: NO IMAGE FOUND for identifier=\(command.identifier) (0x\(String(command.identifier, radix: 16))) - available keys: \(_images.keys.map { "0x\(String($0, radix: 16))" })")
                respondToDisplay(error: notFoundError,
                                 identifier: command.identifier,
                                 imageNumber: 0,
                                 placement: command.placement,
                                 q: command.q)
            }
        } else if command.number != 0 {
            // The image is named by its number (I=). Several images can have the same number, and the
            // newest of them is meant. An image sent with a number and no id was given an id when it
            // was transmitted, and the reply to a successful put names that id so the program can
            // learn it. As in kitty, the reply to a put that fails names only the number.
            if let newestKey = newestImageKey(withNumber: command.number), let image = _images[newestKey] {
                DLog("executeDisplay: found image for number=\(command.number) under key=0x\(String(newestKey, radix: 16))")
                let displayError = executeDisplay(command, image: image)
                DLog("executeDisplay: executeDisplay(command, image:) returned error=\(String(describing: displayError))")
                respondToDisplay(error: displayError,
                                 identifier: displayError == nil ? image.metadata.identifier : 0,
                                 imageNumber: command.number,
                                 placement: command.placement,
                                 q: command.q)
            } else {
                RLog("executeDisplay: NO IMAGE FOUND for number=\(command.number)")
                respondToDisplay(error: notFoundError,
                                 identifier: 0,
                                 imageNumber: command.number,
                                 placement: command.placement,
                                 q: command.q)
            }
        }
        DLog("executeDisplay END")
    }

    // The key of the newest image with the given image number, or nil if no image has it.
    private func newestImageKey(withNumber number: UInt32) -> UInt64? {
        var newest: (key: UInt64, sequence: Int)?
        for key in _images.keys {
            guard let image = _images.peek(key), image.metadata.imageNumber == number else {
                continue
            }
            if let current = newest, current.sequence >= image.sequence {
                continue
            }
            newest = (key, image.sequence)
        }
        return newest?.key
    }

    // kitty refuses a put that creates a virtual placement (U=1) and names a parent image (a
    // nonzero P=). A Q= without a P= is ignored, so it does not count.
    private static func virtualPlacementParentError(_ command: KittyImageCommand.ImageDisplay) -> String? {
        guard command.createUnicodePlaceholder == .createPlaceholder,
              let parentImage = command.parentImageIdentifier,
              parentImage != 0 else {
            return nil
        }
        return "EINVAL:Put command creating a virtual placement cannot refer to a parent"
    }

    private enum ParentLookup {
        case found(placementId: UInt32)
        case failed(error: String)
    }

    // Finds the parent of a relative placement as kitty does: the parent image (P=) must exist and
    // have at least one placement, and when Q= is nonzero the parent image must have a placement
    // with that id. With no Q=, or Q=0, the placement is relative to one of the parent image's
    // placements; kitty takes the first in its own unordered table, and this function takes the
    // newest, which is the one that the pair of image id and placement id resolves to when the
    // placement is drawn.
    private func parentLookup(parentImage: UInt32, parentPlacement: UInt32) -> ParentLookup {
        guard _images.peek(UInt64(parentImage)) != nil else {
            return .failed(error: "ENOPARENT:Put command refers to a parent image with id: \(parentImage) that does not exist")
        }
        guard let newest = placements.last(where: { $0.image.metadata.identifier == parentImage }) else {
            return .failed(error: "ENOPARENT:Put command refers to a parent image with id: \(parentImage) that has no placements")
        }
        if parentPlacement == 0 {
            return .found(placementId: newest.placementId)
        }
        guard finder(imageId: parentImage, placementId: parentPlacement) != nil else {
            return .failed(error: "ENOPARENT:Put command refers to a parent image placement with id: \(parentImage) and placement id: \(parentPlacement) that does not exist")
        }
        return .found(placementId: parentPlacement)
    }

    private func executeDisplay(_ command: KittyImageCommand.ImageDisplay,
                                image: Image) -> String? {
        DLog("executeDisplay(image) BEGIN - imageID=\(image.metadata.identifier) (0x\(String(image.metadata.identifier, radix: 16))) placementID=\(command.placement) virtual=\(command.createUnicodePlaceholder == .createPlaceholder) imageSize=\(image.image.value?.size ?? .zero)")
        guard let delegate else {
            DLog("executeDisplay(image): ERROR - no delegate")
            return "Client unavailable"
        }
        let pixelOffset: NSPoint? =
            if command.X > 0 || command.Y > 0 {
                NSPoint(x: CGFloat(command.X), y: CGFloat(command.Y))
            } else {
                nil
            }
        // The source crop is resolved against the image present at display time and stored in pixels;
        // it is not re-resolved on retransmit.
        let sourceRect: NSRect? =
            if command.x > 0 || command.y > 0 || command.w > 0 || command.h > 0 {
                if let image = image.image.value {
                    NSRect(x: CGFloat(command.x),
                           y: CGFloat(command.y),
                           width: command.w > 0 ? CGFloat(command.w) : (image.size.width - CGFloat(command.x)),
                           height: command.h > 0 ? CGFloat(command.h) : (image.size.height - CGFloat(command.y)))
                } else {
                    NSRect(origin: .init(x: CGFloat(command.x), y: CGFloat(command.y)),
                           size: .init(width: 1.0, height: 1.0))
                }
            } else {
                nil
            }
        let virtual = command.createUnicodePlaceholder == .createPlaceholder
        DLog("executeDisplay(image): virtual=\(virtual) pixelOffset=\(String(describing: pixelOffset)) sourceRect=\(String(describing: sourceRect))")
        if let error = Self.virtualPlacementParentError(command) {
            RLog("executeDisplay(image): ERROR - virtual placement cannot have parent")
            return error
        }
        let cursorCoord = delegate.kittyImageControllerCursorCoord()
        // A placement is relative when it names a parent image with a nonzero P=. kitty ignores
        // Q= without P=, and P=0 means no parent.
        let origin: Placement.Origin
        if let parentImage = command.parentImageIdentifier, parentImage != 0 {
            switch parentLookup(parentImage: parentImage, parentPlacement: command.parentPlacement ?? 0) {
            case .failed(let error):
                RLog("executeDisplay(image): ERROR - \(error)")
                return error
            case .found(let parentPlacementId):
                if parentImage == image.metadata.identifier &&
                    command.placement != 0 &&
                    parentPlacementId == command.placement {
                    // The new placement would replace the placement it names as its parent.
                    RLog("executeDisplay(image): ERROR - placement is its own parent")
                    return "EINVAL:Put command refers to itself as its own parent"
                }
                origin = .relative(parentPlacementIdentifier: parentPlacementId,
                                   parentImageIdentifier: parentImage,
                                   displacement: Placement.Displacement(x: command.H, y: command.V))
            }
        } else {
            origin = .absolute(cursorCoord)
        }
        DLog("executeDisplay(image): origin=\(origin) cursorCoord=(\(cursorCoord.x), \(cursorCoord.y))")
        let placement = Placement(image: image,
                                  placementId: command.placement,
                                  origin: origin,
                                  pixelOffset: pixelOffset,
                                  sourceRect: sourceRect,
                                  rows: command.r > 0 ? command.r : nil,
                                  columns: command.c > 0 ? command.c : nil,
                                  zIndex: command.z,
                                  virtual: virtual)
        if addingFormsCycle(placement: placement) {
            RLog("executeDisplay(image): ERROR - adding would form cycle")
            return "ECYCLE:This parent reference creates a cycle"
        }
        if placement.virtual {
            // Virtual placements are resolved purely by (imageID, placementID) at draw time,
            // with no screen position, so a new one supersedes any existing virtual placement
            // with the same pair, even when the placement id is the default of 0. Without this,
            // retransmitting an image under a reused id and displaying it leaves the old placement
            // behind, and the placeholder finder returns that stale (oldest) placement instead of
            // the newly transmitted image. Issue 13028.
            let removedCount = placements.count
            placements.removeAll {
                $0.virtual &&
                $0.placementId == command.placement &&
                $0.image.metadata.identifier == placement.image.metadata.identifier
            }
            let actuallyRemoved = removedCount - placements.count
            if actuallyRemoved > 0 {
                DLog("executeDisplay(image): superseded \(actuallyRemoved) existing virtual placements with imageID=\(placement.image.metadata.identifier) placementId=\(command.placement)")
            }
        } else if command.placement != 0 {
            // Placement ids are unique per image, not globally, so only supersede a prior placement
            // of the same image; a different image reusing this placement id is a distinct placement.
            let removedCount = placements.count
            placements.removeAll {
                $0.placementId == command.placement &&
                $0.image.metadata.identifier == placement.image.metadata.identifier
            }
            let actuallyRemoved = removedCount - placements.count
            if actuallyRemoved > 0 {
                DLog("executeDisplay(image): removed \(actuallyRemoved) existing placements with imageID=\(placement.image.metadata.identifier) placementId=\(command.placement)")
            }
        }
        DLog("executeDisplay(image): appending placement - imageID=\(placement.image.metadata.identifier) (0x\(String(placement.image.metadata.identifier, radix: 16))) placementID=\(placement.placementId) virtual=\(placement.virtual) rows=\(String(describing: placement.rows)) columns=\(String(describing: placement.columns)) zIndex=\(placement.zIndex)")
        placements.append(placement)
        DLog("executeDisplay(image): total placements now \(placements.count), calling kittyImageControllerPlacementsDidChange")
        delegate.kittyImageControllerPlacementsDidChange()
        switch command.cursorMovementPolicy {
        case .doNotMoveCursor:
            DLog("executeDisplay(image): cursorMovementPolicy=doNotMoveCursor")
            break
        case .moveCursorToAfterImage:
            DLog("executeDisplay(image): cursorMovementPolicy=moveCursorToAfterImage parentPlacement=\(String(describing: placement.parentPlacementIdentifier)) virtual=\(placement.virtual)")
            if placement.parentPlacementIdentifier == nil && !placement.virtual {
                // Since a relative placement gets its position specified based on another placement,
                // instead of the cursor, the cursor must not move after a relative position,
                // regardless of the value of the C key to control cursor movement.
                //
                // It is not written in the spec, but I assume you don't move the cursor for virtual
                // placements either as that doesn't make any sense.
                let cellSize = delegate.kittyImageControllerCellSize()
                if let rect = placement.absRect(cellSize: cellSize, finder: finder) {
                    DLog("executeDisplay(image): moving cursor by dx=\(rect.width) dy=\(rect.height)")
                    delegate.kittyImageControllerMoveCursor(dx: Int(rect.width),
                                                            dy: Int(rect.height))
                }
            }
        }
        DLog("executeDisplay(image) END - success")
        return nil
    }

    private func addingFormsCycle(placement: Placement) -> Bool {
        // Parents resolve by (imageId, placementId) with newest-wins (see indexOfPlacement). Once this
        // placement is appended it becomes the newest of its own pair, so ANY ancestry chain that
        // reaches its pair will resolve back to it. Therefore, walk the parent chain by pair and
        // report a cycle if it reaches this placement's own pair. This correctly catches both the
        // direct self-parent case (P/Q naming this placement's pair) and the indirect case where a
        // chain loops through the pair this placement is about to become the newest of. Comparing by
        // resolved index instead would miss these, because the new placement is not in the array yet.
        let selfImageId = placement.image.metadata.identifier
        let selfPlacementId = placement.placementId
        guard var currentImageId = placement.parentImageIdentifier,
              var currentPlacementId = placement.parentPlacementIdentifier else {
            return false
        }
        // The existing placements are acyclic (this check runs before every insert), so the walk
        // terminates; bound it by the placement count as defense against a corrupted chain.
        for _ in 0...placements.count {
            if currentImageId == selfImageId && currentPlacementId == selfPlacementId {
                return true
            }
            guard let parent = finder(imageId: currentImageId, placementId: currentPlacementId),
                  let nextImageId = parent.parentImageIdentifier,
                  let nextPlacementId = parent.parentPlacementIdentifier else {
                return false
            }
            currentImageId = nextImageId
            currentPlacementId = nextPlacementId
        }
        return true
    }

    // Replies to a command whose quiet key (q=) was parsed as a number: a put, a delete or an
    // animation command. kitty treats every q= above 1 as q=2, which asks for no reply at all.
    private func respondToDisplay(error: String?,
                                  identifier: UInt32,
                                  imageNumber: UInt32,
                                  placement: UInt32,
                                  frameNumber: UInt32 = 0,
                                  q: UInt32) {
        DLog("respondToDisplay: identifier=\(identifier) (0x\(String(identifier, radix: 16))) imageNumber=\(imageNumber) placement=\(placement) q=\(q) error=\(String(describing: error))")
        if q >= 2 {
            DLog("respondToDisplay: q>=2 (quiet), NOT sending response (error would have been: \(String(describing: error)))")
            return
        }
        if q == 1 && error == nil {
            DLog("respondToDisplay: q=1 and no error, NOT sending response")
            return
        }
        guard let message = Self.response(identifier: identifier,
                                          imageNumber: imageNumber,
                                          placement: placement,
                                          frameNumber: frameNumber,
                                          error: error) else {
            DLog("respondToDisplay: the command names neither an image id nor an image number, NOT sending response")
            return
        }
        DLog("respondToDisplay: sending response: \(message)")
        delegate?.kittyImageControllerReport(message: message)
    }

    // Animation is not implemented. These three commands are checked as kitty checks them before
    // it changes an image's frames, so a program gets kitty's reply when it names no image, names
    // both an id and a number, or names an image that does not exist.

    func executeLoadAnimationFrame(_ command: KittyImageCommand.AnimationFrameLoading) {
        guard animationCommandNamesAnImage(identifier: command.identifier,
                                           number: command.number,
                                           placement: command.placement,
                                           frameNumber: command.r,
                                           q: command.q) else {
            return
        }
        DLog("executeLoadAnimationFrame: animation is not supported")
    }

    func executeComposeAnimationFrame(_ command: KittyImageCommand.AnimationFrameComposition) {
        // kitty names the frame number (r=) only in replies to a=f and a=a, so none is passed.
        guard animationCommandNamesAnImage(identifier: command.identifier,
                                           number: command.number,
                                           placement: command.placement,
                                           frameNumber: 0,
                                           q: command.q) else {
            return
        }
        DLog("executeComposeAnimationFrame: animation is not supported")
    }

    func executeControlAnimation(_ command: KittyImageCommand.AnimationControl) {
        // kitty sends no reply to an animation control command that names an existing image.
        guard animationCommandNamesAnImage(identifier: command.identifier,
                                           number: command.number,
                                           placement: command.placement,
                                           frameNumber: command.r,
                                           q: command.q) else {
            return
        }
        DLog("executeControlAnimation: animation is not supported")
    }

    // Whether an animation command names an image that exists. A command that names neither an
    // image id nor an image number is ignored without a reply. One that names both, or names an
    // image that does not exist, is refused with kitty's reply. frameNumber is the r= key that
    // kitty writes in replies to a=f and a=a.
    private func animationCommandNamesAnImage(identifier: UInt32,
                                              number: UInt32,
                                              placement: UInt32,
                                              frameNumber: UInt32,
                                              q: UInt32) -> Bool {
        if identifier != 0 && number != 0 {
            RLog("animationCommandNamesAnImage: ERROR - both i and I specified")
            respondToDisplay(error: Self.bothIdAndNumberError,
                             identifier: identifier,
                             imageNumber: number,
                             placement: placement,
                             frameNumber: frameNumber,
                             q: q)
            return false
        }
        if identifier == 0 && number == 0 {
            DLog("animationCommandNamesAnImage: ignoring an animation command with neither an image id nor an image number")
            return false
        }
        let exists =
            if identifier != 0 {
                _images.peek(UInt64(identifier)) != nil
            } else {
                newestImageKey(withNumber: number) != nil
            }
        guard exists else {
            RLog("animationCommandNamesAnImage: ERROR - no image with id \(identifier) or number \(number)")
            respondToDisplay(error: "ENOENT:Animation command refers to non-existent image with id: \(identifier) and number: \(number)",
                             identifier: identifier,
                             imageNumber: number,
                             placement: placement,
                             frameNumber: frameNumber,
                             q: q)
            return false
        }
        return true
    }

    // The index of the placement identified by (imageId, placementId). The pair is NOT unique: two
    // non-virtual placements of one image with the default placement id 0 can coexist (displaying an
    // image twice with no p= is normal). When ambiguous, prefer the most recently created placement.
    private func indexOfPlacement(imageId: UInt32, placementId: UInt32) -> Int? {
        return placements.lastIndex { candidate in
            candidate.placementId == placementId && candidate.image.metadata.identifier == imageId
        }
    }

    private func finder(imageId: UInt32, placementId: UInt32) -> Placement? {
        guard let index = indexOfPlacement(imageId: imageId, placementId: placementId) else {
            return nil
        }
        return placements[index]
    }

    func executeDeleteImage(_ command: KittyImageCommand.DeleteImage) {
        guard let delegate else {
            return
        }
        if command.imageId != 0 && command.I != 0 {
            // kitty refuses every command that names both an image id and an image number. A
            // delete command otherwise never gets a reply.
            RLog("executeDeleteImage: ERROR - both i and I specified")
            respondToDisplay(error: Self.bothIdAndNumberError,
                             identifier: command.imageId,
                             imageNumber: command.I,
                             placement: command.placementId,
                             q: command.q)
            return
        }
        DLog("executeDeleteImage: d='\(command.d)' imageId=\(command.imageId) placementId=\(command.placementId) current placements=\(placements.count)")
        let count = placements.count
        switch command.d {
        case "":
            // Delete all images visible on the screen
            // I don't know if the spec means all images or all images in the mutable area. And I
            // don't know if dangling placements are allowed.
            // I'll make the simplifying assumption that it is all images and placements.
            DLog("executeDeleteImage: case '' - deleting ALL images and placements")
            _images.removeAll()
            placements = []

        case "a", "A":
            // Delete all placements visible on screen
            DLog("executeDeleteImage: case 'a/A' - deleting all placements")
            removePlacements(where: { _ in true })

        case "i", "I":
            // Delete all images with the specified id, specified using the i key. If you specify a
            // p key for the placement id as well, then only the placement with the specified image
            // id and placement id will be deleted.
            // i=0 addresses id-less images, which live under lastImageKey (their metadata identifier
            // is 0, not their storage key).
            let key = command.imageId == 0 ? Self.lastImageKey : UInt64(command.imageId)
            if command.placementId != 0 {
                let matcher = matchesImage(underKey: key)
                removePlacements { command.placementId == $0.placementId && matcher($0) }
            } else {
                // I assume you have to remove dangingling placements, but the spec is silent.
                removeImage(key, placements: true, notify: false)
            }

        case "n", "N":
            // Delete newest image with the specified number, specified using the I key. If you
            // specify a p key for the placement id as well, then only the placement with the 
            // specified number and placement id will be deleted.
            let candidates = _images.keys.filter {
                _images.peek($0)?.metadata.imageNumber == command.I
            }
            let identifier = candidates.max { lhs, rhs in
                _images.peek(lhs)!.sequence < _images.peek(rhs)!.sequence
            }
            if let identifier {
                if command.placementId == 0 {
                    removeImage(identifier, placements: true, notify: false)
                } else {
                    let matcher = matchesImage(underKey: identifier)
                    removePlacements { command.placementId == $0.placementId && matcher($0) }
                }
            }

        case "c", "C":
            // Delete all placements that intersect with the current cursor position.
            let cursorCoord = delegate.kittyImageControllerCursorCoord()
            let cellSize = delegate.kittyImageControllerCellSize()
            removePlacements { placement in
                placement.intersects(coord: cursorCoord, cellSize: cellSize, finder: self.finder(imageId:placementId:))
            }

        case "f", "F":
            // Delete animation frames.
            // TODO
            break

        case "p", "P":
            // Delete all placements that intersect a specific cell, the cell is specified using the x and y keys
            let offset = delegate.kittyImageControllerScreenAbsLine()
            let coord = VT100GridAbsCoord(x: Int32(clamping: command.x) - 1,
                                          y: Int64(command.y) - 1 + offset)
            let cellSize = delegate.kittyImageControllerCellSize()
            removePlacements { placement in
                placement.intersects(coord: coord, cellSize: cellSize, finder: self.finder(imageId:placementId:))
            }

        case "q", "Q":
            // Delete all placements that intersect a specific cell having a specific z-index. 
            // The cell and z-index is specified using the x, y and z keys.
            let offset = delegate.kittyImageControllerScreenAbsLine()
            // Like d=p, x and y are cursor positions, so x=1,y=1 is the top-left cell.
            let coord = VT100GridAbsCoord(x: Int32(clamping: command.x) - 1,
                                          y: Int64(command.y) - 1 + offset)
            let cellSize = delegate.kittyImageControllerCellSize()

            removePlacements { placement in
                placement.zIndex == command.z && placement.intersects(coord: coord, cellSize: cellSize, finder: self.finder(imageId:placementId:))
            }

        case "r", "R":
            // Delete all images whose id is greater than or equal to the value of the x key and
            // less than or equal to the value of the y (added in kitty version 0.33.0).
            let imagesToRemove = _images.keys.filter { key in
                key >= command.x && key <= command.y
            }
            for id in imagesToRemove {
                // I don't know if this is supposed to remove placements as well, but it seems as though
                // it should.
                removeImage(UInt64(id), placements: true, notify: false)
            }

        case "x", "X":
            // Delete all placements that intersect the specified column, specified using the x key.
            let cellSize = delegate.kittyImageControllerCellSize()
            removePlacements { placement in
                placement.intersects(column: Int32(clamping: command.x) - 1, cellSize: cellSize, finder: self.finder(imageId:placementId:))
            }

        case "y", "Y":
            // Delete all placements that intersect the specified row, specified using the y key.
            let offset = delegate.kittyImageControllerScreenAbsLine()
            let cellSize = delegate.kittyImageControllerCellSize()
            removePlacements { placement in
                placement.intersects(row: Int64(command.y) - 1 + offset, cellSize: cellSize, finder: self.finder(imageId:placementId:))
            }

        case "z", "Z":
            // Delete all placements that have the specified z-index, specified using the z key.
            removePlacements { placement in
                placement.zIndex == command.z
            }

        default:
            // Undocumented
            RLog("executeDeleteImage: unrecognized delete command '\(command.d)'")
            break
        }

        DLog("executeDeleteImage: finished, placements changed from \(count) to \(placements.count)")
        if placements.count != count {
            delegate.kittyImageControllerPlacementsDidChange()
        }
    }

    private func removePlacements(where test: (Placement) -> Bool) {
        var closure = placements.indexes(where: test)
        // Deleting a placement also deletes the relative placements that refer to it, transitively
        // (kitty spec). Without this, an orphaned child lingers in the array holding its bitmap alive,
        // and because placements are freely re-created it could resurrect if a new placement later
        // reused its parent's key. Cascade to a child only when its ACTUAL resolved parent (the one
        // indexOfPlacement/finder would pick) is being removed, not merely when some placement with
        // the parent's (imageId, placementId) pair is: that pair is not unique (two non-virtual p=0
        // placements of one image can coexist), so key-matching would wrongly delete a child that is
        // positioned relative to the other, still-present placement. Iterate to a fixed point.
        var frontierChanged = true
        while frontierChanged {
            frontierChanged = false
            for index in placements.indices where !closure.contains(index) {
                guard let parentImageId = placements[index].parentImageIdentifier,
                      let parentPlacementId = placements[index].parentPlacementIdentifier,
                      let parentIndex = indexOfPlacement(imageId: parentImageId, placementId: parentPlacementId) else {
                    continue
                }
                if closure.contains(parentIndex) {
                    closure.insert(index)
                    frontierChanged = true
                }
            }
        }
        DLog("removePlacements: removing \(closure.count) placements at indexes \(closure)")
        for i in closure {
            let p = placements[i]
            DLog("  removing: imageID=\(p.image.metadata.identifier) (0x\(String(p.image.metadata.identifier, radix: 16))) placementID=\(p.placementId) virtual=\(p.virtual)")
        }
        placements.remove(at: closure)
        DLog("removePlacements: total placements now \(placements.count)")
    }

    // A predicate matching placements of the image stored under `key`. The shared lastImageKey slot is
    // occupied by whichever id-less image was transmitted most recently; match that occupant by its
    // unique id so earlier id-less images' still-live placements are not swept up (mirrors the
    // eviction path). For a real image id, match by the placement's storage key. Capture this before
    // deleting the image from the cache, since it reads the current occupant.
    private func matchesImage(underKey key: UInt64) -> (Placement) -> Bool {
        if key == Self.lastImageKey {
            let uniqueId = _images.peek(key)?.uniqueId
            return { $0.image.uniqueId == uniqueId }
        }
        return { $0.imageKey == key }
    }

    private func removeImage(_ id: UInt64, placements removePlacements: Bool, notify: Bool) {
        DLog("removeImage: id=\(id) (0x\(String(id, radix: 16))) removePlacements=\(removePlacements) notify=\(notify)")
        let matcher = matchesImage(underKey: id)
        _images.delete(forKey: id)
        if removePlacements {
            self.removePlacements(where: matcher)
            if notify {
                delegate?.kittyImageControllerPlacementsDidChange()
            }
        }
    }

    @objc(draws)
    func draws() -> [iTermKittyImageDraw] {
        guard let delegate else {
            DLog("draws(): no delegate, returning empty array")
            return []
        }
        let cellSize = delegate.kittyImageControllerCellSize()
        DLog("draws(): cellSize=\(cellSize), placements.count=\(placements.count)")
        if gDebugLogging.boolValue {
            for (index, placement) in placements.enumerated() {
                DLog("draws(): placement[\(index)]: imageID=\(placement.image.metadata.identifier) (0x\(String(placement.image.metadata.identifier, radix: 16))) placementID=\(placement.placementId) virtual=\(placement.virtual) rows=\(String(describing: placement.rows)) columns=\(String(describing: placement.columns))")
            }
        }
        let result = placements.filter { candidate in
            guard candidate.pixelRect(cellSize: cellSize, finder: finder(imageId:placementId:)) != nil else {
                DLog("draws(): filtering out placement with nil pixelRect: imageID=\(candidate.image.metadata.identifier)")
                return false
            }
            return true
        }.compactMap { placement in
            return iTermKittyImageDraw(placement: placement, cellSize: cellSize, finder: finder)
        }.sorted { lhs, rhs in
            lhs.zIndex < rhs.zIndex
        }
        DLog("draws(): returning \(result.count) draws")
        if gDebugLogging.boolValue {
            for (index, draw) in result.enumerated() {
                DLog("draws(): result[\(index)]: \(draw)")
            }
        }
        return result
    }
}

// Describes a drawing operation the main thread should perform. In the case of virtual placements,
// it simply provides the linkage to the image while the location to draw is given by Unicode
// placeholders.
@objc
class iTermKittyImageDraw: NSObject {
    @objc var destinationFrame: NSRect
    @objc var sourceFrame: NSRect
    @objc var image: iTermImage
    @objc var index: UInt
    @objc var zIndex: Int32
    @objc var virtual: Bool
    @objc var placementID: UInt32
    @objc var imageID: UInt32
    @objc var placementSize: VT100GridSize
    @objc var imageUniqueID: UUID

    fileprivate init?(placement: KittyImageController.Placement,
                      cellSize: NSSize,
                      finder: KittyImageController.Placement.PlacementFinder) {
        guard let destinationFrame = placement.pixelRect(cellSize: cellSize, finder: finder) else {
            return nil
        }
        guard let image = placement.image.image.value else {
            return nil
        }
        self.imageUniqueID = placement.image.uniqueId
        self.virtual = placement.virtual
        self.placementID = placement.placementId
        self.imageID = placement.image.metadata.identifier
        self.destinationFrame = destinationFrame
        // Size in pixels
        let pixelSize = image.size
        // Size in physical units (i.e., NSImage.size, which is pixel size divided by DPI or whatever)
        let physicalSize = image.scaledSize
        // Multiply by this to convert pixels to physical size.
        let pxToPhys = physicalSize.multiplied(by: pixelSize.inverted)
        // sourceFrame is in physical units.
        sourceFrame = if let sourceRect = placement.sourceRect {
            NSRect(x: sourceRect.origin.x * pxToPhys.width,
                   y: sourceRect.origin.y * pxToPhys.height,
                   width: sourceRect.width * pxToPhys.width,
                   height: sourceRect.height * pxToPhys.height).flipped(in: physicalSize.height)
        } else {
            NSRect(origin: .zero,
                   size: image.scaledSize)
        }
        self.image = image
        self.index = 0
        self.zIndex = placement.zIndex
        placementSize = VT100GridSize(width: Int32(clamping: placement.columns ?? 0),
                                      height: Int32(clamping: placement.rows ?? 0))
    }

    @objc
    func gridRect(cellSize: NSSize) -> VT100GridRect {
        let origin = VT100GridCoord(x: Int32(clamping: floor(destinationFrame.origin.x / cellSize.width)),
                                    y: Int32(clamping: floor(destinationFrame.origin.y / cellSize.height)))
        return VT100GridRect(origin: origin,
                             size: VT100GridSize(width: Int32(clamping: ceil(destinationFrame.maxX / cellSize.width)),
                                                 height: Int32(clamping: ceil(destinationFrame.maxY / cellSize.height))))
    }
}

extension iTermKittyImageDraw {
    override var description: String {
        return "<iTermKittyImageDraw: \(it_addressString) dest=\(destinationFrame) source=\(sourceFrame) index=\(index) zIndex=\(zIndex) virtual=\(virtual) placement=\(placementID) image=\(imageID) placementSize=\(placementSize) imageUniqueID=\(imageUniqueID)>"
    }
}
