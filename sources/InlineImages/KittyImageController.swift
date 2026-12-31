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
    // Moves the cursor dx columns right and dy rows down after a put, as kitty's screen does: a
    // column past the right edge wraps to the next row and rows past the bottom of the scroll
    // region scroll it (see KittyCursorMove).
    func kittyImageControllerMoveCursor(dx: Int, dy: Int)
    // Note this size is in pixels, not points.
    func kittyImageControllerCellSize() -> NSSize
    func kittyImageControllerScreenAbsLine() -> Int64
    // The colors that images in an indexed color format (f=8 or f=16) are drawn with: the
    // session's color map, with the special colors at 248 to 255. It is read when such an image
    // loads, and again before a frame is drawn after a color may have changed. Without this
    // method every index is black.
    @objc optional func kittyImageControllerIndexedColorPalette() -> KittyIndexedColorPalette
    // Whether the session is known to be running on another machine, as shell integration or
    // the SSH integration reports it. A program there cannot mean a file, temporary file or
    // shared memory object on this machine, so those media are refused without being looked
    // at. Without this method the session is treated as local.
    @objc optional func kittyImageControllerSessionIsRemote() -> Bool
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

        // A sequence number for an image whose transmission is starting, so that it keeps its
        // place among images with the same number when the transmission succeeds.
        static func allocateSequence() -> Int {
            return autoincrement.allocate()
        }
        // Identifies this image's record in saved state, across launches. Unlike uniqueId, it is
        // restored with the image.
        var persistentId = UUID().uuidString
        // The generation of this image's record in saved state. The image's pixels, id and number
        // never change once it is stored, so the record is written once and reused by later saves.
        var encodingGeneration = iTermGenerationNext()
        var metadata: KittyImageCommand.ImageTransmission
        var rawData: Data?
        var decompressedData: Data?
        var image: ReferenceContainer<iTermImage?>
        // For an image in an indexed color format (f=8 or f=16), its index bytes, from which
        // `image` is made again when the palette changes. Every copy of this image shares it, as
        // they share `image`.
        var indexed: IndexedPixels?
        // The image's animation frames, once an animation command has given it any. Every copy
        // of this image shares it, as they share `image`.
        let animationSlot = AnimationSlot()
        // The bytes the image holds: its RGBA bitmap and, for an indexed image, its index bytes,
        // and for an animated image its frames.
        var cost: Int {
            guard let image = image.value else {
                return 0
            }
            return Int(image.size.width * image.size.height * 4) * image.images.count +
                (indexed?.indices.count ?? 0) +
                (animationSlot.animation?.byteCount ?? 0)
        }
        // The generation of the image's record in saved state, which changes when the pixels of
        // its root frame do.
        var effectiveEncodingGeneration: Int {
            return animationSlot.rootEncodingGeneration ?? encodingGeneration
        }
    }

    // The animation of an image, shared by every copy of the image. Images start without one, and
    // an animation command (a=f, a=a or a=c) gives the image one made from its pixels. `image`
    // then shows the animation's current frame.
    fileprivate final class AnimationSlot {
        var animation: KittyAnimation?
        // What animation control commands set while the image had no animation, applied when
        // the animation is made.
        var pendingControl: KittyAnimation.ControlKeys?
        // Identifies the bitmap that `image` holds once it shows a frame other than the one it
        // was transmitted with, so that a renderer that keeps a texture of it makes a new one.
        var renditionId: UUID?
        // Set when the root frame's pixels change, so that saved state is written again.
        var rootEncodingGeneration: Int?
    }

    // The pixels of an image in an indexed color format: one byte per pixel, an index into the
    // palette, or two, the index and then the alpha. `palette` is the palette the image's
    // current bitmap was made with, and `renditionId` identifies that bitmap, so that a renderer
    // that keeps a texture of the bitmap makes a new one when the bitmap is made again.
    fileprivate final class IndexedPixels {
        let indices: Data
        let width: UInt
        let height: UInt
        let hasAlpha: Bool
        var palette: KittyIndexedColorPalette
        var renditionId = UUID()

        init(indices: Data, width: UInt, height: UInt, hasAlpha: Bool, palette: KittyIndexedColorPalette) {
            self.indices = indices
            self.width = width
            self.height = height
            self.hasAlpha = hasAlpha
            self.palette = palette
        }
    }

    fileprivate struct Placement {
        var image: Image
        var placementId: UInt32

        // The placement id that commands address this placement by. As in kitty, a placement of
        // an image with no id has none: a p= key naming it is ignored, so it never replaces
        // another placement and a delete naming a placement id never matches it.
        var effectivePlacementId: UInt32 {
            return image.metadata.identifier != 0 ? placementId : 0
        }

        // Identifies this placement for as long as it exists. Values are never reused and grow in
        // the order placements are created, so they also give the creation order. A put that
        // replaces an existing placement keeps that placement's refId, so placements relative to
        // it stay attached to it.
        var refId: Int

        struct Displacement {
            var x: Int32
            var y: Int32
        }
        enum Origin {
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
            //
            // The parent is the placement that P and Q named when this placement was created,
            // identified by its refId. Later placements with the same image id and placement id do
            // not become the parent, as in kitty.
            case relative(parentRefId: Int, displacement: Displacement)
        }
        var origin: Origin
        // The cursor position when this placement was put. For an absolute placement it is also
        // the origin.
        var cursorAtPut: VT100GridAbsCoord
        var parentRefId: Int? {
            switch origin {
            case .absolute:
                nil
            case .relative(parentRefId: let parentRefId, displacement: _):
                parentRefId
            }
        }

        // The offset in pixels from the top left of the first cell (the X and Y keys), clamped to
        // the cell size at the time of the put and again each time the cell size changes.
        var pixelOffset: NSPoint
        // The part of the image shown, in the image's pixels from its top left: the x, y, w and h
        // keys clipped to the image as kitty clips them when the placement is made, and then
        // reduced by any clip from scrolling inside a scroll region. Its origin is not clipped,
        // so a rectangle that starts past the image's right or bottom edge has zero width or
        // height and nothing is drawn.
        var sourceRect: NSRect

        // Size in cells. If both are nonnil, stretch to fit. If exactly one is nonnil, pick the other
        // to maintain aspect ratio.
        var rows: UInt32?
        var columns: UInt32?

        // Negative values go beneath text.
        // Negative z-index values below INT32_MIN/2 (-1,073,741,824) will be drawn under cells with
        // non-default background colors.
        // Placements with the same z-index are drawn in the order their images were first
        // transmitted, and placements of one image in the order they were made.
        var zIndex: Int32

        // NOTE: Virtual placements can be deleted by a deletion command only when the d key is
        // equal to i, I, r, R, n or N. The key values a, c, p, q, x, y, z and their capital
        // variants never affect virtual placements because they do not have a physical location
        // on the screen
        var virtual: Bool

        // The number of rows at the top of this placement that were clipped away when it moved
        // up across the top of the screen while the whole screen scrolled. The clip moved its
        // start row down by that many rows, but placements positioned relative to it are placed
        // as if it had not moved. A clip at a scroll region's top is not counted: there, as in
        // kitty, the relative placements move down with the start row.
        var rowsClippedAtScreenTop: Int64 = 0

        // The X and Y offsets in pixels, limited, as kitty limits them, to one less than the cell's
        // width and height, so that the image starts inside its first cell.
        func cellOffset(cellSize: NSSize) -> NSPoint {
            return Self.clampedOffset(pixelOffset, cellSize: cellSize)
        }

        // `offset` limited to one less than the cell's width and height.
        static func clampedOffset(_ offset: NSPoint, cellSize: NSSize) -> NSPoint {
            return NSPoint(x: min(offset.x, max(0, cellSize.width - 1)),
                           y: min(offset.y, max(0, cellSize.height - 1)))
        }

        // The number of columns and rows the placement covers, counted from its first cell. This
        // is kitty's effective_num_cols and effective_num_rows (update_dest_rect in graphics.c),
        // used for moving the cursor, for deleting by position and for scrolling. A given c or r
        // is used as is, so the offset is not added to it. A missing one comes from the size of
        // the source rectangle: with neither, the source size plus the offset, rounded up to
        // whole cells; with only r (or only c), the given rows (or columns) plus the offset,
        // scaled by the source rectangle's aspect ratio. kitty adds the offset to the given rows
        // or columns here, where drawing subtracts it, so the two can differ by a cell; both
        // follow kitty. With only r and a source rectangle of no height, or only c and one of no
        // width, kitty divides by zero, with a result that depends on the CPU; this uses 0.
        func coveredCells(cellSize: NSSize) -> (columns: Int64, rows: Int64) {
            let offset = cellOffset(cellSize: cellSize)
            let sourceWidth = Double(sourceRect.width)
            let sourceHeight = Double(sourceRect.height)
            let cellWidth = Double(cellSize.width)
            let cellHeight = Double(cellSize.height)
            let columnCount: Double
            if let columns {
                columnCount = Double(columns)
            } else if let rows {
                let heightInPixels = cellHeight * Double(rows) + Double(offset.y)
                columnCount = sourceHeight > 0 ? ceil(heightInPixels * sourceWidth / sourceHeight / cellWidth) : 0
            } else {
                columnCount = ceil(floor(sourceWidth + Double(offset.x)) / cellWidth)
            }
            let rowCount: Double
            if let rows {
                rowCount = Double(rows)
            } else if let columns {
                let widthInPixels = cellWidth * Double(columns) + Double(offset.x)
                rowCount = sourceWidth > 0 ? ceil(widthInPixels * sourceHeight / sourceWidth / cellHeight) : 0
            } else {
                rowCount = ceil(floor(sourceHeight + Double(offset.y)) / cellHeight)
            }
            return (Self.cellCount(columnCount), Self.cellCount(rowCount))
        }

        // kitty keeps cell counts in 32-bit unsigned integers.
        private static func cellCount(_ value: Double) -> Int64 {
            guard value.isFinite, value > 0 else {
                return 0
            }
            return Int64(min(value, Double(UInt32.max)))
        }

        // The size in pixels at which the placement is drawn, as kitty's grman_update_layers
        // computes it. The image starts at the offset in its first cell. With r, it ends at the
        // bottom of the r rows; with c, at the right of the c columns. A missing dimension keeps
        // the source rectangle's aspect ratio, and with neither the image is drawn at the source
        // rectangle's own size.
        func drawnPixelSize(cellSize: NSSize) -> NSSize {
            let offset = cellOffset(cellSize: cellSize)
            let sourceWidth = sourceRect.width
            let sourceHeight = sourceRect.height
            let width: CGFloat
            let height: CGFloat
            if let rows {
                height = cellSize.height * CGFloat(rows) - offset.y
                if let columns {
                    width = cellSize.width * CGFloat(columns) - offset.x
                } else {
                    width = sourceHeight > 0 ? height * sourceWidth / sourceHeight : 0
                }
            } else {
                if let columns {
                    width = cellSize.width * CGFloat(columns) - offset.x
                } else {
                    width = sourceWidth
                }
                height = sourceWidth > 0 ? width * sourceHeight / sourceWidth : 0
            }
            return NSSize(width: max(0, width), height: max(0, height))
        }
    }

    // The cells that a rectangle in pixels covers, inclusive.
    private static func absRect(pixelRect: NSRect, cellSize: NSSize) -> VT100GridAbsCoordRange {
        return VT100GridAbsCoordRange(
            start: VT100GridAbsCoord(x: Int32(clamping: floor(pixelRect.minX / cellSize.width)),
                                     y: Int64(clamping: floor(pixelRect.minY / cellSize.height))),
            end: VT100GridAbsCoord(x: Int32(clamping: ceil(pixelRect.maxX / cellSize.width)),
                                   y: Int64(clamping: ceil(pixelRect.maxY / cellSize.height)) - 1))
    }

    private static func pixelRect(_ rect: NSRect, intersectsColumn column: Int32, cellSize: NSSize) -> Bool {
        let queryMin: CGFloat = CGFloat(column) * cellSize.width
        // Add in CGFloat: column + 1 traps for Int32.max, which a delete command can supply.
        let queryMax: CGFloat = (CGFloat(column) + 1) * cellSize.width
        return rect.xRange.overlaps(queryMin..<queryMax)
    }

    private static func pixelRect(_ rect: NSRect, intersectsRow row: Int64, cellSize: NSSize) -> Bool {
        let queryMin: CGFloat = CGFloat(row) * cellSize.height
        let queryMax: CGFloat = (CGFloat(row) + 1) * cellSize.height
        return rect.yRange.overlaps(queryMin..<queryMax)
    }

    // Stores state for multipart transmissions.
    // Note: decodedData stores already base64-decoded binary data, not the base64 string.
    // This allows senders to base64-encode each chunk independently (which may include
    // padding in non-final chunks) rather than requiring a single base64 stream.
    // A class, so that appending a chunk to decodedData does not copy the data so far, as it
    // would while a copy of a struct held it.
    private final class Accumulator {
        var transmission: KittyImageCommand.ImageTransmission
        var decodedData: Data
        // Whether a query began the transmission or interrupted it with a chunk that has m=1. In
        // either case kitty frees the image being loaded after the query, so the next chunk
        // refers to an image that no longer exists.
        var query: Bool
        // Whether the transmission's first chunk was a query, whose image kitty never keeps.
        var startedByQuery: Bool
        var display: KittyImageCommand.ImageDisplay?
        // What animation control commands sent during the transmission set. As in kitty, they
        // apply to the image being loaded.
        var pendingControl: KittyAnimation.ControlKeys?

        init(transmission: KittyImageCommand.ImageTransmission,
             decodedData: Data,
             query: Bool,
             startedByQuery: Bool,
             display: KittyImageCommand.ImageDisplay?) {
            self.transmission = transmission
            self.decodedData = decodedData
            self.query = query
            self.startedByQuery = startedByQuery
            self.display = display
        }
    }

    static let defaultImageCacheBudget = 320 * 1024 * 1024

    // Key -> Image. An image with an id is stored under its id. An image with no id gets a key of
    // its own above UInt32.max, so every stored bitmap is counted against the budget. Looking an
    // image up to display it counts as a use, so when the budget fills the images evicted are
    // those not displayed for longest. Scans over the whole cache (allocating an identifier,
    // finding an image by number) use peek so they don't count.
    //
    // Every placement belongs to a stored image: whenever an image leaves the store (a retransmit
    // under its id, eviction, a delete command, clear()), its placements are removed too, and so
    // are those that folds and portholes hold (see savedPlacementSets). As in
    // kitty, a placement positioned relative to a removed placement stays stored, though it cannot
    // be drawn, until draws() next builds the draw objects and removes it.
    private var _images: LRUDictionary<UInt64, Image>
    // The key the next image with no id is stored under.
    private var nextIdlessImageKey = UInt64(UInt32.max) + 1
    // The key of the most recently stored image with no id, which a=T displays. The image may
    // since have left the store.
    private var lastIdlessImageKey: UInt64?
    // Image id -> the number and sequence of an image whose data and placements were deleted when
    // a new transmission under its id started, and which has not been replaced yet. As in kitty,
    // a put naming it is told the image could not load its data, and the next transmission to
    // start forgets it. A transmission under its id that succeeds keeps its number and sequence.
    private var unloadedImages = [UInt32: (imageNumber: UInt32, sequence: Int)]()
    private var accumulator: Accumulator?
    // The pendingControl of the chunked transmission whose last chunk is being loaded, for the
    // image it makes.
    private var pendingControlOfTransmission: KittyAnimation.ControlKeys?
    // An animation frame for an image that exists, sent in chunks (a=f with m=1), whose later
    // chunks have not all arrived. The frame is stored when its last chunk arrives, which is when
    // kitty replies to a frame.
    private var frameLoad: FrameLoad?
    // refId -> Placement.
    private var placements = [Int: Placement]()
    // The refId the next new placement gets.
    private var nextRefId = 1
    // Image unique id -> the number of placements of that image.
    private var placementCountByImage = [UUID: Int]()
    // The draw objects built from the placements, or nil when a placement has changed since they
    // were built. draws() builds them when they are next read, which is about once per frame.
    private var cachedDraws: [iTermKittyImageDraw]?
    // The absolute line number of the oldest line still in the scrollback. A non-virtual placement
    // whose own rows (on the line where it was put) are all above it can never be seen again and
    // is removed when the draws are next built. Until then its image stays in the store and is
    // counted against the budget.
    private var firstRetainedAbsLine: Int64 = 0
    // The lowest line on which a non-virtual placement's own rows end. When the draws are next
    // built this is set again from the placements and the cell size at that time. It may be lower
    // than the true minimum after placements are removed, and higher after the cell size changes,
    // until then. Lines leaving the scrollback invalidate the draws only once they pass it.
    private var lowestPrunableBottomRow: Int64?

    // The palette that images in the indexed color formats are drawn with, as last read from the
    // delegate, or nil before it is first needed.
    private var indexedColorPalette: KittyIndexedColorPalette?
    // Whether a color the palette is made from may have changed since it was last read.
    private var indexedColorPaletteMayBeStale = false
    // Whether a palette read found colors different from the previous read, so the drawn indexed
    // images may be in old colors and the next frame must build the draws again.
    private var indexedImagesNeedRecolor = false
    // The number of images in the store that are in an indexed color format. Every change to
    // the store goes through storeImage(_:key:), deleteImage(forKey:) or deleteAllImages(),
    // which keep it exact.
    private(set) var storedIndexedImageCount = 0
    // Whether the cached draws show an image in an indexed color format.
    private var cachedDrawsShowIndexedImages = false

    // kitty refuses a relative placement with more than this many ancestors, and does not draw a
    // placement whose parents cannot be followed to an absolute placement in this many steps.
    private static let parentDepthLimit = 8

    // The most image data accepted from one transmission: decoded chunks, inflated zlib output, a
    // file or a shared-memory object. It is the image cache budget (kitty's own storage quota is
    // the same 320 MB), because an image whose data alone exceeds the whole budget could not be
    // kept. Without it a program could make iTerm2 hold unbounded data: chunks are accumulated
    // without limit and deflate expands up to about 1032:1.
    private let maximumDataSize: Int
    private static let dataTooLargeError = "ENOSPC:Image data exceeds the storage quota"

    // kitty's reply to the chunk of a chunked transmission that would take its data past the limit.
    private static let chunkedDataTooLargeError = "EFBIG:Too much data"

    // Set by continueChunkedTransmission(_:chunk:decodedPayload:query:) when the reply to the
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

    // Set by continueChunkedTransmission(_:chunk:decodedPayload:query:) when the command it
    // handled must get no reply and display nothing. executeTransmit clears it before handling
    // each command.
    private var replySuppressed = false

    // Set when handling a transmission removes placements. executeTransmit clears it before
    // handling each command and notifies the delegate once afterwards.
    private var placementsChangedByTransmission = false

    // Set by reallyExecuteTransmit(_:display:payload:decodedPayload:query:) when it refused the
    // command before reading its data: the image is too large, its format is unknown or its
    // size is zero. kitty answers such a command with its own keys, even when it is the first
    // chunk of a chunked upload. executeTransmit clears it before handling each command.
    private var refusedBeforeData = false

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
        return placements.values.contains { $0.image.metadata.identifier == imageID && $0.placementId == placementID }
    }

    // Whether the per-image placement counts hold exactly the number of stored placements of each
    // image, with no entry for an image that has none. Used by tests; read-only.
    var placementCountsAreExact: Bool {
        var actual = [UUID: Int]()
        for placement in placements.values {
            actual[placement.image.uniqueId, default: 0] += 1
        }
        return actual == placementCountByImage
    }

    // Test-only: called with the path of a file (t=f) or temporary file (t=t) after the path has
    // passed its checks and just before the file is opened, so a test can change the file system
    // at that moment. It is nil in production and nothing sets it from a command.
    var willOpenFileForTesting: ((String) -> Void)?

    // Test-only: called with the same path once the file is open and known to be a regular file,
    // and for a temporary file after it has been deleted, before the checks made after opening. It is nil in production and nothing sets it from a
    // command.
    var didOpenFileForTesting: ((String) -> Void)?

    // The number of times draws() built its draw objects from the placements.
    private(set) var drawsBuildCount = 0
    // The number of times the bitmap of an indexed image was made again for a new palette.
    private(set) var indexedImageRecolorCount = 0
    // The number of times the palette was read from the delegate.
    private(set) var indexedColorPaletteReadCount = 0
    // The number of times applyPendingIndexedColorChange() did more than check its counters.
    private(set) var indexedColorApplyWork = 0

    // Whether storedIndexedImageCount equals the number of indexed images in the store. Used by
    // tests; it examines every image.
    var indexedImageCountIsExact: Bool {
        return storedIndexedImageCount == _images.reduce(0) { count, entry in count + (entry.1.indexed != nil ? 1 : 0) }
    }
    // The number of placements examined while resolving the positions of relative placements.
    private(set) var parentResolutionWork = 0
    // The number of times an image's pixels were serialized for saved state.
    private(set) var imageRecordSerializationCount = 0
    // The persistent ids of stored images whose pixels could not be serialized for saved state.
    // They are left out of later saves, which would otherwise try again every time because no
    // record was written for them.
    private var unserializableImageIds = Set<String>()
    // Test-only: makes serializing the pixels of each image whose id it returns true for fail.
    // It is nil in production and nothing sets it from a command.
    var imageSerializationFailsForTesting: ((UInt32) -> Bool)?
    // Test-only: when set, replaces the value that saving is told for whether images with ids
    // and no saved placement are kept. It is nil in production and nothing sets it from a
    // command.
    var keepsUnplacedImagesWithIdsForTesting: Bool?
    // The number of images in the store.
    var storedImageCount: Int {
        return _images.keys.count
    }

    @objc(executeCommand:)
    func execute(command: KittyImageCommand) {
        DLog("execute(command:) BEGIN - category=\(command.category) action=\(command.action) payloadLength=\(command.payload.count)")
        // The payload is decoded here, once, as kitty decodes it: up to the first character that is
        // not part of base64. Transmissions use these bytes, and other commands ignore them.
        let decodedPayload = KittyBase64.decodedPrefix(command.payload)
        if case .featureQuery(let featureQuery) = command.category {
            // A feature query transmits nothing, so it is answered before anything else and
            // leaves an upload or an animation frame in progress alone, as in kitty.
            executeFeatureQuery(featureQuery)
            DLog("execute(command:) END - feature query")
            return
        }
        if continueFrameLoad(command, decodedPayload: decodedPayload) {
            DLog("execute(command:) END - the command was a chunk of an animation frame")
            return
        }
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
            executeLoadAnimationFrame(animationFrameLoading, decodedPayload: decodedPayload)
        case .animationFrameComposition(let animationFrameComposition):
            DLog("execute: .animationFrameComposition")
            executeComposeAnimationFrame(animationFrameComposition)
        case .animationControl(let animationControl):
            DLog("execute: .animationControl")
            executeControlAnimation(animationControl)
        case .deleteImage(let deleteImage):
            DLog("execute: .deleteImage - d='\(deleteImage.d)' imageId=\(deleteImage.imageId) placementId=\(deleteImage.placementId)")
            executeDeleteImage(deleteImage)
        case .featureQuery:
            // Answered above.
            break
        }
        DLog("execute(command:) END")
    }

    @objc
    func clear() {
        RLog("clear(): removing all images and \(placements.count) placements")
        deleteAllImages()
        lastIdlessImageKey = nil
        unloadedImages = [:]
        accumulator = nil
        frameLoad = nil
        hasRunningAnimations = false
        let hadPlacements = !placements.isEmpty
        removeAllPlacements()
        if hadPlacements {
            delegate?.kittyImageControllerPlacementsDidChange()
        }
    }

    // Called when lines leave the scrollback. `firstRetainedAbsLine` is the absolute line number
    // of the oldest line still in the scrollback. Placements above it are removed when the draws
    // are next built.
    @objc(scrollbackDidDropLinesWithFirstRetainedAbsLine:)
    func scrollbackDidDropLines(firstRetainedAbsLine: Int64) {
        self.firstRetainedAbsLine = firstRetainedAbsLine
        scrollbackLinesWritten?.prune(below: firstRetainedAbsLine)
        if let lowestPrunableBottomRow, lowestPrunableBottomRow < firstRetainedAbsLine {
            cachedDraws = nil
        }
    }

    // MARK: - Screen operations

    // The two switches below choose between behaviors where kitty and iTerm2 handle the text
    // differently.

    // ED 2 and RIS on the main screen. kitty discards the screen's text and deletes the
    // placements that reach the screen. iTerm2 moves the text into the scrollback instead. When
    // this is true the placements are deleted after the text has moved, so placements that moved
    // into the scrollback with their text stay there; when it is false they are deleted before,
    // as in kitty. In the alternate screen they are always deleted before.
    @objc static let placementsFollowErasedTextIntoHistory = true

    // ED 3 (CSI 3 J). kitty also erases the screen's text and deletes every placement. iTerm2
    // erases only the scrollback, so when this is true the placements on the screen stay on
    // their text, as they do for Edit > Clear Scrollback Buffer; when it is false ED 3 deletes
    // every placement first, as in kitty.
    @objc static let clearingScrollbackKeepsOnScreenPlacements = true

    // The number of times a scroll was applied to the placements. Used by tests to show that
    // scrolling costs nothing when no placement can move.
    private(set) var scrollCallCount = 0

    // The cell size in pixels, or nil when there is no delegate or the size is empty, in which
    // case no placement covers any row and positions cannot be compared.
    private var usableCellSize: NSSize? {
        guard let cellSize = delegate?.kittyImageControllerCellSize(),
              cellSize.width > 0, cellSize.height > 0 else {
            return nil
        }
        return cellSize
    }

    // The number of stored placements that are not virtual. Kept by store(_:cellSize:),
    // removeAllPlacements() and removePlacements(withRefIds:).
    private var nonVirtualPlacementCount = 0

    // Whether any placement could be moved by scrolling. Virtual placements never move.
    @objc var hasNonVirtualPlacements: Bool {
        return nonVirtualPlacementCount > 0
    }

    // Whether any placement is stored.
    @objc var hasPlacements: Bool {
        return !placements.isEmpty
    }

    // While this store's screen is not shown: the absolute line of the screen's first row when it
    // was hidden. Lines that enter the scrollback while the other screen is shown move the hidden
    // screen's rows down, though its text stays in place on that screen, so its placements must
    // move with them. That happens lazily, in catchUp(screenTop:).
    private var hiddenScreenTop: Int64?

    // Called when this store's screen stops being shown. `screenTop` is the absolute line of the
    // screen's first row.
    @objc(screenWasHiddenWithScreenTop:)
    func screenWasHidden(screenTop: Int64) {
        hiddenScreenTop = screenTop
        scrollbackLinesWritten?.close(at: screenTop)
    }

    // Called when this store's screen is shown again.
    @objc(screenWasShownWithScreenTop:)
    func screenWasShown(screenTop: Int64) {
        catchUp(screenTop: screenTop)
        hiddenScreenTop = nil
        scrollbackLinesWritten?.open(at: screenTop)
    }

    // The absolute lines of the shared scrollback that this store's screen wrote: the lines that
    // entered the scrollback while it was shown. Only the alternate screen's store keeps one (see
    // recordsScrollbackLinesItWrites): its lines go into the scrollback only when the user asked
    // for it, and every other scrollback line is the main screen's. It lets Unicode placeholder
    // cells on those lines be looked up in the store whose image ids they name. Like the
    // placements, it moves with lines that are removed or replaced. Unlike them, it also moves
    // with the text when the text is rewrapped for a new width, because Unicode placeholder cells
    // on a line are looked up by that line.
    private var scrollbackLinesWritten: ScrollbackLineRecord?

    // Whether this store records the scrollback lines its screen writes (see
    // scrollbackLinesWritten). Set for the alternate screen's store.
    @objc var recordsScrollbackLinesItWrites: Bool {
        get {
            return scrollbackLinesWritten != nil
        }
        set {
            if !newValue {
                scrollbackLinesWritten = nil
            } else if scrollbackLinesWritten == nil {
                scrollbackLinesWritten = ScrollbackLineRecord()
            }
        }
    }

    // The number of finished ranges in the record of the lines this store's screen wrote. Used by
    // tests.
    var recordedScrollbackRangeCount: Int {
        return scrollbackLinesWritten?.closedRangeCount ?? 0
    }

    // Called when the text from absolute line `line` to the end was erased, the scrollback after
    // it included, while this store's screen is shown.
    @objc(scrollbackLinesWereErasedFromLine:)
    func scrollbackLinesWereErased(from line: Int64) {
        scrollbackLinesWritten?.truncate(from: line)
    }

    // Called while this store's screen is shown when its top moved from absolute line `oldTop` to
    // `newTop` without this screen writing the lines between, as when making the window shorter
    // moves the other screen's lines into the scrollback. Lines that left the scrollback when the
    // top moved up are forgotten.
    @objc(screenTopMovedWithoutWritingFrom:to:)
    func screenTopMovedWithoutWriting(from oldTop: Int64, to newTop: Int64) {
        guard var record = scrollbackLinesWritten, oldTop != newTop else {
            return
        }
        record.close(at: oldTop)
        if newTop < oldTop {
            record.truncate(from: newTop)
        }
        record.open(at: newTop)
        scrollbackLinesWritten = record
    }

    // MARK: - Width changes

    // What reflow(screenTop:converter:) found, for finish(_:newScreenTop:) once the screen's new
    // top is known.
    @objc(iTermKittyReflow)
    final class Reflow: NSObject {
        // The screen's top before the width changed.
        fileprivate let oldScreenTop: Int64
        // The new absolute line of the text that was on the screen's first row.
        fileprivate let reflowedScreenTop: Int64

        fileprivate init(oldScreenTop: Int64, reflowedScreenTop: Int64) {
            self.oldScreenTop = oldScreenTop
            self.reflowedScreenTop = reflowedScreenTop
        }
    }

    // Called while the text is rewrapped for a new width, before the screen's rows are taken back
    // out of the line buffer. `screenTop` is the absolute line of the screen's first row before
    // the change, and `converter` maps an absolute coordinate of the text before the change to
    // where that text is after it, returning a coordinate with a negative x or y when the text is
    // not in the line buffer. The record of the scrollback lines this store's screen wrote labels
    // text, so it moves with the text.
    @objc(reflowWithScreenTop:converter:)
    func reflow(screenTop: Int64, converter: (VT100GridAbsCoord) -> VT100GridAbsCoord) -> Reflow {
        func mappedLine(_ line: Int64) -> Int64? {
            let result = converter(VT100GridAbsCoord(x: 0, y: line))
            return result.x >= 0 && result.y >= 0 ? result.y : nil
        }
        let reflowedScreenTop = mappedLine(screenTop) ?? screenTop
        if var record = scrollbackLinesWritten {
            record.map { line in
                mappedLine(line) ?? (line >= screenTop ? line + reflowedScreenTop - screenTop : line)
            }
            scrollbackLinesWritten = record
        }
        return Reflow(oldScreenTop: screenTop, reflowedScreenTop: reflowedScreenTop)
    }

    // Called at the end of a width change that reflow(screenTop:converter:) began. `newScreenTop`
    // is the absolute line of the screen's first row after it. As kitty's grman_resize does when
    // the width changes, every placement keeps its position relative to the screen's top: those
    // on the screen keep their rows and those in the scrollback their distance above the screen.
    // While this store's screen is hidden, its recorded top moves the same way. While this
    // store's screen is shown, the record of the scrollback lines it wrote is closed at the line
    // where the old first row's text went and reopened at the new top, because the lines between
    // came from the other screen or from rewrapping, not from this screen.
    @objc(finishReflow:newScreenTop:)
    func finish(_ reflow: Reflow, newScreenTop: Int64) {
        let delta = newScreenTop - reflow.oldScreenTop
        if delta != 0, usableCellSize != nil {
            shift(placements.values.filter { !$0.virtual }.map(\.refId), by: delta)
            if let hiddenScreenTop {
                self.hiddenScreenTop = hiddenScreenTop + delta
            }
        }
        if hiddenScreenTop == nil {
            screenTopMovedWithoutWriting(from: reflow.reflowedScreenTop, to: newScreenTop)
        }
    }

    // Whether any virtual placement is stored.
    @objc var hasVirtualPlacements: Bool {
        return placements.count > nonVirtualPlacementCount
    }

    private struct LineSetKey: Equatable {
        var generation: Int
        var thisScreenIsShown: Bool
        var screenTop: Int64
        var firstLine: Int64
    }

    // The line set last made by scrollbackLinesOfTheScreenNotShown(...), reused while its inputs
    // are unchanged, so that synchronizing the state allocates nothing.
    private var cachedLineSet: (key: LineSetKey, lines: KittyLineSet)?

    // The lines of the scrollback, from `firstLine` to the screen's top `screenTop`, that the screen
    // not shown wrote, judged by this store's record of the lines its own screen wrote. With
    // `thisScreenIsShown` they are the lines this screen did not write; otherwise those it wrote.
    // Nil when this store keeps no record.
    @objc(scrollbackLinesOfTheScreenNotShownWithThisScreenShown:screenTop:firstLine:)
    func scrollbackLinesOfTheScreenNotShown(thisScreenIsShown: Bool,
                                            screenTop: Int64,
                                            firstLine: Int64) -> KittyLineSet? {
        guard let record = scrollbackLinesWritten else {
            return nil
        }
        let key = LineSetKey(generation: record.generation,
                             thisScreenIsShown: thisScreenIsShown,
                             screenTop: screenTop,
                             firstLine: firstLine)
        if let cachedLineSet, cachedLineSet.key == key {
            return cachedLineSet.lines
        }
        let lines = KittyLineSet(ranges: record.ranges(screenTop: screenTop),
                                 inverted: thisScreenIsShown,
                                 limit: firstLine..<max(firstLine, screenTop))
        cachedLineSet = (key, lines)
        return lines
    }

    // The marked copies last made by virtualDrawsOfTheScreenNotShown(), with the drawsBuildCount
    // of the draws they were made from.
    private var cachedVirtualDrawsOfTheScreenNotShown: (buildCount: Int, draws: [iTermKittyImageDraw])?

    // Copies of the draws of this store's virtual placements, marked as belonging to the screen
    // not shown, for the renderers to find the images that Unicode placeholder cells in the
    // scrollback name when this store's screen wrote those lines. The copies are made again only
    // when the draws are built again.
    @objc(virtualDrawsOfTheScreenNotShown)
    func virtualDrawsOfTheScreenNotShown() -> [iTermKittyImageDraw] {
        guard hasVirtualPlacements else {
            return []
        }
        let current = draws()
        if let cached = cachedVirtualDrawsOfTheScreenNotShown, cached.buildCount == drawsBuildCount {
            return cached.draws
        }
        let marked = current.filter(\.virtual).map { $0.markedAsFromHiddenScreen() }
        cachedVirtualDrawsOfTheScreenNotShown = (drawsBuildCount, marked)
        return marked
    }

    // While this store's screen is hidden, moves the placements on that screen (those ending at
    // or below the screen's top when it was hidden) down by the number of lines the screen's top
    // has moved since, so they are where the screen's text is. Placements that were already in
    // the scrollback stay with their text there. Call it before using a hidden store's positions.
    @objc(catchUpWithScreenTop:)
    func catchUp(screenTop: Int64) {
        guard let hiddenScreenTop, screenTop != hiddenScreenTop, usableCellSize != nil else {
            // Without a cell size the placements' rows are unknown, so the shift waits until the
            // next call, which applies the whole change since the recorded top. If the screen is
            // shown again before a cell size is usable, the shift is lost.
            return
        }
        self.hiddenScreenTop = screenTop
        shiftPlacements(endingAtOrBelow: hiddenScreenTop, by: screenTop - hiddenScreenTop)
    }

    // The draw objects of the non-virtual placements above absolute line `line`, that is, in the
    // scrollback when `line` is the screen's top. A placement that crosses the line is cut there
    // and only its part above is drawn. Used to draw the hidden screen's images in the shared
    // scrollback above the screen that is shown.
    @objc(drawsAbove:)
    func draws(above line: Int64) -> [iTermKittyImageDraw] {
        guard let cellSize = usableCellSize else {
            return []
        }
        let limit = CGFloat(line) * cellSize.height
        return draws().compactMap { draw in
            // A placement relative to a virtual placement is placed by the placeholder cells on
            // the shown screen, which belong to the other store, so it is left out.
            if draw.virtual || draw.anchorRefId != 0 || draw.destinationFrame.minY >= limit {
                return nil
            }
            if draw.destinationFrame.maxY <= limit {
                return draw
            }
            return draw.cut(atMaxY: limit)
        }
    }

    // Deletes placements as kitty's grman_clear does: every non-virtual placement, or with
    // `onScreenOnly` only those whose last row is at or below `screenTop` (the absolute line of
    // the screen's first row). Then every image left with no placements is freed, including
    // images that were never placed.
    @objc(clearPlacementsOnScreenOnly:screenTop:)
    func clearPlacements(onScreenOnly: Bool, screenTop: Int64) {
        let cellSize = usableCellSize ?? NSSize(width: 1, height: 1)
        DLog("clearPlacements(onScreenOnly: \(onScreenOnly), screenTop: \(screenTop))")
        let removed = removePlacements { placement in
            !placement.virtual &&
            (!onScreenOnly || Self.ownBottomRow(of: placement, cellSize: cellSize) >= screenTop)
        }
        removeImages { _, image in
            placementCount(ofImageWithUniqueId: image.uniqueId) == 0
        }
        lastIdlessImageKey = nil
        unloadedImages = [:]
        if removed {
            delegate?.kittyImageControllerPlacementsDidChange()
        }
    }

    // Moves the non-virtual placements whose last row is at or below `line` down by `delta` lines
    // (up when negative). Used when lines enter the scrollback while these placements keep their
    // place on the screen.
    @objc(shiftPlacementsEndingAtOrBelow:by:)
    func shiftPlacements(endingAtOrBelow line: Int64, by delta: Int64) {
        guard delta != 0, let cellSize = usableCellSize else {
            return
        }
        scrollCallCount += 1
        let refIds = placements.values.filter { placement in
            !placement.virtual && Self.ownBottomRow(of: placement, cellSize: cellSize) >= line
        }.map(\.refId)
        shift(refIds, by: delta)
    }

    // Called after the scrollback was erased. `screenTop` is the absolute line of the screen's
    // first row before, and `lineCount` the number of lines that were in the scrollback. The
    // placements wholly in the scrollback are removed, as if they had scrolled out of it, and the
    // others move up with the screen's text.
    @objc(scrollbackWasClearedWithScreenTop:lineCount:)
    func scrollbackWasCleared(screenTop: Int64, lineCount: Int64) {
        linesWereRemoved(from: screenTop - lineCount, to: screenTop)
    }

    // Called after the lines from absolute line `start` up to but not including `end` were
    // removed and the lines after them moved up to `start`. Placements whose last row was among
    // the removed lines are removed as if they had scrolled out of the scrollback, and those
    // ending at `end` or later move up with their text.
    @objc(linesWereRemovedFrom:to:)
    func linesWereRemoved(from start: Int64, to end: Int64) {
        if end > start {
            scrollbackLinesWritten?.linesWereRemoved(from: start, to: end)
        }
        guard end > start, let cellSize = usableCellSize else {
            return
        }
        let removed = removePlacementsAsIfScrolledOut { placement in
            (start..<end).contains(Self.ownBottomRow(of: placement, cellSize: cellSize))
        }
        shiftPlacements(endingAtOrBelow: end, by: start - end)
        if let hiddenScreenTop, hiddenScreenTop >= end {
            // The hidden screen's rows moved up with the lines after the removed ones, and its
            // placements were shifted with them above. Without a cell size (the guard above)
            // neither happens. The next catch-up then moves the hidden screen's placements by the
            // whole change, but placements in the scrollback are neither removed nor moved.
            self.hiddenScreenTop = hiddenScreenTop - (end - start)
        }
        if removed {
            delegate?.kittyImageControllerPlacementsDidChange()
        }
    }

    // The placements taken off the lines that a fold or a porthole replaced, kept in memory so
    // that restore(_:atLine:) can put them back when the lines are restored. Each placement
    // keeps the absolute line it had when it was taken, and `firstLine` is the first replaced
    // line then.
    final class SavedPlacements: NSObject {
        fileprivate weak var owner: KittyImageController?
        // Shrinks when a delete command or an image leaving the store drops some of them (see
        // dropHeldPlacements(where:)).
        fileprivate var placements: [Placement]
        fileprivate let firstLine: Int64
        // Set when restore(_:atLine:) has put the placements back (or found their images gone)
        // or release(_:) has let go of them, after which they no longer count as references to
        // their images.
        fileprivate var isFinished = false

        fileprivate init(owner: KittyImageController, placements: [Placement], firstLine: Int64) {
            self.owner = owner
            self.placements = placements
            self.firstLine = firstLine
        }
    }

    // Called after the lines from absolute line `start` up to but not including `end` were
    // replaced by `lineCount` lines and the lines after them moved by the difference, as when
    // command output is folded or unfolded, a porthole is added or the selection is replaced.
    // A non-virtual placement is moved by its first row, where it was put: one that starts on a
    // replaced line is taken off and returned, so that the caller can keep it with the replaced
    // lines and give it back to restore(_:atLine:); one that starts after them moves with its
    // text; one that starts before them stays. While this store's screen is hidden, the
    // placements on that screen (those whose last row is at or below the screen's recorded top,
    // as catchUp(screenTop:) counts them) are not taken: the screen keeps its rows, which move with
    // the shown screen's top, and the shown screen's top moves by the change in the number of
    // lines. So they move by that change, and the recorded top moves with them. If the shown
    // screen's top moves by a different amount, the next catch-up applies the difference.
    // Returns nil when no placement was taken.
    @objc(linesWereReplacedFrom:to:lineCount:)
    func linesWereReplaced(from start: Int64, to end: Int64, lineCount: Int64) -> NSObject? {
        if end > start {
            scrollbackLinesWritten?.linesWereReplaced(from: start, to: end, lineCount: lineCount)
        }
        guard end > start, let cellSize = usableCellSize else {
            return nil
        }
        let delta = lineCount - (end - start)
        var taken = [Placement]()
        var moved = [Int]()
        for placement in placements.values where !placement.virtual {
            if let hiddenScreenTop, Self.ownBottomRow(of: placement, cellSize: cellSize) >= hiddenScreenTop {
                if delta != 0 {
                    moved.append(placement.refId)
                }
                continue
            }
            let firstRow = Self.ownRows(of: placement, cellSize: cellSize).lowerBound
            if (start..<end).contains(firstRow) {
                taken.append(placement)
            } else if firstRow >= end && delta != 0 {
                moved.append(placement.refId)
            }
        }
        shift(moved, by: delta)
        if let hiddenScreenTop {
            self.hiddenScreenTop = hiddenScreenTop + delta
        }
        if !taken.isEmpty {
            removePlacements(withRefIds: Set(taken.map(\.refId)))
        }
        if !taken.isEmpty || !moved.isEmpty {
            delegate?.kittyImageControllerPlacementsDidChange()
        }
        guard !taken.isEmpty else {
            return nil
        }
        let saved = SavedPlacements(owner: self, placements: taken.sorted { $0.refId < $1.refId }, firstLine: start)
        savedPlacementSets.removeAll { $0.value == nil }
        savedPlacementSets.append(WeakSavedPlacements(value: saved))
        return saved
    }

    private struct WeakSavedPlacements {
        weak var value: SavedPlacements?
    }

    // The sets of placements that folds and portholes hold (see SavedPlacements), held weakly.
    // While a set is alive and not restored, each of its placements counts as a reference to its
    // image (see placementCount(ofImageWithUniqueId:)), so no path that frees images without
    // placements, and no eviction that prefers them, frees an image a fold will want back, and
    // the image stays counted against the store's budget. When the mark that holds a set is
    // removed for good, for example when the scrollback holding a fold is cleared, release(_:)
    // lets go of it. Should a mark die by another route, its set stops counting once it is
    // deallocated, and its images are freed by the next path that frees images without
    // placements.
    private var savedPlacementSets = [WeakSavedPlacements]()

    // The number of placements that live sets of saved placements hold. Used by tests.
    var heldPlacementCount: Int {
        return savedPlacementSets.reduce(0) { total, box in
            guard let saved = box.value, !saved.isFinished else {
                return total
            }
            return total + saved.placements.count
        }
    }

    // The placements that live sets of saved placements hold.
    private var heldPlacements: [Placement] {
        return savedPlacementSets.flatMap { box -> [Placement] in
            guard let saved = box.value, !saved.isFinished else {
                return []
            }
            return saved.placements
        }
    }

    // The refIds of the placements that live sets of saved placements hold.
    private var heldRefIds: Set<Int> {
        var result = Set<Int>()
        for box in savedPlacementSets {
            guard let saved = box.value, !saved.isFinished else {
                continue
            }
            result.formUnion(saved.placements.map(\.refId))
        }
        return result
    }

    // Takes the placements that pass `test` out of the live sets of saved placements, so that
    // they are never put back and no longer count as references to their images. Returns the
    // placements taken.
    @discardableResult
    private func dropHeldPlacements(where test: (Placement) -> Bool) -> [Placement] {
        guard !savedPlacementSets.isEmpty else {
            return []
        }
        var dropped = [Placement]()
        for box in savedPlacementSets {
            guard let saved = box.value, !saved.isFinished else {
                continue
            }
            let matching = saved.placements.filter(test)
            guard !matching.isEmpty else {
                continue
            }
            dropped.append(contentsOf: matching)
            let matchingRefIds = Set(matching.map(\.refId))
            saved.placements.removeAll { matchingRefIds.contains($0.refId) }
        }
        if !dropped.isEmpty {
            // A stored placement positioned relative to a dropped one can no longer be drawn,
            // and the next build of the draws removes it.
            cachedDraws = nil
        }
        return dropped
    }

    // The number of placements of an image that live sets of saved placements hold.
    private func savedPlacementCount(ofImageWithUniqueId uniqueId: UUID) -> Int {
        guard !savedPlacementSets.isEmpty else {
            return 0
        }
        return savedPlacementSets.reduce(0) { total, box in
            guard let saved = box.value, !saved.isFinished else {
                return total
            }
            return total + saved.placements.reduce(0) { $0 + ($1.image.uniqueId == uniqueId ? 1 : 0) }
        }
    }

    // Lets go of placements that linesWereReplaced(from:to:lineCount:) took off, when the mark
    // holding them is removed for good and their lines will never be restored. They no longer
    // count as references to their images, and the images with no id that are left with no
    // placements are freed, as when placements scroll out of the scrollback. Placements taken
    // from another store are ignored.
    @objc(releaseSavedPlacements:)
    func release(_ saved: NSObject) {
        guard let saved = saved as? SavedPlacements, saved.owner === self, !saved.isFinished else {
            return
        }
        saved.isFinished = true
        savedPlacementSets.removeAll { $0.value == nil || $0.value === saved }
        // A stored placement positioned relative to one of these can no longer be drawn, and the
        // next build of the draws removes it.
        cachedDraws = nil
        let uniqueIds = Set(saved.placements.map { $0.image.uniqueId })
        removeImages { _, image in
            uniqueIds.contains(image.uniqueId) &&
            image.metadata.identifier == 0 &&
            placementCount(ofImageWithUniqueId: image.uniqueId) == 0
        }
    }

    // Puts back placements that linesWereReplaced(from:to:lineCount:) took off, now that their
    // lines are restored starting at absolute line `line`. Placements taken from another store
    // are ignored. A placement whose image has since left the store, or was replaced by a new
    // transmission under its id, is not put back, because every placement must belong to a
    // stored image.
    @objc(restoreSavedPlacements:atLine:)
    func restore(_ saved: NSObject, atLine line: Int64) {
        guard let saved = saved as? SavedPlacements, saved.owner === self, !saved.isFinished,
              let cellSize = usableCellSize else {
            return
        }
        saved.isFinished = true
        savedPlacementSets.removeAll { $0.value == nil || $0.value === saved }
        let storedImages = Set(_images.keys.compactMap { _images.peek($0)?.uniqueId })
        var restored = false
        for var placement in saved.placements {
            guard storedImages.contains(placement.image.uniqueId), placements[placement.refId] == nil else {
                continue
            }
            Self.shift(&placement, by: line - saved.firstLine)
            // The cell size may have changed while the placement was held, and placements in the
            // store have their offsets limited to the cell size (see cellSizeDidChange()).
            placement.pixelOffset = Placement.clampedOffset(placement.pixelOffset, cellSize: cellSize)
            store(placement, cellSize: cellSize)
            restored = true
        }
        if restored {
            delegate?.kittyImageControllerPlacementsDidChange()
        }
    }

    // Removes the non-virtual placements whose last row is at or below absolute line `line`, as if
    // they had scrolled out of the scrollback. Used when iTerm2 erases the text from that line to
    // the end, and after iTerm2 saves the screen into the scrollback, for placements that still
    // reach the screen.
    @objc(removePlacementsEndingAtOrBelow:)
    func removePlacements(endingAtOrBelow line: Int64) {
        guard let cellSize = usableCellSize else {
            return
        }
        if removePlacementsAsIfScrolledOut({ Self.ownBottomRow(of: $0, cellSize: cellSize) >= line }) {
            delegate?.kittyImageControllerPlacementsDidChange()
        }
    }

    // The non-virtual placements drawn where their own rows are, with the absolute lines of the
    // first and last rows their drawn frames cover, as -lastGridLineWithKittyImage counts them.
    // A placement relative to a virtual placement is left out, since only a renderer knows where
    // it is drawn.
    private func drawnLineRanges() -> [(refId: Int, lines: ClosedRange<Int64>)] {
        guard let cellSize = usableCellSize else {
            return []
        }
        return draws().compactMap { draw in
            let frame = draw.destinationFrame
            guard !draw.virtual, draw.anchorRefId == 0, frame.height > 0 else {
                return nil
            }
            let first = Int64(floor(frame.minY / cellSize.height))
            let last = Int64(floor((frame.maxY - 1) / cellSize.height))
            return (draw.refId, first...max(first, last))
        }
    }

    // The last absolute line covered by a non-virtual placement whose drawn frame starts at or
    // above absolute line `line`, or -1 when there is none. Used to find how far the screen must
    // move into the scrollback to take whole the images that start on or above a line.
    @objc(lastLineOfPlacementsStartingAtOrAbove:)
    func lastLine(ofPlacementsStartingAtOrAbove line: Int64) -> Int64 {
        return drawnLineRanges().reduce(Int64(-1)) { result, entry in
            entry.lines.lowerBound <= line ? max(result, entry.lines.upperBound) : result
        }
    }

    // Removes, as if they had scrolled out of the scrollback, the non-virtual placements whose
    // drawn frame starts at or above absolute line `line` and whose last row is at or below
    // absolute line `bottom`: after the screen moved into the scrollback through the images that
    // start on or above `line`, those that would still reach the screen, whose top is `bottom`,
    // because they extend below the screen's last row.
    @objc(removePlacementsStartingAtOrAbove:endingAtOrBelow:)
    func removePlacements(startingAtOrAbove line: Int64, endingAtOrBelow bottom: Int64) {
        let refIds = Set(drawnLineRanges().filter { entry in
            entry.lines.lowerBound <= line && entry.lines.upperBound >= bottom
        }.map(\.refId))
        guard !refIds.isEmpty else {
            return
        }
        if removePlacementsAsIfScrolledOut({ refIds.contains($0.refId) }) {
            delegate?.kittyImageControllerPlacementsDidChange()
        }
    }

    // Removes the non-virtual placements that pass `test` and, as when placements scroll out of
    // the scrollback, frees the images with no id left with no placements. Returns whether any
    // placement was removed.
    private func removePlacementsAsIfScrolledOut(_ test: (Placement) -> Bool) -> Bool {
        let removed = removePlacements { !$0.virtual && test($0) }
        if removed {
            removeImages { _, image in
                image.metadata.identifier == 0 && placementCount(ofImageWithUniqueId: image.uniqueId) == 0
            }
        }
        return removed
    }

    // Applies a scroll that adds no line to the scrollback to the placements, as kitty's
    // grman_scroll_images does. `regionTop` and `regionBottom` are the absolute lines of the
    // first and last rows that scroll and `amount` is how far their contents move (negative is
    // up).
    //
    // With `clips`, which kitty uses when scroll margins are set, only placements wholly inside
    // the region move; one that ends up wholly outside it is removed and one that ends up
    // crossing its top or bottom is clipped to it.
    //
    // Without `clips`, which kitty uses when no margins are set (the region is the whole
    // screen), every placement moves except those wholly above `regionTop`, including one below
    // the screen, so a placement pushed below the screen comes back when the screen scrolls up
    // again. Moving down, nothing is clipped. Moving up, one that ends up wholly above
    // `regionTop` is removed, as kitty removes it once it is above the top of an alternate screen
    // with no scrollback. kitty does not clip one that ends up crossing the screen's top, since
    // it has nothing above the alternate screen; iTerm2 shows the scrollback there, so it is
    // clipped at the screen's top as kitty clips at a region's top, except that placements
    // relative to it stay where they were. The rows clipped this way stay clipped if a later
    // downward scroll brings the placement back down, where kitty shows the whole image again.
    @objc(scrollRegionTop:bottom:by:clips:)
    func scroll(regionTop: Int64, regionBottom: Int64, by amount: Int64, clips: Bool) {
        guard amount != 0, let cellSize = usableCellSize else {
            return
        }
        scrollCallCount += 1
        var moved = [Int]()
        var removed = Set<Int>()
        for placement in placements.values where !placement.virtual {
            let rows = Self.ownRows(of: placement, cellSize: cellSize)
            if !clips && (amount > 0 || rows.lowerBound + amount >= regionTop) {
                if rows.upperBound >= regionTop {
                    moved.append(placement.refId)
                }
                continue
            }
            if !clips && rows.upperBound < regionTop {
                continue
            }
            // Bounds within which the placement must lie before it moves. Without `clips` (moving
            // up across the screen's top) it need not lie within the screen.
            let lowestTop = clips ? regionTop : Int64.min
            let highestBottom = clips ? regionBottom : Int64.max
            guard rows.lowerBound >= lowestTop && rows.upperBound <= highestBottom else {
                continue
            }
            var shifted = placement
            Self.shift(&shifted, by: amount)
            let newRows = rows.lowerBound + amount...rows.upperBound + amount
            if newRows.upperBound < regionTop || newRows.lowerBound > highestBottom {
                removed.insert(placement.refId)
                continue
            }
            if newRows.lowerBound < regionTop || newRows.upperBound > highestBottom {
                guard Self.clip(&shifted,
                                startRow: newRows.lowerBound,
                                rowCount: newRows.upperBound - newRows.lowerBound + 1,
                                top: regionTop,
                                bottom: highestBottom,
                                atScreenTop: !clips,
                                cellSize: cellSize) else {
                    removed.insert(placement.refId)
                    continue
                }
            }
            placements[placement.refId] = shifted
            cachedDraws = nil
        }
        shift(moved, by: amount)
        if !removed.isEmpty {
            removePlacements(withRefIds: removed)
            // As in kitty, an image with no id is freed when scrolling removes its last placement.
            removeImages { _, image in
                image.metadata.identifier == 0 && placementCount(ofImageWithUniqueId: image.uniqueId) == 0
            }
            delegate?.kittyImageControllerPlacementsDidChange()
        }
    }

    // Moves the images up by `amount` rows with no text moving, for the rows a put must scroll
    // beyond those that line feeds scroll (see KittyCursorMove.imageOnlyLines). `screenTop` is the
    // absolute line of the screen's first row and `height` the screen's height. When
    // `linesGoToScrollback`, the placements ending on the screen move up into the scrollback and
    // those wholly in the scrollback stay with their text there, where kitty moves every image.
    // Otherwise they move as for a scroll of the whole screen, so one that crosses the screen's
    // top is clipped there and one wholly above it is removed.
    @objc(moveImagesOnlyWithLinesGoToScrollback:screenTop:height:amount:)
    func moveImagesOnly(linesGoToScrollback: Bool, screenTop: Int64, height: Int64, amount: Int64) {
        guard amount > 0 else {
            return
        }
        if linesGoToScrollback {
            shiftPlacements(endingAtOrBelow: screenTop, by: -amount)
        } else {
            scroll(regionTop: screenTop, regionBottom: screenTop + height - 1, by: -amount, clips: false)
        }
    }

    // Clips a placement that scrolling moved across `top` or `bottom`, as kitty's
    // scroll_filter_margins_func does. `startRow` is the first row the placement covers, where it
    // was put, and `rowCount` the number of rows it covers. The clip is made in the image's own
    // pixels, so that the same part of the image is shown at any cell size. At the top, the part
    // of the source that the clipped rows showed is removed, the start row moves down past them
    // and the Y offset becomes 0. At the bottom, the source is cut to what the remaining rows
    // show. A given r loses the clipped rows. Returns false when nothing of the image is left,
    // in which case kitty removes the placement. With `atScreenTop`, placements relative to this
    // one are not moved by the clip.
    private static func clip(_ placement: inout Placement,
                             startRow: Int64,
                             rowCount: Int64,
                             top: Int64,
                             bottom: Int64,
                             atScreenTop: Bool,
                             cellSize: NSSize) -> Bool {
        let scale = sourcePixelsPerScreenPixel(placement, cellSize: cellSize)
        let offsetY = placement.cellOffset(cellSize: cellSize).y
        if startRow < top {
            let clippedRows = top - startRow
            let clipAmount = scale * (cellSize.height * CGFloat(clippedRows) - offsetY)
            if placement.sourceRect.height <= clipAmount {
                return false
            }
            placement.sourceRect.origin.y += clipAmount
            placement.sourceRect.size.height -= clipAmount
            if let rows = placement.rows {
                placement.rows = UInt32(clamping: Int64(rows) - clippedRows)
            }
            placement.pixelOffset.y = 0
            shift(&placement, by: clippedRows)
            if atScreenTop {
                placement.rowsClippedAtScreenTop += clippedRows
            }
        } else if startRow + rowCount - 1 > bottom {
            let clippedRows = startRow + rowCount - 1 - bottom
            // The last row may be only partly covered by the image, so the source that stays is
            // found from the height left visible.
            let visibleHeight = cellSize.height * CGFloat(rowCount - clippedRows) - offsetY
            let newSourceHeight = scale * visibleHeight
            if newSourceHeight <= 0 {
                return false
            }
            placement.sourceRect.size.height = min(placement.sourceRect.height, newSourceHeight)
            if let rows = placement.rows {
                placement.rows = UInt32(clamping: Int64(rows) - clippedRows)
            }
        }
        return true
    }

    // The number of the image's pixels, vertically, drawn in one pixel of the screen, as kitty's
    // src_pixels_per_screen_pixel computes it to match how the placement is drawn.
    private static func sourcePixelsPerScreenPixel(_ placement: Placement, cellSize: NSSize) -> CGFloat {
        let offset = placement.cellOffset(cellSize: cellSize)
        let source = placement.sourceRect
        let destinationHeight: CGFloat
        if let rows = placement.rows {
            destinationHeight = CGFloat(rows) * cellSize.height - offset.y
        } else if let columns = placement.columns, source.width > 0 {
            destinationHeight = (CGFloat(columns) * cellSize.width - offset.x) * source.height / source.width
        } else {
            // Drawn at the image's own size.
            return 1
        }
        return destinationHeight > 0 ? source.height / destinationHeight : 1
    }

    // Called when the cell size in pixels changes, because of the font or the display's scale.
    // As kitty does, the placements keep their cells and are drawn again at the new size, and
    // their X and Y offsets are limited to the new cell size and kept that way.
    @objc
    func cellSizeDidChange() {
        cachedDraws = nil
        lowestPrunableBottomRow = nil
        guard let cellSize = usableCellSize else {
            return
        }
        for (refId, placement) in placements where !placement.virtual {
            let clamped = Placement.clampedOffset(placement.pixelOffset, cellSize: cellSize)
            if clamped != placement.pixelOffset {
                placements[refId]?.pixelOffset = clamped
            }
        }
    }

    // The absolute lines a placement covers at the position where it was put.
    private static func ownRows(of placement: Placement, cellSize: NSSize) -> ClosedRange<Int64> {
        let range = absRect(pixelRect: ownPixelRect(of: placement, cellSize: cellSize), cellSize: cellSize)
        return range.start.y...max(range.start.y, range.end.y)
    }

    private static func shift(_ placement: inout Placement, by delta: Int64) {
        placement.cursorAtPut.y += delta
        if case .absolute(var coord) = placement.origin {
            coord.y += delta
            placement.origin = .absolute(coord)
        }
    }

    private func shift(_ refIds: [Int], by delta: Int64) {
        guard !refIds.isEmpty else {
            return
        }
        for refId in refIds {
            guard var placement = placements[refId] else {
                continue
            }
            Self.shift(&placement, by: delta)
            placements[refId] = placement
        }
        cachedDraws = nil
    }

    // MARK: - Placement storage

    // These functions are the only ones that add or remove placements, so the per-image counts
    // and the draw cache stay in step with the placements.

    private func store(_ placement: Placement, cellSize: NSSize) {
        if let previous = placements[placement.refId] {
            let remaining = placementCountByImage[previous.image.uniqueId, default: 1] - 1
            placementCountByImage[previous.image.uniqueId] = remaining > 0 ? remaining : nil
            if !previous.virtual {
                nonVirtualPlacementCount -= 1
            }
        }
        placements[placement.refId] = placement
        placementCountByImage[placement.image.uniqueId, default: 0] += 1
        if !placement.virtual {
            nonVirtualPlacementCount += 1
        }
        if !placement.virtual {
            let bottom = Self.ownBottomRow(of: placement, cellSize: cellSize)
            lowestPrunableBottomRow = min(lowestPrunableBottomRow ?? bottom, bottom)
        }
        cachedDraws = nil
    }

    private func removeAllPlacements() {
        placements = [:]
        placementCountByImage = [:]
        nonVirtualPlacementCount = 0
        lowestPrunableBottomRow = nil
        cachedDraws = nil
    }

    // The last row a placement covers when drawn at the cursor position where it was put. For a
    // relative placement this is not where it is drawn. kitty removes a placement once this row
    // leaves the scrollback.
    private static func ownBottomRow(of placement: Placement, cellSize: NSSize) -> Int64 {
        return absRect(pixelRect: ownPixelRect(of: placement, cellSize: cellSize), cellSize: cellSize).end.y
    }

    // The cells a placement covers (see Placement.coveredCells) from the cursor position where it
    // was put, as a rectangle in pixels whose edges lie on cell boundaries. For a relative
    // placement this is not where it is drawn.
    private static func ownPixelRect(of placement: Placement, cellSize: NSSize) -> NSRect {
        let cells = placement.coveredCells(cellSize: cellSize)
        return NSRect(x: CGFloat(placement.cursorAtPut.x) * cellSize.width,
                      y: CGFloat(placement.cursorAtPut.y) * cellSize.height,
                      width: CGFloat(cells.columns) * cellSize.width,
                      height: CGFloat(cells.rows) * cellSize.height)
    }

    // Removes the placements with the given refIds. As in kitty, the placements positioned
    // relative to them stay stored; they can no longer be drawn, and draws() removes them when it
    // next builds the draw objects. Returns whether any placement was removed.
    @discardableResult
    private func removePlacements(withRefIds refIds: Set<Int>) -> Bool {
        var removedAny = false
        for refId in refIds {
            guard let placement = placements.removeValue(forKey: refId) else {
                continue
            }
            removedAny = true
            DLog("removing placement: imageID=\(placement.image.metadata.identifier) placementID=\(placement.placementId) virtual=\(placement.virtual) refId=\(refId)")
            let uniqueId = placement.image.uniqueId
            let remaining = placementCountByImage[uniqueId, default: 1] - 1
            placementCountByImage[uniqueId] = remaining > 0 ? remaining : nil
            if !placement.virtual {
                nonVirtualPlacementCount -= 1
            }
        }
        if removedAny {
            cachedDraws = nil
        }
        return removedAny
    }

    // Removes the placements that pass `test`. Returns whether any placement was removed.
    @discardableResult
    private func removePlacements(where test: (Placement) -> Bool) -> Bool {
        return removePlacements(withRefIds: Set(placements.values.filter(test).map(\.refId)))
    }

    // Removes the placements of the image with the given unique id. Returns whether any placement
    // was removed.
    @discardableResult
    private func removePlacements(ofImageWithUniqueId uniqueId: UUID) -> Bool {
        guard placementCount(ofImageWithUniqueId: uniqueId) > 0 else {
            return false
        }
        return removePlacements { $0.image.uniqueId == uniqueId }
    }

    // The number of placements of an image: those in the store and those held by folds and
    // portholes (see savedPlacementSets).
    private func placementCount(ofImageWithUniqueId uniqueId: UUID) -> Int {
        return (placementCountByImage[uniqueId] ?? 0) + savedPlacementCount(ofImageWithUniqueId: uniqueId)
    }

    // The placements in the order they were created.
    private var placementsInCreationOrder: [Placement] {
        return placements.values.sorted { $0.refId < $1.refId }
    }

    // MARK: - Resolving positions

    private enum ResolvedOrigin {
        case origin(NSPoint)
        // The topmost ancestor is a virtual placement. The placement's top left is `offset`
        // pixels from the cell in the topmost row and leftmost column of all cells where Unicode
        // placeholders show that virtual placement. Only a renderer knows where that is.
        case anchored(virtualRefId: Int, offset: NSPoint)
        // The parents could not be followed to an absolute or a virtual placement within the
        // depth limit.
        case unresolvable
        // An ancestor is held by a fold or a porthole (see savedPlacementSets), so the placement
        // has no position until the lines that ancestor was on are restored.
        case ancestorHeld
    }

    // The top left of `placement` in pixels. As in kitty's resolve_parent_offset, a relative
    // placement is placed at its topmost ancestor's cell, plus the cell displacements along the
    // chain, plus its own pixel offset; the ancestors' pixel offsets are not used. When the
    // topmost ancestor lost rows at its top to a scroll region, its cell is that many rows lower,
    // as kitty moves the start row of a placement it clips there; rows it lost at the top of the
    // screen do not move it (see Placement.rowsClippedAtScreenTop). When the topmost ancestor is a
    // virtual placement, which has no cell of its own (it cannot have a parent, so it can only be
    // the topmost), its cell is where its placeholders are. The parents are followed iteratively,
    // at most parentDepthLimit steps. `held` holds the refIds of the placements that folds and
    // portholes hold.
    private func resolvedOrigin(of placement: Placement, cellSize: NSSize, held: Set<Int>) -> ResolvedOrigin {
        var current = placement
        var columns = CGFloat(0)
        var rows = CGFloat(0)
        var steps = 0
        while case .relative(let parentRefId, let displacement) = current.origin {
            guard steps < Self.parentDepthLimit else {
                return .unresolvable
            }
            steps += 1
            parentResolutionWork += 1
            guard let parent = placements[parentRefId] else {
                return held.contains(parentRefId) ? .ancestorHeld : .unresolvable
            }
            columns += CGFloat(displacement.x)
            rows += CGFloat(displacement.y)
            current = parent
        }
        guard case .absolute(let coord) = current.origin else {
            it_fatalError("The loop above ends only at an absolute placement")
        }
        let pixelOffset = placement.cellOffset(cellSize: cellSize)
        if steps > 0 && current.virtual {
            return .anchored(virtualRefId: current.refId,
                             offset: NSPoint(x: columns * cellSize.width + pixelOffset.x,
                                             y: rows * cellSize.height + pixelOffset.y))
        }
        if steps > 0 {
            rows -= CGFloat(current.rowsClippedAtScreenTop)
        }
        return .origin(NSPoint(x: (CGFloat(coord.x) + columns) * cellSize.width + pixelOffset.x,
                               y: (CGFloat(coord.y) + rows) * cellSize.height + pixelOffset.y))
    }

    // The error kitty gives for a relative placement whose ancestors form a cycle or are too many,
    // or nil if they are fine. `placement` is not stored yet; when it replaces a stored placement
    // it has that placement's refId and stands in for it.
    private func ancestryError(of placement: Placement) -> String? {
        var current = placement
        var depth = 0
        while let parentRefId = current.parentRefId {
            if depth > 0 && current.refId == placement.refId {
                return "ECYCLE:This parent reference creates a cycle"
            }
            if depth >= Self.parentDepthLimit {
                return "ETOODEEP:Too many levels of parent references"
            }
            depth += 1
            let parent = parentRefId == placement.refId ? placement : placements[parentRefId]
            guard let parent else {
                // As in kitty, a placement whose parent was removed stays stored until draws()
                // next builds the draw objects, and until then it can be named as a parent. kitty
                // refuses a placement with such an ancestor with this error, which in kitty goes
                // on to name its internal image and placement numbers.
                DLog("ancestryError: parent placement \(parentRefId) is missing")
                return "ENOENT:One of the ancestors of this ref not found"
            }
            current = parent
        }
        return nil
    }

    // MARK: - Transmit

    private func allocateIdentifier() -> UInt32 {
        for i in 1..<UInt32.max {
            if _images.peek(UInt64(i)) == nil && unloadedImages[i] == nil {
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
        // kitty's reply to a query names only the image id.
        var replyKeys = command
        if query {
            replyKeys.placement = 0
        }
        var modifiedCommand = replyKeys
        if command.medium != .direct {
            // kitty reads a file, a temporary file or a shared memory object at once and ignores
            // m, so such a transmission is complete, is answered, and is displayed for a=T.
            modifiedCommand.more = .finalChunk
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
        refusedBeforeData = false
        placementsChangedByTransmission = false
        let error = reallyExecuteTransmit(modifiedCommand,
                                          display: display,
                                          payload: payload,
                                          decodedPayload: decodedPayload,
                                          query: query)
        DLog("executeTransmit: reallyExecuteTransmit returned error=\(String(describing: error))")
        if query {
            // As in kitty, every query is followed by freeing the images that cannot be used,
            // which include an upload the query finished or interrupted.
            freeImagesWithoutData()
        }
        if placementsChangedByTransmission {
            // One notification however many placements the transmission removed.
            delegate?.kittyImageControllerPlacementsDidChange()
        }
        if replySuppressed {
            DLog("executeTransmit END - the command gets no reply")
            return false
        }
        if refusedBeforeData {
            // The reply names the keys the command gave, not an id chosen for an image number,
            // and is sent even for the first chunk of a chunked upload.
            var refused = replyKeys
            refused.more = .finalChunk
            respondToTransmit(refused, error: error)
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
    // are those of its first chunk when that chunk was a transmit-and-display, and there are none
    // otherwise, so the action of the final chunk never matters, as in kitty; for any other
    // transmission they are those of the command being handled. `transmission` is the command
    // being handled. A failure to place the image is not reported, because kitty's reply
    // describes only the transmission.
    private func displayTransmittedImage(display: KittyImageCommand.ImageDisplay?,
                                         transmission: KittyImageCommand.ImageTransmission) {
        guard let display = finishedChunkedTransmission != nil ? finishedChunkedDisplay : display else {
            return
        }
        let identifier = (finishedChunkedTransmission ?? transmission).identifier
        guard let key = identifier != 0 ? UInt64(identifier) : lastIdlessImageKey,
              let image = _images[key] else {
            RLog("displayTransmittedImage: ERROR - no image for identifier=\(identifier) after transmission")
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
    // direct transmissions use it as their data, and the file, temporary file and shared memory
    // media as the name of what to read.
    //
    // The checks run in kitty's order (handle_add_command in its graphics.c). While a direct
    // upload is in progress every direct transmission is one of its chunks, whatever its other
    // keys. Any other transmission abandons the upload. Then the size is checked, before the
    // image the transmission replaces is deleted; then the format and, for raw pixels, that the
    // size is not zero; and only then is the data read.
    private func reallyExecuteTransmit(_ command: KittyImageCommand.ImageTransmission,
                                       display: KittyImageCommand.ImageDisplay?,
                                       payload: String,
                                       decodedPayload: Data,
                                       query: Bool) -> String? {
        DLog("reallyExecuteTransmit BEGIN - id=\(command.identifier) (0x\(String(command.identifier, radix: 16))) more=\(command.more) medium=\(command.medium) format=\(command.format) query=\(query) payloadLength=\(payload.count)")
        if let accumulator, command.medium == .direct {
            return continueChunkedTransmission(accumulator,
                                               chunk: command,
                                               decodedPayload: decodedPayload,
                                               query: query)
        }
        if accumulator != nil {
            DLog("reallyExecuteTransmit: a transmission that is not direct abandons the chunked transmission in progress")
            accumulator = nil
        }
        if command.width > Self.maximumImageDimension || command.height > Self.maximumImageDimension {
            RLog("reallyExecuteTransmit: ERROR - image too large (\(command.width)x\(command.height))")
            refusedBeforeData = true
            return Self.imageTooLargeError
        }
        transmissionWillStart(command, query: query)
        if let error = Self.formatError(command) {
            RLog("reallyExecuteTransmit: ERROR - \(error)")
            refusedBeforeData = true
            return error
        }
        if command.medium == .direct, command.more == .finalChunk,
           let capacity = Self.directDataCapacity(command), decodedPayload.count > capacity {
            RLog("reallyExecuteTransmit: ERROR - \(decodedPayload.count) bytes exceed the \(capacity) the image can take")
            return Self.chunkedDataTooLargeError
        }
        if command.more == .expectMore {
            // First chunk of a new multipart transmission: start accumulating. Only the direct
            // medium has chunks: executeTransmit treats any other medium as m=0.
            DLog("reallyExecuteTransmit: creating new accumulator with id=\(command.identifier) (0x\(String(command.identifier, radix: 16))) decodedBytes=\(decodedPayload.count)")
            if let capacity = Self.directDataCapacity(command), decodedPayload.count > capacity {
                // kitty refuses the chunk at once and ends the load, so the reply describes this
                // chunk even though it has m=1.
                RLog("reallyExecuteTransmit: ERROR - the first chunk's \(decodedPayload.count) bytes exceed the \(capacity) the image can take")
                finishedChunkedTransmission = command
                return Self.chunkedDataTooLargeError
            }
            accumulator = Accumulator(transmission: command,
                                      decodedData: decodedPayload,
                                      query: query,
                                      startedByQuery: query,
                                      display: display)
            return nil
        }
        return loadTransmission(command,
                                decodedData: decodedPayload,
                                query: query)
    }

    // kitty's largest image width or height, in pixels.
    private static let maximumImageDimension: UInt = 10000
    private static let imageTooLargeError = "EINVAL:Image too large, width or height greater than 10000"

    // kitty's largest S for a PNG, in bytes.
    private static let maximumPNGDataSize: UInt = 400_000_000

    // kitty's reply to a transmission whose format it does not know, whose raw pixels have no
    // width or no height, or whose PNG has an S larger than kitty allows, or nil when none
    // applies.
    private static func formatError(_ command: KittyImageCommand.ImageTransmission) -> String? {
        switch command.format {
        case .unknown(let format):
            return "EINVAL:Unknown image format: \(format)"
        case .raw24, .raw32, .indexed8, .indexed16:
            return command.width == 0 || command.height == 0 ? "EINVAL:Zero width/height not allowed" : nil
        case .png:
            return command.size > maximumPNGDataSize ? "EINVAL:PNG data size too large" : nil
        }
    }

    // The most data, in bytes, that a direct transmission of raw pixels may send in all its
    // chunks together, or nil for PNG. kitty sets aside a buffer of this size when the load
    // starts: the image's size, plus 10 bytes, or plus 1024 bytes when the data is compressed.
    // A chunk that would take the data past it is refused with "EFBIG:Too much data". The width
    // and the height were checked to be at most 10000 and nonzero before this is used.
    private static func directDataCapacity(_ command: KittyImageCommand.ImageTransmission) -> Int? {
        guard let bytesPerPixel = command.format.rawBytesPerPixel else {
            return nil
        }
        let slack = command.compression == .zlib ? 1024 : 10
        return Int(command.width) * Int(command.height) * bytesPerPixel + slack
    }

    // Handles a direct transmission that arrives while a chunked transmission is in progress. As
    // in kitty it is the next chunk whatever its id, action, format or other keys: only its m
    // key, its payload and a nonzero q are used. A nonzero q replaces the first chunk's for the
    // rest of the transmission. A query (a=q) here is the transmission's next chunk too, but its
    // reply names the query's id: when it has no m the transmission is loaded and, unless a
    // query began it, the image is kept and placed for an a=T first chunk, as in kitty. kitty
    // keeps no pixels for an image that a query loaded, so it draws nothing for that placement;
    // iTerm2 keeps the pixels the program sent and draws them, because an image record without
    // pixels is not something its store can hold.
    private func continueChunkedTransmission(_ accumulator: Accumulator,
                                             chunk: KittyImageCommand.ImageTransmission,
                                             decodedPayload: Data,
                                             query: Bool) -> String? {
        if chunk.verbosity != .normal {
            // kitty stores a nonzero q from any chunk, a query's included, in the first chunk's
            // keys, which its later replies are built from.
            accumulator.transmission.verbosity = chunk.verbosity
        }
        if accumulator.query {
            // kitty frees the image being loaded after any query, so the next chunk refers to an
            // image that no longer exists: kitty drops that chunk and the load, and any chunks
            // after it begin a new transmission. kitty refuses the dropped chunk with the keys
            // of its first chunk, which name no image when a query began the load, or with the
            // chunk's own image id when the chunk is a query.
            DLog("continueChunkedTransmission: dropping a chunk of a load whose image a query freed")
            self.accumulator = nil
            if query {
                finishedChunkedTransmission = chunk
            } else if !accumulator.startedByQuery {
                finishedChunkedTransmission = accumulator.transmission
            } else {
                replySuppressed = true
                return nil
            }
            return Self.freedImageChunkError
        }
        if chunk.more == .finalChunk && !query {
            finishedChunkedTransmission = accumulator.transmission
        }
        let limit = min(maximumDataSize, Self.directDataCapacity(accumulator.transmission) ?? Int.max)
        if accumulator.decodedData.count + decodedPayload.count > limit {
            // As in kitty, the chunk that would take the data past the limit is refused at once,
            // with a reply naming the transmission's first chunk, and the transmission is
            // forgotten, so any later chunks begin a new one.
            RLog("continueChunkedTransmission: abandoning chunked transmission id=\(accumulator.transmission.identifier): \(accumulator.decodedData.count) + \(decodedPayload.count) bytes exceeds \(limit)")
            self.accumulator = nil
            if !query {
                finishedChunkedTransmission = accumulator.transmission
            }
            return Self.chunkedDataTooLargeError
        }
        if chunk.more == .expectMore {
            DLog("continueChunkedTransmission: appending decoded chunk (chunkBytes=\(decodedPayload.count), new total bytes=\(accumulator.decodedData.count + decodedPayload.count))")
            accumulator.decodedData += decodedPayload
            if query {
                // The image being loaded is freed after the query, so the upload cannot finish.
                accumulator.query = true
            }
            return nil
        }
        DLog("continueChunkedTransmission: processing final chunk of accumulated transmission")
        self.accumulator = nil
        if !query {
            finishedChunkedDisplay = accumulator.display
        }
        var transmission = accumulator.transmission
        transmission.more = .finalChunk
        // A transmission that a query began never gets here, because the query freed its image
        // and the next chunk was dropped above, so the image is always kept.
        accumulator.decodedData += decodedPayload
        pendingControlOfTransmission = accumulator.pendingControl
        defer {
            pendingControlOfTransmission = nil
        }
        let error = loadTransmission(transmission,
                                     decodedData: accumulator.decodedData,
                                     query: false)
        if query && error == nil {
            // A query finished a transmission that a transmission began. The image is now
            // stored with its pixels (kitty stores it without them), and its first chunk's
            // display keys, if any, place it. The query's own reply is the only one sent.
            displayTransmittedImage(display: accumulator.display, transmission: transmission)
        }
        return error
    }

    // kitty's reply to a chunk that arrives after a query freed the image being loaded.
    private static let freedImageChunkError = "EILSEQ:More payload loading refers to non-existent image"

    // Loads the data of a transmission that has passed the checks made when it started.
    // `decodedData` is the decoded payload: for the direct medium the data (of all the chunks),
    // and for the other media the name of what to read.
    private func loadTransmission(_ command: KittyImageCommand.ImageTransmission,
                                  decodedData: Data,
                                  query: Bool) -> String? {
        DLog("loadTransmission: medium=\(command.medium)")
        switch readMedium(command, decodedData: decodedData) {
        case .failed(let error):
            RLog("loadTransmission: ERROR - \(error)")
            return error
        case .read(let data):
            let error = processTransmittedData(command, data: data, query: query)
            if let error, command.medium == .file, Self.fileMediumAnswersEveryFailureAlike {
                RLog("loadTransmission: ERROR - \(error)")
                return Self.fileReadFailedError
            }
            return error
        }
    }

    private enum DataRead {
        case read(Data)
        case failed(String)
    }

    // The bytes a transmission's data is in: its decoded payload when it is sent directly, and
    // otherwise what is read from the file, temporary file or shared memory object that the
    // payload names.
    private func readMedium(_ command: KittyImageCommand.ImageTransmission, decodedData: Data) -> DataRead {
        if command.medium == .direct {
            return .read(decodedData)
        }
        if decodedData.count > Self.maximumMediumNameLength {
            return .failed("EINVAL:Filename too long")
        }
        // Both refusals come before anything on this machine is looked at, so they take the
        // same time whether or not the named file exists.
        if delegate?.kittyImageControllerSessionIsRemote?() == true {
            RLog("readMedium: ERROR - medium \(command.medium) refused because the session is remote")
            return .failed(Self.fileReadFailedError)
        }
        if command.medium == .file && !Self.fileMediumKeysAreAllowed(command) {
            RLog("readMedium: ERROR - t=f allows only a whole, uncompressed PNG file")
            return .failed(Self.fileReadFailedError)
        }
        // A name that is not UTF-8 cannot be read and gets the read failure.
        let name = Self.mediumName(decodedData)
        let read: Data?
        switch command.medium {
        case .direct:
            read = decodedData
        case .file:
            read = name.flatMap { readFileMedium(command, name: $0) }
        case .temporaryFile:
            read = name.flatMap { readTemporaryFileMedium(command, name: $0) }
        case .sharedMemory:
            read = name.flatMap { readSharedMemoryMedium(command, name: $0) }
        }
        guard let read else {
            return .failed(Self.fileReadFailedError)
        }
        return .read(read)
    }

    // Inflates the data when the transmission says it is compressed.
    private func inflatedIfCompressed(_ data: Data, of command: KittyImageCommand.ImageTransmission) -> DataRead {
        switch command.compression {
        case .uncompressed:
            return .read(data)
        case .zlib:
            switch inflatePayload(data, of: command) {
            case .inflated(let inflated):
                return .read(inflated)
            case .failed(let error):
                return .failed(error)
            }
        }
    }

    // kitty's longest name of a file, temporary file or shared memory object, in decoded bytes.
    private static let maximumMediumNameLength = 2048

    // The name of the file, temporary file or shared memory object that a transmission reads,
    // from its decoded payload. kitty decodes the payload as it decodes every payload, up to the
    // first character outside base64, and uses the bytes up to the first NUL byte as the name.
    // nil when those bytes are not UTF-8.
    private static func mediumName(_ decodedPayload: Data) -> String? {
        let bytes = decodedPayload.prefix { $0 != 0 }
        return String(data: bytes, encoding: .utf8)
    }

    // Whether a transmission from a file (t=f) whose data was read but could not be used gets the
    // same reply as a file that could not be read. A file named by t=f may lie anywhere outside
    // the deny list. kitty answers data that cannot be decoded with the decoder's error, such as
    // “EBADPNG:Not a PNG file”, which tells a program, perhaps on a remote host, what kind of
    // data a file holds. Every failure after the path is accepted therefore gets the read
    // failure. A transmission that succeeds is still answered OK, as in kitty, so this does not
    // hide that a readable file exists. Temporary files, which must be in a temporary directory
    // and have “tty-graphics-protocol” in their path, and shared memory objects get kitty's
    // replies.
    private static let fileMediumAnswersEveryFailureAlike = true

    // Whether a file transmission (t=f) asks for something a file may be read for: a whole PNG
    // file, uncompressed (f=100, no o, no S, no O). kitty also reads raw pixels, compressed data
    // and any part of a file. A file named by t=f may lie anywhere outside the deny list, and
    // those options let a program, perhaps on a remote host, learn a file's exact size (by
    // asking for a few raw pixels at growing offsets) or put any file's bytes on the screen as
    // pixels. zlib is refused too because git stores its objects as zlib streams. Every program
    // seen using t=f sends whole PNG files, and sends anything else through t=t, t=s or t=d.
    static func fileMediumKeysAreAllowed(_ command: KittyImageCommand.ImageTransmission) -> Bool {
        return command.format == .png &&
            command.compression == .uncompressed &&
            command.offset == 0 &&
            command.size == 0
    }

    // The eight bytes every PNG file begins with.
    private static let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    // Whether the file open as `fd` begins with the PNG signature.
    private static func fileBeginsWithPNGSignature(_ fd: Int32) -> Bool {
        var bytes = [UInt8](repeating: 0, count: pngSignature.count)
        var used = 0
        while used < bytes.count {
            let n = bytes.withUnsafeMutableBytes { buffer in
                pread(fd, buffer.baseAddress! + used, buffer.count - used, off_t(used))
            }
            if n < 0 && errno == EINTR {
                continue
            }
            if n <= 0 {
                return false
            }
            used += n
        }
        return bytes == pngSignature
    }

    // Inflates the transmission's data when it is compressed and then decodes it, whatever
    // medium it came from, as kitty's process_image_data does. `data` is the decoded payload of
    // a direct transmission or the bytes read from a file or shared memory object.
    private func processTransmittedData(_ command: KittyImageCommand.ImageTransmission,
                                        data compressedOrRaw: Data,
                                        query: Bool) -> String? {
        DLog("processTransmittedData BEGIN - id=\(command.identifier) (0x\(String(command.identifier, radix: 16))) format=\(command.format) compression=\(command.compression) dataLength=\(compressedOrRaw.count)")
        let data: Data
        switch inflatedIfCompressed(compressedOrRaw, of: command) {
        case .read(let inflated):
            data = inflated
        case .failed(let error):
            DLog("processTransmittedData: ERROR - \(error)")
            return error
        }
        DLog("processTransmittedData: \(data.count) bytes after inflating")
        let result = handle(command: command, data: data, query: query)
        DLog("processTransmittedData END - handle returned error=\(String(describing: result))")
        return result
    }

    private enum InflatedPayload {
        case inflated(Data)
        case failed(String)
    }

    // kitty's name for a zlib result code in its error replies.
    private static func zlibErrorName(_ code: Int32) -> String {
        switch code {
        case Z_STREAM_ERROR:
            return "Z_STREAM_ERROR"
        case Z_DATA_ERROR:
            return "Z_DATA_ERROR"
        case Z_MEM_ERROR:
            return "Z_MEM_ERROR"
        case Z_BUF_ERROR:
            return "Z_BUF_ERROR"
        case Z_VERSION_ERROR:
            return "Z_VERSION_ERROR"
        default:
            return "Unknown error: \(code)"
        }
    }

    private static func inflateError(_ code: Int32) -> String {
        return "EINVAL:Failed to inflate image data with error: \(zlibErrorName(code))"
    }

    // Inflates a zlib-compressed payload. Raw pixels are inflated as kitty inflates them: in one
    // call into a buffer of exactly the size the image needs, so a stream that holds more
    // fails with Z_BUF_ERROR and one that holds less fails with a size mismatch. A PNG's size is
    // not known before it is inflated, so it may inflate to anything up to the data limit. This
    // differs from kitty, which inflates a PNG into a buffer of exactly S bytes (102400 when S
    // is absent), so that in kitty a compressed PNG loads only when S is its inflated size, and
    // never from a file read with S set to the compressed size.
    private func inflatePayload(_ compressed: Data,
                                of command: KittyImageCommand.ImageTransmission) -> InflatedPayload {
        guard let bytesPerPixel = command.format.rawBytesPerPixel else {
            switch inflate(data: compressed, limit: maximumDataSize) {
            case .inflated(let data):
                return .inflated(data)
            case .exceededLimit:
                return .failed(Self.dataTooLargeError)
            case .failed(let code):
                return .failed(Self.inflateError(code))
            }
        }
        // The width and height were checked to be at most 10000 when the transmission started.
        let (pixels, pixelsOverflow) = Int(command.width).multipliedReportingOverflow(by: Int(command.height))
        let (expectedSize, sizeOverflow) = pixels.multipliedReportingOverflow(by: bytesPerPixel)
        guard !pixelsOverflow, !sizeOverflow, expectedSize <= maximumDataSize else {
            // The buffer is never allocated beyond the limit on one transmission's data.
            RLog("inflatePayload: ERROR - \(command.width)x\(command.height) needs more than \(maximumDataSize) bytes")
            return .failed(Self.dataTooLargeError)
        }
        return Self.inflate(compressed, exactSize: expectedSize)
    }

    // One inflate call with Z_FINISH into a buffer of `exactSize` bytes, as kitty's inflate_zlib
    // makes. `exactSize` is positive.
    private static func inflate(_ compressed: Data, exactSize: Int) -> InflatedPayload {
        guard exactSize > 0, compressed.count <= Int(uInt.max), exactSize <= Int(uInt.max) else {
            return .failed(inflateError(Z_BUF_ERROR))
        }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: exactSize, alignment: 1)
        let outcome = compressed.withUnsafeBytes { (input: UnsafeRawBufferPointer) -> (Int32, Int32, uInt) in
            var z = z_stream()
            z.zalloc = nil
            z.zfree = nil
            z.opaque = nil
            // zlib keeps a pointer into the input for the whole call, which happens inside
            // withUnsafeBytes, where the pointer is valid.
            z.next_in = UnsafeMutablePointer<Bytef>(mutating: input.bindMemory(to: Bytef.self).baseAddress)
            z.avail_in = uInt(input.count)
            z.next_out = buffer.assumingMemoryBound(to: Bytef.self)
            z.avail_out = uInt(exactSize)
            let initResult = inflateInit_(&z, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
            guard initResult == Z_OK else {
                return (initResult, initResult, z.avail_out)
            }
            let result = zlib.inflate(&z, Z_FINISH)
            let remaining = z.avail_out
            inflateEnd(&z)
            return (Z_OK, result, remaining)
        }
        let (initResult, result, remaining) = outcome
        guard initResult == Z_OK else {
            buffer.deallocate()
            return .failed("ENOMEM:Failed to initialize inflate with error: \(zlibErrorName(initResult))")
        }
        guard result == Z_STREAM_END else {
            buffer.deallocate()
            return .failed(inflateError(result))
        }
        guard remaining == 0 else {
            buffer.deallocate()
            return .failed("EINVAL:Image data size post inflation does not match expected size")
        }
        return .inflated(Data(bytesNoCopy: buffer, count: exactSize, deallocator: .custom { pointer, _ in
            pointer.deallocate()
        }))
    }

    private func handle(command: KittyImageCommand.ImageTransmission,
                        data: Data,
                        query: Bool) -> String? {
        DLog("handle BEGIN - id=\(command.identifier) (0x\(String(command.identifier, radix: 16))) format=\(command.format) dataLength=\(data.count) width=\(command.width) height=\(command.height)")
        let decoded: iTermImage?
        var indexedPixels: IndexedPixels?
        if let bytesPerPixel = command.format.rawBytesPerPixel {
            let (pixels, pixelsOverflow) = command.width.multipliedReportingOverflow(by: command.height)
            let (needed, neededOverflow) = pixels.multipliedReportingOverflow(by: UInt(bytesPerPixel))
            guard !pixelsOverflow, !neededOverflow else {
                return Self.imageTooLargeError
            }
            if UInt(data.count) < needed {
                RLog("handle: ERROR - insufficient image data: \(data.count) < \(needed)")
                if command.medium != .direct {
                    // As in kitty, how much a file held is not told to the program, which may not
                    // be allowed to learn it.
                    return Self.fileReadFailedError
                }
                return "ENODATA:Insufficient image data: \(data.count) < \(needed)"
            }
            if command.format.isIndexed {
                // The index bytes are kept so that the image can be drawn again in new colors
                // when the palette changes, as kitty draws it from the palette each time.
                let pixels = IndexedPixels(indices: Data(data.prefix(Int(needed))),
                                           width: command.width,
                                           height: command.height,
                                           hasAlpha: command.format == .indexed16,
                                           palette: freshIndexedColorPalette())
                indexedPixels = pixels
                decoded = image(of: pixels)
            } else {
                decoded = image(data: data, bpp: UInt(bytesPerPixel), width: command.width, height: command.height)
            }
        } else if case .unknown(let format) = command.format {
            return "EINVAL:Unknown image format: \(format)"
        } else {
            switch Self.pngCheck(data) {
            case .refused(let error):
                RLog("handle: ERROR - \(error)")
                return error
            case .readable(let end):
                decoded = iTermImage(compressedData: end.map { Self.png(data, endingAt: $0) } ?? data)
            }
        }
        guard let image = decoded else {
            RLog("handle: ERROR - could not create image (format=\(command.format), dataLength=\(data.count))")
            return Self.undecodableImageError
        }
        DLog("handle: created image with size=\(image.size)")
        transmissionDidFinish(image: Image(metadata: command, image: ReferenceContainer(image), indexed: indexedPixels),
                              query: query)
        DLog("handle END - success")
        return nil
    }

    // The palette as the delegate gives it now. It is read from the delegate again only when a
    // color it is made from may have changed since it was last read.
    private func freshIndexedColorPalette() -> KittyIndexedColorPalette {
        if !indexedColorPaletteMayBeStale, let indexedColorPalette {
            return indexedColorPalette
        }
        let palette = delegate?.kittyImageControllerIndexedColorPalette?() ?? .black
        if let indexedColorPalette, !indexedColorPalette.hasSameColors(as: palette) {
            // The images already drawn were made with the previous palette, so the next frame
            // must make them again, even when an image loading now is what read the palette.
            indexedImagesNeedRecolor = true
        }
        indexedColorPalette = palette
        indexedColorPaletteMayBeStale = false
        indexedColorPaletteReadCount += 1
        return palette
    }

    // The bitmap of an indexed image in the colors of its palette.
    private func image(of pixels: IndexedPixels) -> iTermImage? {
        let rgba = pixels.palette.rgba(fromIndexed: pixels.indices,
                                       pixelCount: Int(pixels.width * pixels.height),
                                       hasAlpha: pixels.hasAlpha)
        return image(data: rgba,
                     bpp: 4,
                     width: pixels.width,
                     height: pixels.height,
                     colorSpace: pixels.palette.colorSpace.cgColorSpace)
    }

    // The palette that drawn indexed images show: the one last read. Building the draws never
    // reads the palette again by itself, so the many synchronizations a burst of color changes
    // causes cost nothing; the palette is read again when an indexed image loads and in
    // applyPendingIndexedColorChange(), before a frame is drawn.
    private func appliedIndexedColorPalette() -> KittyIndexedColorPalette {
        return indexedColorPalette ?? freshIndexedColorPalette()
    }

    // Called when a color that the palette of indexed images is made from may have changed: a
    // color of the color map, or a setting that decides which colors the special indices use.
    // It only records that the palette may be stale. Returns whether the draws show an indexed
    // image, in which case the caller asks for a frame to be drawn, so that
    // applyPendingIndexedColorChange() runs.
    @objc
    func indexedColorsMayHaveChanged() -> Bool {
        indexedColorPaletteMayBeStale = true
        return cachedDrawsShowIndexedImages
    }

    // Called before a frame is drawn. kitty looks the colors of an indexed image up each time it
    // draws it, so when a color may have changed since the palette was read, the palette is read
    // again. When it differs from the palette the drawn images were made with (whether this
    // read or the load of an image found that), the draws are discarded so that the next build
    // makes those images again in the new colors. Any number of changes between two frames
    // therefore cost one palette read and one recoloring of each drawn indexed image. With no
    // indexed image in the store, or no change since the last frame, this only checks the count
    // and two flags. Returns whether the draws were discarded.
    @objc
    func applyPendingIndexedColorChange() -> Bool {
        guard storedIndexedImageCount > 0, indexedColorPaletteMayBeStale || indexedImagesNeedRecolor else {
            return false
        }
        indexedColorApplyWork += 1
        if indexedColorPaletteMayBeStale {
            _ = freshIndexedColorPalette()
        }
        guard indexedImagesNeedRecolor else {
            return false
        }
        indexedImagesNeedRecolor = false
        guard cachedDrawsShowIndexedImages else {
            return false
        }
        cachedDraws = nil
        return true
    }

    // Makes the bitmap of each indexed image among `placements` again when the palette has
    // changed since the bitmap was made, giving it a new rendition id. Returns whether any of the
    // placements shows an indexed image.
    private func recolorIndexedImages(of placements: [Placement]) -> Bool {
        var showsIndexedImage = false
        var checked = Set<UUID>()
        for placement in placements {
            guard let pixels = placement.image.indexed else {
                continue
            }
            showsIndexedImage = true
            guard checked.insert(placement.image.uniqueId).inserted else {
                continue
            }
            let palette = appliedIndexedColorPalette()
            if pixels.palette.hasSameColors(as: palette) {
                continue
            }
            let previousPalette = pixels.palette
            pixels.palette = palette
            guard let recolored = image(of: pixels) else {
                pixels.palette = previousPalette
                continue
            }
            // Every copy of the image shares this container, so the stored image and all of its
            // placements show the new bitmap.
            placement.image.image.value = recolored
            pixels.renditionId = UUID()
            indexedImageRecolorCount += 1
        }
        return showsIndexedImage
    }

    // kitty's PNG reader is libpng, which reads the signature, then every chunk before the image
    // data, then the image data chunks, and stops when the image is complete. It fails with a
    // reply naming truncation when the data ends before what it needs to read.
    private static let truncatedPNGError = "EBADPNG:PNG data is truncated: not enough bytes to satisfy read request"

    // The reply when image data passes every check above but cannot be decoded. libpng's reply
    // for such a PNG names the problem it met, which iTerm2 cannot know.
    private static let undecodableImageError = "EBADPNG:Invalid PNG data"

    // What libpng, kitty's PNG reader, would make of PNG data, as far as iTerm2 can tell before
    // ImageIO decodes it.
    enum PNGCheck {
        // kitty refuses the data with this reply.
        case refused(String)
        // The data is left to ImageIO. `end` is nil when libpng would read up to the end of the
        // first run of image data chunks. Otherwise the data is cut short in a later chunk of that
        // run, which libpng never reads because it stopped before it (at the end of the compressed
        // stream, at a zlib error after the image was complete, or when its first attempt after
        // the image was complete gave nothing; see imageDataReading(_:chunks:)), and `end` is the
        // number of bytes libpng reads: up to the end of the chunk where it stopped.
        case readable(end: Int?)
    }

    // PNG data that libpng would refuse because the signature is wrong or the data ends before
    // libpng is done with the first run of image data chunks, or that kitty refuses because the
    // image is wider or taller than 10000 pixels, gets kitty's reply. Data that passes is left to
    // ImageIO. libpng reads the chunks before the image data and then the image header's size,
    // which kitty checks, before it reads the image data, so the errors are found in that order.
    static func pngCheck(_ data: Data) -> PNGCheck {
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> PNGCheck in
            let bytes = raw.bindMemory(to: UInt8.self)
            guard bytes.count >= 8 else {
                return .refused(truncatedPNGError)
            }
            let signature: [UInt8] = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
            // libpng compares the first four bytes to tell data that is not a PNG from a PNG
            // whose line endings were changed.
            guard (0..<4).allSatisfy({ bytes[$0] == signature[$0] }) else {
                return .refused("EBADPNG:Not a PNG file")
            }
            guard (4..<8).allSatisfy({ bytes[$0] == signature[$0] }) else {
                return .refused("EBADPNG:PNG file corrupted by ASCII conversion")
            }
            switch pngTruncation(bytes) {
            case .beforeImageData:
                return .refused(truncatedPNGError)
            case .inImageData:
                return .refused(pngIsTooLarge(bytes) ? pngTooLargeError : truncatedPNGError)
            case .notEnoughImageData:
                return .refused(pngIsTooLarge(bytes) ? pngTooLargeError : notEnoughImageDataError)
            case .afterReadingStops(let end):
                return pngIsTooLarge(bytes) ? .refused(pngTooLargeError) : .readable(end: end)
            case .none:
                return pngIsTooLarge(bytes) ? .refused(pngTooLargeError) : .readable(end: nil)
            }
        }
    }

    // The first `end` bytes of `data`, which end with a whole chunk, followed by an image end
    // (IEND) chunk, so that ImageIO gets a complete file made of what libpng reads.
    private static func png(_ data: Data, endingAt end: Int) -> Data {
        let imageEnd: [UInt8] = [0, 0, 0, 0, 0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82]
        return data.prefix(end) + Data(imageEnd)
    }

    private static let pngTooLargeError = "ENOMEM:PNG image is too large"

    // libpng's error, which kitty sends as its reply, when the compressed image data ends before
    // the image is complete.
    private static let notEnoughImageDataError = "EBADPNG:Not enough image data"

    // Whether the image header (IHDR), which libpng requires to be the first chunk, gives a width
    // or a height greater than kitty's 10000. The header's data begins with the width and the
    // height, each four big-endian bytes, after the chunk's length and type. The caller has
    // found the bytes up to the first image data chunk present.
    private static func pngIsTooLarge(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        guard bytes.count >= 24,
              bytes[12] == UInt8(ascii: "I"), bytes[13] == UInt8(ascii: "H"),
              bytes[14] == UInt8(ascii: "D"), bytes[15] == UInt8(ascii: "R") else {
            return false
        }
        func bigEndian(at offset: Int) -> UInt32 {
            return (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16) |
                (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
        }
        let limit = UInt32(maximumImageDimension)
        return bigEndian(at: 16) > limit || bigEndian(at: 20) > limit
    }

    private enum PNGTruncation {
        // The data ends before the first image data (IDAT) chunk's length and type.
        case beforeImageData
        // The data ends inside the first run of image data chunks, in a chunk libpng reads.
        case inImageData
        // The data ends inside the first run of image data chunks, in a chunk after the one where
        // libpng stops reading, which ends `end` bytes into the data.
        case afterReadingStops(end: Int)
        // The data ends inside the first run of image data chunks, after the compressed stream
        // ended in an earlier chunk before the image was complete, where libpng fails.
        case notEnoughImageData
        case none
    }

    // Where PNG data ends early, if it ends before libpng is done with its first run of image
    // data (IDAT) chunks, counting every chunk before the run and each chunk of the run whole,
    // with its CRC. Each chunk is a four-byte big-endian length, a four-byte type, the data and a
    // four-byte CRC. libpng stops reading the run at the chunk where it finds the end of the
    // image (see imageDataReading(_:chunks:)), so data cut short in a chunk after that one is
    // not truncated for libpng.
    private static func pngTruncation(_ bytes: UnsafeBufferPointer<UInt8>) -> PNGTruncation {
        var position = 8
        // The ranges of the data of the whole image data chunks of the first run so far.
        var imageDataChunks = [Range<Int>]()
        while true {
            let seenImageData = !imageDataChunks.isEmpty
            guard bytes.count - position >= 8 else {
                // After the image data libpng reads no further, so a missing end chunk is fine.
                return seenImageData ? .none : .beforeImageData
            }
            let length = (Int(bytes[position]) << 24) | (Int(bytes[position + 1]) << 16) |
                (Int(bytes[position + 2]) << 8) | Int(bytes[position + 3])
            let isImageData = bytes[position + 4] == UInt8(ascii: "I") &&
                bytes[position + 5] == UInt8(ascii: "D") &&
                bytes[position + 6] == UInt8(ascii: "A") &&
                bytes[position + 7] == UInt8(ascii: "T")
            if seenImageData && !isImageData {
                return .none
            }
            if length > 0x7fffffff {
                // libpng refuses such a length as corrupt, not as truncated.
                return .none
            }
            if bytes.count - position - 8 < length + 4 {
                guard isImageData else {
                    return .beforeImageData
                }
                switch imageDataReading(bytes, chunks: imageDataChunks) {
                case .stops(let end):
                    return .afterReadingStops(end: end)
                case .endsBeforeTheImage:
                    return .notEnoughImageData
                case .readsPast:
                    return .inImageData
                }
            }
            if isImageData {
                imageDataChunks.append(position + 8..<position + 8 + length)
            }
            position += 12 + length
        }
    }

    // The size of libpng's buffer for what it inflates after the image is complete
    // (PNG_INFLATE_BUF_SIZE).
    private static let libpngTrailingInflateBufferSize = 1024

    // The most bytes inflated here after the image is complete while looking for the end of the
    // compressed stream. libpng has no such limit; it bounds the work done on data a program
    // sends. Data whose stream goes on past it is refused as truncated, where libpng would go on
    // inflating and might find the stream's end in a later whole chunk.
    private static let maximumTrailingInflatedBytes = 16 * 1024 * 1024

    // How libpng reads the image data chunks before a chunk that is cut short.
    private enum ImageDataReading {
        // libpng stops in the whole chunks, `end` bytes into the data: the end of the chunk it
        // stops in, CRC included.
        case stops(end: Int)
        // The compressed stream ends in the whole chunks before the image is complete, which
        // libpng refuses.
        case endsBeforeTheImage
        // libpng reads into the cut chunk (or the image header cannot be read, or the stream
        // cannot be inflated), so the data is refused as truncated.
        case readsPast
    }

    // How libpng 1.6, through png_read_image as kitty calls it, reads the whole image data chunks
    // `chunks` (the ranges of their data). It inflates them in order into the image's scan lines,
    // reading the next chunk whenever it runs out of input, and fails when the stream ends before
    // the scan lines are complete. Once they are, png_read_finish_IDAT keeps inflating into a
    // buffer of libpngTrailingInflateBufferSize bytes while the stream has not ended: it stops at
    // the stream's end, at a zlib error (a warning at that point), or when its first attempt
    // gives no byte; once any byte comes it goes on, reading further chunks as it needs them,
    // until one of the others. Then it reads to the end of the chunk it is in. libpng reads a
    // chunk's data in pieces of up to 8192 bytes, so its first attempt after the image is complete
    // sees at most one piece of up to 8192 bytes (what is left of its current piece, or a new
    // piece when none is left), while this sees the rest of the whole chunk; so this can go on
    // where libpng stops, never the reverse. The inflated bytes are not kept, and the work is
    // bounded by the image's size, which the header gives and the caller limits, plus
    // maximumTrailingInflatedBytes.
    private static func imageDataReading(_ bytes: UnsafeBufferPointer<UInt8>,
                                         chunks: [Range<Int>]) -> ImageDataReading {
        guard let imageSize = pngInflatedImageSize(bytes), !chunks.isEmpty else {
            return .readsPast
        }
        var z = z_stream()
        guard inflateInit_(&z, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            return .readsPast
        }
        defer {
            inflateEnd(&z)
        }
        let bufferSize = 16384
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer {
            buffer.deallocate()
        }
        var inflated = 0
        // The bytes inflated after the scan lines were complete.
        var trailing = 0
        for chunk in chunks {
            // The CRC follows the chunk's data.
            let chunkEnd = chunk.upperBound + 4
            z.next_in = UnsafeMutablePointer(mutating: bytes.baseAddress! + chunk.lowerBound)
            z.avail_in = uInt(chunk.count)
            while z.avail_in > 0 {
                let finishing = inflated >= imageSize
                let capacity = finishing ? libpngTrailingInflateBufferSize : min(bufferSize, imageSize - inflated)
                z.next_out = buffer
                z.avail_out = uInt(capacity)
                let result = zlib.inflate(&z, Z_NO_FLUSH)
                let produced = capacity - Int(z.avail_out)
                inflated += finishing ? 0 : produced
                if result == Z_STREAM_END {
                    return inflated >= imageSize || finishing ? .stops(end: chunkEnd) : .endsBeforeTheImage
                }
                guard result == Z_OK else {
                    // While reading the scan lines libpng fails with zlib's message, which is not
                    // known here; afterwards it only warns and stops.
                    return finishing ? .stops(end: chunkEnd) : .readsPast
                }
                if finishing {
                    if trailing == 0 && produced == 0 {
                        return .stops(end: chunkEnd)
                    }
                    trailing += produced
                    if trailing > maximumTrailingInflatedBytes {
                        return .readsPast
                    }
                }
            }
        }
        return .readsPast
    }

    // The number of bytes of the image's scan lines, each with its filter byte, that the
    // compressed image data inflates to, from the image header (IHDR), which libpng requires to be
    // the first chunk. It is nil when the header is missing, the width or height is 0 or over
    // kitty's limit, the color type is not one of 0, 2, 3, 4 and 6, or the bit depth is not one
    // of 1, 2, 4, 8 and 16. It does not check that the bit depth suits the color type, the
    // compression and filter method bytes, or an interlace method above 1, which counts as none;
    // libpng refuses those.
    private static func pngInflatedImageSize(_ bytes: UnsafeBufferPointer<UInt8>) -> Int? {
        guard bytes.count >= 29,
              bytes[12] == UInt8(ascii: "I"), bytes[13] == UInt8(ascii: "H"),
              bytes[14] == UInt8(ascii: "D"), bytes[15] == UInt8(ascii: "R") else {
            return nil
        }
        func bigEndian(at offset: Int) -> Int {
            return (Int(bytes[offset]) << 24) | (Int(bytes[offset + 1]) << 16) |
                (Int(bytes[offset + 2]) << 8) | Int(bytes[offset + 3])
        }
        let width = bigEndian(at: 16)
        let height = bigEndian(at: 20)
        let bitDepth = Int(bytes[24])
        let channels: Int
        switch bytes[25] {
        case 0, 3: channels = 1
        case 2: channels = 3
        case 4: channels = 2
        case 6: channels = 4
        default: return nil
        }
        guard width > 0, height > 0,
              width <= Int(maximumImageDimension), height <= Int(maximumImageDimension),
              [1, 2, 4, 8, 16].contains(bitDepth) else {
            return nil
        }
        let bitsPerPixel = channels * bitDepth
        func scanLinesSize(width: Int, height: Int) -> Int {
            guard width > 0, height > 0 else {
                return 0
            }
            return height * (1 + (width * bitsPerPixel + 7) / 8)
        }
        guard bytes[28] == 1 else {
            return scanLinesSize(width: width, height: height)
        }
        // Adam7 interlacing stores seven passes, each a smaller image: its first column and row
        // and its steps between columns and rows.
        let passes = [(0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4), (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2)]
        return passes.reduce(0) { total, pass in
            let (firstColumn, firstRow, columnStep, rowStep) = pass
            return total + scanLinesSize(width: (width - firstColumn + columnStep - 1) / columnStep,
                                         height: (height - firstRow + rowStep - 1) / rowStep)
        }
    }

    private func transmissionDidFinish(image: Image, query: Bool) {
        if query {
            // A query only checks that the image could be loaded. As in kitty, nothing is stored,
            // so no later command can display the queried image.
            DLog("transmissionDidFinish: not storing the image of a query")
            return
        }
        var image = image
        let key: UInt64
        if image.metadata.identifier != 0 {
            DLog("transmissionDidFinish: storing image with identifier=\(image.metadata.identifier) (0x\(String(image.metadata.identifier, radix: 16))) cost=\(image.cost)")
            key = UInt64(image.metadata.identifier)
            if let previous = unloadedImages.removeValue(forKey: image.metadata.identifier) {
                // The image was recorded without data when its transmission started. Sending an
                // image again under an id that is in use replaces its pixels but, as in kitty,
                // keeps its number and its place among images with the same number. The new
                // transmission has no number of its own: a command naming both an id and a number
                // is refused before it gets here, and an id chosen for a command that named only a
                // number is always one that no image has, whose entry holds that number.
                image.metadata.imageNumber = previous.imageNumber
                image.sequence = previous.sequence
            }
        } else {
            key = nextIdlessImageKey
            nextIdlessImageKey += 1
            lastIdlessImageKey = key
            DLog("transmissionDidFinish: storing image with no id under key=0x\(String(key, radix: 16))")
        }
        // As in kitty, when the new image takes the store over its budget, every image that has no
        // placements goes first, even one with an id. The cache then evicts the least recently used
        // images until the total fits.
        let projectedCost = _images.totalCost - (_images.cost(forKey: key) ?? 0) + image.cost
        if projectedCost > _images.maximumSize {
            removeImages { candidateKey, candidate in
                candidateKey != key && placementCount(ofImageWithUniqueId: candidate.uniqueId) == 0
            }
        }
        image.animationSlot.pendingControl = pendingControlOfTransmission
        if handleEvictions(storeImage(image, key: key)) {
            placementsChangedByTransmission = true
        }
        DLog("transmissionDidFinish: total images in cache: \(_images.keys.count)")
    }

    // Frees the images that can no longer be used, as kitty does when a transmission starts and
    // after every query: images with no id and no placements, and images left without data by a
    // transmission that failed or was abandoned.
    private func freeImagesWithoutData() {
        removeImages { _, candidate in
            candidate.metadata.identifier == 0 &&
            placementCount(ofImageWithUniqueId: candidate.uniqueId) == 0
        }
        unloadedImages.removeAll()
    }

    // Called when a transmission starts: a single-chunk transmission, or the first chunk of a
    // chunked one. As kitty does when it starts loading an image, this frees the images that
    // can no longer be used. Then, unless this is a query, the image stored under the
    // transmission's id is deleted with all its placements, direct and virtual, even if the new
    // data later fails to load; an id no image has is recorded as an image without data, which
    // it remains until the transmission succeeds.
    private func transmissionWillStart(_ command: KittyImageCommand.ImageTransmission, query: Bool) {
        freeImagesWithoutData()
        guard !query, command.identifier != 0 else {
            return
        }
        let key = UInt64(command.identifier)
        guard let previous = _images.peek(key) else {
            unloadedImages[command.identifier] = (imageNumber: command.imageNumber,
                                                  sequence: Image.allocateSequence())
            return
        }
        DLog("transmissionWillStart: deleting image \(command.identifier) and its placements")
        if removePlacements(ofImageWithUniqueId: previous.uniqueId) {
            placementsChangedByTransmission = true
        }
        deleteImage(forKey: key)
        unloadedImages[command.identifier] = (imageNumber: previous.metadata.imageNumber,
                                              sequence: previous.sequence)
    }

    // Stores `image` under `key`, replacing any image stored there, and returns the images the
    // store evicted to stay within its budget, which may include `image` itself.
    private func storeImage(_ image: Image, key: UInt64) -> [(UInt64, Image)] {
        if _images.peek(key)?.indexed != nil {
            storedIndexedImageCount -= 1
        }
        let evicted = _images.insert(key: key, value: image, cost: image.cost)
        if image.indexed != nil {
            storedIndexedImageCount += 1
        }
        storedIndexedImageCount -= evicted.filter { $0.1.indexed != nil }.count
        return evicted
    }

    // Deleting an image also drops the placements of it that folds and portholes hold: they
    // could never be put back, and they would keep the image's bitmap in memory outside the
    // store's budget.
    private func deleteImage(forKey key: UInt64) {
        guard let image = _images.peek(key) else {
            return
        }
        if image.indexed != nil {
            storedIndexedImageCount -= 1
        }
        _images.delete(forKey: key)
        dropHeldPlacements { $0.image.uniqueId == image.uniqueId }
    }

    private func deleteAllImages() {
        _images.removeAll()
        storedIndexedImageCount = 0
        dropHeldPlacements { _ in true }
    }

    // Deletes the stored images that pass `test`, which gets each image's key and the image.
    // The caller makes sure they have no placements.
    private func removeImages(where test: (UInt64, Image) -> Bool) {
        let keys = _images.compactMap { key, image in test(key, image) ? key : nil }
        for key in keys {
            DLog("removeImages: removing image under key=0x\(String(key, radix: 16))")
            deleteImage(forKey: key)
        }
    }

    // Deletes each stored image whose unique id is in `uniqueIds` and that has no placements.
    private func removeImagesWithoutPlacements(_ uniqueIds: Set<UUID>) {
        guard !uniqueIds.isEmpty else {
            return
        }
        removeImages { _, image in
            uniqueIds.contains(image.uniqueId) && placementCount(ofImageWithUniqueId: image.uniqueId) == 0
        }
    }

    // Removes the placements of evicted images, as kitty does when it removes an image over its
    // quota, and drops those that folds and portholes hold. Returns whether any stored placements
    // were removed.
    private func handleEvictions(_ kvps: [(UInt64, Image)]) -> Bool {
        var removedAny = false
        for kvp in kvps {
            kvp.1.image.value = nil
            dropHeldPlacements { $0.image.uniqueId == kvp.1.uniqueId }
            if removePlacements(ofImageWithUniqueId: kvp.1.uniqueId) {
                removedAny = true
            }
        }
        return removedAny
    }

    private func dataByAddingAlphaTo3bppData(_ data: Data, _ alpha: UInt8) -> Data {
        var rgbaData = Data(capacity: (data.count / 3) * 4)
        for i in stride(from: 0, to: data.count, by: 3) {
            rgbaData.append(contentsOf: data[i..<i+3])
            rgbaData.append(alpha)
        }
        return rgbaData
    }

    // `colorSpace` is the color space of the pixels, sRGB when it is nil.
    private func image(data rawData: Data,
                       bpp: UInt,
                       width: UInt,
                       height: UInt,
                       colorSpace pixelColorSpace: CGColorSpace? = nil) -> iTermImage? {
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

        let colorSpace = pixelColorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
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

    // Returns nil if the data is not a complete zlib stream or its output would exceed the limit
    // on one transmission's data.
    func inflate(data compressedData: Data) -> Data? {
        if case .inflated(let data) = inflate(data: compressedData, limit: maximumDataSize) {
            return data
        }
        return nil
    }

    private enum StreamingInflateResult {
        case inflated(Data)
        // The output would exceed the limit.
        case exceededLimit
        // zlib failed with this result code. Input that ends before the stream does is
        // Z_BUF_ERROR, as kitty's single inflate call reports it.
        case failed(Int32)
    }

    private func inflate(data compressedData: Data, limit: Int) -> StreamingInflateResult {
        DLog("inflate: compressedDataLength=\(compressedData.count) limit=\(limit)")
        guard !compressedData.isEmpty else {
            DLog("inflate: FAILED - input is empty")
            return .failed(Z_BUF_ERROR)
        }
        guard compressedData.count <= Int(uInt.max) else {
            DLog("inflate: FAILED - input length \(compressedData.count) is too long")
            return .exceededLimit
        }
        // zlib keeps a pointer into the input for the whole decompression, so all of it happens
        // inside withUnsafeBytes: the pointer is not valid once the closure returns.
        return compressedData.withUnsafeBytes { (input: UnsafeRawBufferPointer) -> StreamingInflateResult in
            var z = z_stream()
            z.zalloc = nil
            z.zfree = nil
            z.opaque = nil
            z.next_in = UnsafeMutablePointer<Bytef>(mutating: input.bindMemory(to: Bytef.self).baseAddress)
            z.avail_in = uInt(input.count)

            let initResult = inflateInit_(&z, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
            if initResult != Z_OK {
                DLog("inflate: FAILED inflateInit - result=\(initResult)")
                return .failed(initResult)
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
                        return .exceededLimit
                    }
                    decompressedData.append(buffer, count: bytesDecompressed)
                    if result == Z_STREAM_END {
                        DLog("inflate: success - decompressedLength=\(decompressedData.count)")
                        return .inflated(decompressedData)
                    }
                case Z_BUF_ERROR:
                    // No progress was possible. The output buffer is always empty here, so the
                    // input ran out before the stream ended: it was truncated. Calling again
                    // would return Z_BUF_ERROR forever.
                    DLog("inflate: FAILED - stream truncated (avail_in=\(z.avail_in))")
                    return .failed(Z_BUF_ERROR)
                default:
                    // Z_NEED_DICT, Z_STREAM_ERROR, Z_DATA_ERROR, Z_MEM_ERROR: not a usable stream.
                    DLog("inflate: FAILED during decompression - result=\(result)")
                    return .failed(result)
                }
            }
        }
    }

    // Reads the data of a file transmission (t=f) from the absolute path the payload names, or
    // returns nil when it cannot be read. The path is resolved and refused if it lies in a denied
    // directory before the file is opened, and checked again once the file is open. Only a file
    // that begins with the PNG signature is read (see fileMediumKeysAreAllowed).
    private func readFileMedium(_ command: KittyImageCommand.ImageTransmission,
                                name: String) -> Data? {
        // A relative path would be resolved against iTerm2's own working directory, which the
        // program can't know (it is / when iTerm2 is opened from the Finder, and the home
        // directory when it is opened from a shell there). Every program seen using t=f sends an
        // absolute path.
        guard name.hasPrefix("/") else {
            RLog("readFileMedium: ERROR - the path is not absolute")
            return nil
        }
        let path = Self.resolvedFileTransmissionURL(name).path
        DLog("readFileMedium: id=\(command.identifier) path=\(path)")
        guard !Self.fileTransmissionPathIsDenied(path) else {
            RLog("readFileMedium: ERROR - the path is in a denied directory")
            return nil
        }
        let budget = maximumDataSize
        return readRegularFile(command, path: path, opened: { fd, openedFile in
            // Something may have replaced a directory in the path with a symlink after the path
            // was checked. The path of the file actually opened, as the system reports it for
            // the descriptor, must not be in a denied directory. This must come before anything
            // below looks the name up again: for a file with several hard links, F_GETPATH
            // reports the name looked up most recently, so resolving or stat-ing the name first
            // would make it report the allowed name.
            var openedPath = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            guard fcntl(fd, F_GETPATH, &openedPath) != -1 else {
                RLog("readFileMedium: ERROR - F_GETPATH failed: \(String(cString: strerror(errno)))")
                return false
            }
            guard !Self.fileTransmissionPathIsDenied(String(cString: openedPath)) else {
                RLog("readFileMedium: ERROR - the opened file is in a denied directory")
                return false
            }
            // The name must also still resolve to an allowed path that is the file that was
            // opened.
            let again = Self.resolvedFileTransmissionURL(name).path
            guard !Self.fileTransmissionPathIsDenied(again) else {
                RLog("readFileMedium: ERROR - the path now resolves into a denied directory")
                return false
            }
            var current = stat()
            guard stat(again, &current) == 0,
                  current.st_dev == openedFile.st_dev,
                  current.st_ino == openedFile.st_ino else {
                RLog("readFileMedium: ERROR - the path no longer names the file that was opened")
                return false
            }
            // Only a PNG is read, and the signature is checked before the size, so a file that
            // is not a PNG gets the same failure whatever its size.
            guard Self.fileBeginsWithPNGSignature(fd) else {
                RLog("readFileMedium: ERROR - the file is not a PNG")
                return false
            }
            // A PNG larger than the data budget is refused, so that t=f, which can name a file
            // anywhere outside the deny list, never reads part of a large file. kitty reads part
            // of any file, as iTerm2 does for temporary files and shared memory.
            guard openedFile.st_size <= off_t(budget) else {
                RLog("readFileMedium: ERROR - the file is \(openedFile.st_size) bytes, more than \(budget)")
                return false
            }
            return true
        })
    }

    // Resolves the path named by a t=f command: symlinks are followed and "." and ".." removed.
    // For a path that exists this also gives each component the case it has on disk and
    // removes a leading /private (so /private/etc/hosts and /tmp/../etc/hosts both become
    // /etc/hosts).
    static func resolvedFileTransmissionURL(_ path: String) -> URL {
        return URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.absoluteURL
    }

    // Reads the data of a temporary file transmission (t=t), or returns nil when it cannot be
    // read. The file must be in /tmp or the temporary directory and have
    // “tty-graphics-protocol” in its path. kitty reads a temporary file anywhere and only
    // deletes it under those conditions. A regular file that is opened is deleted whether or not
    // its data turns out to be usable.
    private func readTemporaryFileMedium(_ command: KittyImageCommand.ImageTransmission,
                                         name: String) -> Data? {
        let tempPath = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        let path = URL(fileURLWithPath: name).resolvingSymlinksInPath().standardizedFileURL.absoluteURL.path
        DLog("readTemporaryFileMedium: id=\(command.identifier) path=\(path) tempPath=\(tempPath)")
        if !path.hasPrefix("/tmp/") && !path.hasPrefix(tempPath + "/") {
            RLog("readTemporaryFileMedium: ERROR - the path is not in /tmp/ or the temporary directory")
            return nil
        }
        guard path.contains("tty-graphics-protocol") else {
            RLog("readTemporaryFileMedium: ERROR - the path lacks tty-graphics-protocol")
            return nil
        }
        return readRegularFile(command, path: path, didOpenRegularFile: {
            // unlink never removes a directory, and only a regular file gets here.
            unlink(path)
        })
    }

    // Reads part of the regular file at `path`, which has passed its caller's path checks, as
    // kitty's read_img_file does, or returns nil when it cannot be read. The file is opened once,
    // without following a symlink in its last component and without blocking (opening a FIFO
    // would otherwise wait for a writer), and is read only if the descriptor is a regular file.
    // `didOpenRegularFile` is called once the descriptor is known to be a regular file. Then
    // `opened`, given the descriptor and its status, decides whether the file may be read.
    private func readRegularFile(_ command: KittyImageCommand.ImageTransmission,
                                 path: String,
                                 didOpenRegularFile: (() -> Void)? = nil,
                                 opened: ((Int32, stat) -> Bool)? = nil) -> Data? {
        var pathStatus = stat()
        // Only a regular file is opened at all, because opening a device can have side effects.
        guard lstat(path, &pathStatus) == 0, (pathStatus.st_mode & S_IFMT) == S_IFREG else {
            RLog("readRegularFile: ERROR - not a regular file")
            return nil
        }
        willOpenFileForTesting?(path)
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            RLog("readRegularFile: ERROR - could not open: \(String(cString: strerror(errno)))")
            return nil
        }
        defer {
            close(fd)
        }
        var status = stat()
        guard fstat(fd, &status) == 0, (status.st_mode & S_IFMT) == S_IFREG else {
            RLog("readRegularFile: ERROR - the opened file is not a regular file")
            return nil
        }
        didOpenRegularFile?()
        didOpenFileForTesting?(path)
        if let opened, !opened(fd, status) {
            return nil
        }
        // O_NONBLOCK only kept the open from waiting. It has no effect on reading a regular file,
        // whose reads never return EAGAIN, but it is cleared so that nothing depends on that.
        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags & ~O_NONBLOCK)
        }
        let available = Self.bytesAvailable(size: status.st_size, offset: command.offset)
        let count = bytesToRead(command, available: available)
        DLog("readRegularFile: size=\(status.st_size) offset=\(command.offset) S=\(command.size) reading \(count) bytes")
        guard count > 0 else {
            return Data()
        }
        var data = Data(count: count)
        var used = 0
        let succeeded = data.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) -> Bool in
            guard let base = buffer.baseAddress else {
                return false
            }
            while used < count {
                // The offset is at most UInt32.max and `used` at most the data budget, so the
                // sum fits in off_t.
                let n = pread(fd, base + used, count - used, off_t(command.offset) + off_t(used))
                if n < 0 {
                    if errno == EINTR {
                        continue
                    }
                    RLog("readRegularFile: ERROR - read failed: \(String(cString: strerror(errno)))")
                    return false
                }
                if n == 0 {
                    // The file is shorter than its size said, perhaps because it was truncated
                    // after fstat. The short data is reported as too little data.
                    break
                }
                used += n
            }
            return true
        }
        guard succeeded else {
            return nil
        }
        data.count = used
        return data
    }

    // The number of bytes after `offset` in a file or object of `size` bytes, or 0 when the
    // offset is at or past the end.
    private static func bytesAvailable(size: off_t, offset: UInt) -> UInt64 {
        let size = UInt64(max(size, 0))
        let offset = UInt64(offset)
        return offset < size ? size - offset : 0
    }

    // The number of bytes to read from a file or shared memory object, as kitty computes it: S,
    // or everything after the offset when S is 0, but no more than the image can use. Raw pixels
    // that are not compressed can use exactly width x height x bytes per pixel; compressed data
    // and PNG data can use anything. It is also never more than the limit on one transmission's
    // data, so the buffer is bounded before it is allocated.
    private func bytesToRead(_ command: KittyImageCommand.ImageTransmission, available: UInt64) -> Int {
        let requested = command.size != 0 ? UInt64(command.size) : available
        var usable = UInt64(maximumDataSize)
        if command.compression == .uncompressed {
            if let bytesPerPixel = command.format.rawBytesPerPixel {
                let (pixels, pixelsOverflow) = UInt64(command.width).multipliedReportingOverflow(by: UInt64(command.height))
                let (needed, neededOverflow) = pixels.multipliedReportingOverflow(by: UInt64(bytesPerPixel))
                if !pixelsOverflow && !neededOverflow {
                    usable = min(usable, needed)
                }
            }
        }
        return Int(min(requested, usable))
    }

    // Reads the data of a shared memory transmission (t=s), or returns nil when it cannot be
    // read. The object is unlinked once it has been opened, whatever happens next, and is closed.
    // On macOS a shared memory object cannot be read with read(), only mapped, and it cannot be
    // resized once created, so the mapping cannot shrink while it is copied.
    private func readSharedMemoryMedium(_ command: KittyImageCommand.ImageTransmission,
                                        name: String) -> Data? {
        let fd = FileManager.default.it_shmOpen(name, oflag: O_RDONLY, mode: 0)
        guard fd >= 0 else {
            RLog("readSharedMemoryMedium: ERROR - could not open: \(String(cString: strerror(errno)))")
            return nil
        }
        defer {
            _ = shm_unlink(name)
            _ = close(fd)
        }
        var status = stat()
        guard fstat(fd, &status) == 0 else {
            RLog("readSharedMemoryMedium: ERROR - fstat failed: \(String(cString: strerror(errno)))")
            return nil
        }
        // Never more than the object holds after the offset, so the mapping stays inside it. A
        // smaller object is reported as too little data.
        let available = Self.bytesAvailable(size: status.st_size, offset: command.offset)
        let count = min(bytesToRead(command, available: available), Int(available))
        DLog("readSharedMemoryMedium: size=\(status.st_size) offset=\(command.offset) S=\(command.size) reading \(count) bytes")
        guard count > 0 else {
            // mmap of nothing fails, and there is nothing to copy.
            return Data()
        }
        // mmap needs an offset that is a multiple of the page size.
        let pageSize = UInt64(getpagesize())
        let offset = UInt64(command.offset)
        let pageStart = offset - offset % pageSize
        let delta = Int(offset - pageStart)
        let mapSize = count + delta
        guard let pointer = mmap(nil, mapSize, PROT_READ, MAP_SHARED, fd, off_t(pageStart)),
              pointer != MAP_FAILED else {
            RLog("readSharedMemoryMedium: ERROR - mmap failed: \(String(cString: strerror(errno)))")
            return nil
        }
        defer {
            _ = munmap(pointer, mapSize)
        }
        return Data(bytes: pointer + delta, count: count)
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
    //
    // `reportedKeys` is written after those keys in a reply that says OK, and is left out of an
    // error reply. Only the reply to a feature query passes it.
    private static func response(identifier: UInt32,
                                 imageNumber: UInt32,
                                 placement: UInt32,
                                 frameNumber: UInt32 = 0,
                                 reportedKeys: String = "",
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
        if error == nil {
            keys += reportedKeys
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

    // MARK: - Feature queries

    // Answers a feature query as kitty's grman_handle_command does. A query that names both an
    // image id and an image number is refused. A query with no image id gets no reply, even when
    // it names an image number. Otherwise the reply names only the image id and lists the keys
    // the query asked about that are supported. As for any query, q=1 suppresses the reply OK and
    // q=2 or more suppresses every reply.
    private func executeFeatureQuery(_ query: KittyImageCommand.FeatureQuery) {
        DLog("executeFeatureQuery: id=\(query.identifier) number=\(query.imageNumber) reportedKeys=\(query.reportedKeys)")
        let error: String?
        let message: String?
        if query.identifier != 0 && query.imageNumber != 0 {
            RLog("executeFeatureQuery: ERROR - both i and I specified")
            error = Self.bothIdAndNumberError
            message = Self.response(identifier: query.identifier,
                                    imageNumber: query.imageNumber,
                                    placement: query.placement,
                                    error: error)
        } else if query.identifier == 0 {
            DLog("executeFeatureQuery: ignoring a feature query with no image id")
            return
        } else {
            error = nil
            message = Self.response(identifier: query.identifier,
                                    imageNumber: 0,
                                    placement: 0,
                                    reportedKeys: query.reportedKeys,
                                    error: nil)
        }
        switch query.verbosity {
        case .normal:
            break
        case .query:
            if error == nil {
                return
            }
        case .quiet:
            return
        }
        if let message {
            delegate?.kittyImageControllerReport(message: message)
        }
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
            } else if unloadedImages[command.identifier] != nil {
                RLog("executeDisplay: image \(command.identifier) has no data since a retransmission started")
                respondToDisplay(error: "ENOENT:Put command refers to image with id: \(command.identifier) that could not load its data",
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
            let newest = newestImage(withNumber: command.number)
            if case .stored(let newestKey) = newest, let image = _images[newestKey] {
                DLog("executeDisplay: found image for number=\(command.number) under key=0x\(String(newestKey, radix: 16))")
                let displayError = executeDisplay(command, image: image)
                DLog("executeDisplay: executeDisplay(command, image:) returned error=\(String(describing: displayError))")
                respondToDisplay(error: displayError,
                                 identifier: displayError == nil ? image.metadata.identifier : 0,
                                 imageNumber: command.number,
                                 placement: command.placement,
                                 q: command.q)
            } else if case .unloaded(let identifier) = newest {
                // As in kitty, the reply names the image's id, and the message names the id the
                // command gave, which is 0.
                RLog("executeDisplay: the newest image with number \(command.number) is \(identifier), which has no data since a retransmission started")
                respondToDisplay(error: "ENOENT:Put command refers to image with id: \(command.identifier) that could not load its data",
                                 identifier: identifier,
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

    private enum NumberedImage {
        // An image in the store, under this key.
        case stored(key: UInt64)
        // An image whose data was deleted when a retransmission under this id started, and which
        // has not been replaced (see unloadedImages).
        case unloaded(identifier: UInt32)
    }

    // The sequence (see Image.sequence) of the image that an animation command names by its id or,
    // when the id is 0, by its number, stored or left without data by a retransmission. The
    // caller has made sure that it exists; -1 stands for none.
    private func sequenceOfNamedImage(identifier: UInt32, number: UInt32) -> Int {
        if identifier != 0 {
            return _images.peek(UInt64(identifier))?.sequence ?? unloadedImages[identifier]?.sequence ?? -1
        }
        switch newestImage(withNumber: number) {
        case .stored(let key):
            return _images.peek(key)?.sequence ?? -1
        case .unloaded(let identifier):
            return unloadedImages[identifier]?.sequence ?? -1
        case nil:
            return -1
        }
    }

    // Whether an image with the given sequence is stored or left without data by a
    // retransmission.
    private func imageExists(withSequence sequence: Int) -> Bool {
        return _images.contains { $0.1.sequence == sequence } ||
            unloadedImages.values.contains { $0.sequence == sequence }
    }

    // The newest image with the given image number, or nil if no image has it. As in kitty, an
    // image left without data by a retransmission still has its number and can be the newest.
    private func newestImage(withNumber number: UInt32) -> NumberedImage? {
        var newest: (image: NumberedImage, sequence: Int)?
        for key in _images.keys {
            guard let image = _images.peek(key), image.metadata.imageNumber == number else {
                continue
            }
            if let current = newest, current.sequence >= image.sequence {
                continue
            }
            newest = (.stored(key: key), image.sequence)
        }
        for (identifier, unloaded) in unloadedImages where unloaded.imageNumber == number {
            if let current = newest, current.sequence >= unloaded.sequence {
                continue
            }
            newest = (.unloaded(identifier: identifier), unloaded.sequence)
        }
        return newest?.image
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
        case found(parentRefId: Int)
        case failed(error: String)
    }

    // Finds the parent of a relative placement as kitty does: the parent image (P=) must exist and
    // have at least one placement, and when Q= is nonzero the parent image must have a placement
    // with that id. With no Q=, or Q=0, the placement is relative to one of the parent image's
    // placements; kitty takes the first in its own unordered table, and this function takes the
    // newest. When several placements of the parent image have the placement id Q=, the newest is
    // taken.
    private func parentLookup(parentImage: UInt32, parentPlacement: UInt32) -> ParentLookup {
        guard _images.peek(UInt64(parentImage)) != nil || unloadedImages[parentImage] != nil else {
            return .failed(error: "ENOPARENT:Put command refers to a parent image with id: \(parentImage) that does not exist")
        }
        let candidates = placements.values.filter { $0.image.metadata.identifier == parentImage }
        guard !candidates.isEmpty else {
            return .failed(error: "ENOPARENT:Put command refers to a parent image with id: \(parentImage) that has no placements")
        }
        let matching = parentPlacement == 0 ? candidates : candidates.filter { $0.placementId == parentPlacement }
        guard let newest = matching.max(by: { $0.refId < $1.refId }) else {
            return .failed(error: "ENOPARENT:Put command refers to a parent image placement with id: \(parentImage) and placement id: \(parentPlacement) that does not exist")
        }
        return .found(parentRefId: newest.refId)
    }

    // The part of an image of `imageSize` pixels that a put shows, as kitty's handle_put_command
    // computes it: from x and y, w wide (the whole width when w is 0) and h high (the whole height
    // when h is 0), limited to what is left of the image right of x and below y. x and y are kept
    // even when they are past the image, so then the width or height is 0.
    private static func sourceRect(for command: KittyImageCommand.ImageDisplay, imageSize: NSSize) -> NSRect {
        let x = CGFloat(command.x)
        let y = CGFloat(command.y)
        let requestedWidth = command.w > 0 ? CGFloat(command.w) : imageSize.width
        let requestedHeight = command.h > 0 ? CGFloat(command.h) : imageSize.height
        return NSRect(x: x,
                      y: y,
                      width: min(requestedWidth, max(0, imageSize.width - x)),
                      height: min(requestedHeight, max(0, imageSize.height - y)))
    }

    private func executeDisplay(_ command: KittyImageCommand.ImageDisplay,
                                image: Image) -> String? {
        DLog("executeDisplay(image) BEGIN - imageID=\(image.metadata.identifier) (0x\(String(image.metadata.identifier, radix: 16))) placementID=\(command.placement) virtual=\(command.createUnicodePlaceholder == .createPlaceholder) imageSize=\(image.image.value?.size ?? .zero)")
        guard let delegate else {
            DLog("executeDisplay(image): ERROR - no delegate")
            return "Client unavailable"
        }
        let cellSizeAtPut = delegate.kittyImageControllerCellSize()
        // As in kitty, the offsets are limited to one less than the cell size.
        let pixelOffset = Placement.clampedOffset(NSPoint(x: CGFloat(command.X), y: CGFloat(command.Y)),
                                                  cellSize: cellSizeAtPut)
        let sourceRect = Self.sourceRect(for: command, imageSize: image.image.value?.size ?? .zero)
        let virtual = command.createUnicodePlaceholder == .createPlaceholder
        DLog("executeDisplay(image): virtual=\(virtual) pixelOffset=\(String(describing: pixelOffset)) sourceRect=\(String(describing: sourceRect))")
        if let error = Self.virtualPlacementParentError(command) {
            RLog("executeDisplay(image): ERROR - virtual placement cannot have parent")
            return error
        }
        let cursorCoord = delegate.kittyImageControllerCursorCoord()
        // The stored placements this put replaces. As in kitty, an image has one placement per
        // nonzero placement id, virtual or not, and a put with that id replaces it; placement ids
        // are unique per image, not globally. In addition, a virtual placement with the default
        // placement id of 0 replaces the virtual placements of the same image with id 0. Without
        // this, the placeholder finder could return a stale placement instead of the new one
        // (issue 13028).
        //
        // A placement id given for an image with no id is ignored, as kitty ignores it, so each
        // image with no id keeps its own placements. The placements of an image with an id all
        // belong to the image stored under that id, because a retransmission removes the old
        // image's placements, so matching by unique id is matching by image id.
        let placementId = image.metadata.identifier != 0 ? command.placement : 0
        let replaced: [Placement] =
            if placementId != 0 {
                placements.values.filter {
                    $0.effectivePlacementId == placementId &&
                    $0.image.uniqueId == image.uniqueId
                }
            } else if virtual {
                placements.values.filter {
                    $0.virtual &&
                    $0.effectivePlacementId == 0 &&
                    $0.image.uniqueId == image.uniqueId
                }
            } else {
                []
            }
        // A placement that a fold or a porthole holds is replaced too, by the same rule, so that
        // unfolding does not bring back a second placement with the same ids. Virtual placements
        // are never held.
        let heldReplaced: Set<Int> =
            if placementId != 0 {
                Set(heldPlacements.filter {
                    $0.effectivePlacementId == placementId && $0.image.uniqueId == image.uniqueId
                }.map(\.refId))
            } else {
                []
            }
        // As in kitty, a placement that replaces another keeps its identity, so placements
        // relative to the replaced one now follow the new one.
        let reusedRefId = (replaced.map(\.refId) + heldReplaced).max()
        let refId = reusedRefId ?? nextRefId
        // Any other replaced placements are removed. Normally there are none, because each put
        // keeps at most one placement per replacement rule.
        let others = Set(replaced.map(\.refId)).subtracting([refId])
        // A placement is relative when it names a parent image with a nonzero P=. kitty ignores
        // Q= without P=, and P=0 means no parent.
        let origin: Placement.Origin
        if let parentImage = command.parentImageIdentifier, parentImage != 0 {
            switch parentLookup(parentImage: parentImage, parentPlacement: command.parentPlacement ?? 0) {
            case .failed(let error):
                RLog("executeDisplay(image): ERROR - \(error)")
                return error
            case .found(let parentRefId):
                if parentRefId == reusedRefId {
                    // The new placement would replace the placement it names as its parent.
                    RLog("executeDisplay(image): ERROR - placement is its own parent")
                    return "EINVAL:Put command refers to itself as its own parent"
                }
                if others.contains(parentRefId) {
                    // The parent is one of the placements this put replaces, and the placements
                    // being replaced stand for the new one, so this is a cycle.
                    RLog("executeDisplay(image): ERROR - the parent is a replaced placement")
                    return "ECYCLE:This parent reference creates a cycle"
                }
                origin = .relative(parentRefId: parentRefId,
                                   displacement: Placement.Displacement(x: command.H, y: command.V))
            }
        } else {
            origin = .absolute(cursorCoord)
        }
        DLog("executeDisplay(image): origin=\(origin) cursorCoord=(\(cursorCoord.x), \(cursorCoord.y)) refId=\(refId)")
        let placement = Placement(image: image,
                                  placementId: command.placement,
                                  refId: refId,
                                  origin: origin,
                                  cursorAtPut: cursorCoord,
                                  pixelOffset: pixelOffset,
                                  sourceRect: sourceRect,
                                  rows: command.r > 0 ? command.r : nil,
                                  columns: command.c > 0 ? command.c : nil,
                                  zIndex: command.z,
                                  virtual: virtual)
        if let error = ancestryError(of: placement) {
            RLog("executeDisplay(image): ERROR - \(error)")
            return error
        }
        if !others.isEmpty {
            DLog("executeDisplay(image): removing \(others.count) other replaced placements")
            removePlacements(withRefIds: others)
        }
        if !heldReplaced.isEmpty {
            DLog("executeDisplay(image): dropping \(heldReplaced.count) replaced held placements")
            dropHeldPlacements { heldReplaced.contains($0.refId) }
        }
        if reusedRefId == nil {
            nextRefId += 1
        }
        DLog("executeDisplay(image): storing placement - imageID=\(placement.image.metadata.identifier) (0x\(String(placement.image.metadata.identifier, radix: 16))) placementID=\(placement.placementId) virtual=\(placement.virtual) rows=\(String(describing: placement.rows)) columns=\(String(describing: placement.columns)) zIndex=\(placement.zIndex)")
        store(placement, cellSize: cellSizeAtPut)
        DLog("executeDisplay(image): total placements now \(placements.count), calling kittyImageControllerPlacementsDidChange")
        delegate.kittyImageControllerPlacementsDidChange()
        switch command.cursorMovementPolicy {
        case .doNotMoveCursor:
            DLog("executeDisplay(image): cursorMovementPolicy=doNotMoveCursor")
            break
        case .moveCursorToAfterImage:
            DLog("executeDisplay(image): cursorMovementPolicy=moveCursorToAfterImage relative=\(placement.parentRefId != nil) virtual=\(placement.virtual)")
            if placement.parentRefId == nil && !placement.virtual {
                // As in kitty, the cursor moves right by the columns the placement covers and down
                // by its rows less one, so it ends on the placement's last row. It does not move
                // after a relative or a virtual placement, whatever the C key says. The delegate
                // wraps a column past the right edge and scrolls rows past the bottom, as kitty's
                // screen does.
                let cells = placement.coveredCells(cellSize: cellSizeAtPut)
                let dx = Int(cells.columns)
                let dy = Int(max(0, cells.rows - 1))
                if dx != 0 || dy != 0 {
                    DLog("executeDisplay(image): moving cursor by dx=\(dx) dy=\(dy)")
                    delegate.kittyImageControllerMoveCursor(dx: dx, dy: dy)
                }
            }
        }
        DLog("executeDisplay(image) END - success")
        return nil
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

    // kitty's replies to a frame (a=f) for an image in an indexed color format, or a frame in
    // such a format, and to a composition (a=c) for such an image.
    private static let indexedAnimationNotSupportedError = "EINVAL:Animation is not supported for indexed color images"
    private static let indexedCompositionNotSupportedError = "EINVAL:Composition is not supported for indexed color images"

    // A chunked animation frame (a=f with m=1, sending its data directly) whose later chunks have
    // not all arrived. A class, so that appending a chunk to data does not copy the data so far.
    private final class FrameLoad {
        // The frame's first chunk, whose keys describe the frame.
        let command: KittyImageCommand.AnimationFrameLoading
        // The frame number the first chunk resolved to (see resolvedFrameNumber(_:imageSequence:)).
        let frameNumber: UInt32
        // The sequence of the image the frame is for (see Image.sequence), which identifies it
        // while it exists, with or without data.
        let imageSequence: Int
        // The decoded data of the chunks so far, and the most they may send (see
        // frameDataCapacity(_:)).
        var data: Data
        let capacity: Int

        init(command: KittyImageCommand.AnimationFrameLoading,
             frameNumber: UInt32,
             imageSequence: Int,
             data: Data,
             capacity: Int) {
            self.command = command
            self.frameNumber = frameNumber
            self.imageSequence = imageSequence
            self.data = data
            self.capacity = capacity
        }
    }

    // The q key that a transmission's verbosity came from.
    private static func q(of verbosity: KittyImageCommand.ImageTransmission.Verbosity) -> UInt32 {
        switch verbosity {
        case .normal: 0
        case .query: 1
        case .quiet: 2
        }
    }

    // kitty's reply to a frame whose size or format it refuses when the frame's load starts, or
    // nil. The indexed color formats are refused before this is used.
    private static func frameLoadStartError(_ command: KittyImageCommand.AnimationFrameLoading) -> String? {
        if UInt(command.s) > maximumImageDimension || UInt(command.v) > maximumImageDimension {
            return imageTooLargeError
        }
        switch command.format {
        case 0, 24, 32:
            return command.s == 0 || command.v == 0 ? "EINVAL:Zero width/height not allowed" : nil
        case 100:
            return UInt(command.size) > maximumPNGDataSize ? "EINVAL:PNG data size too large" : nil
        default:
            return "EINVAL:Unknown image format: \(command.format)"
        }
    }

    // The most data, in bytes, that a frame sent directly may send in all its chunks together.
    // As for an image (see directDataCapacity(_:)), raw pixels may send the frame's size plus 10
    // bytes, or plus 1024 when compressed; PNG data may grow to the limit on one transmission.
    // The frame has passed frameLoadStartError(_:).
    private func frameDataCapacity(_ command: KittyImageCommand.AnimationFrameLoading) -> Int {
        let bytesPerPixel: Int
        switch command.format {
        case 24:
            bytesPerPixel = 3
        case 0, 32:
            bytesPerPixel = 4
        default:
            return maximumDataSize
        }
        // As for an image, no more than maximumDataSize.
        return min(maximumDataSize, Int(command.s) * Int(command.v) * bytesPerPixel + (command.compressed ? 1024 : 10))
    }

    // The key of the stored image with the given sequence, or nil when it has none, as when a
    // retransmission left it without data or it has left the store.
    private func storedImageKey(withSequence sequence: Int) -> UInt64? {
        return _images.first { $0.1.sequence == sequence }?.0
    }

    // The key of the stored image that an animation command names by its id or, when the id is
    // 0, by its number, or nil when it has none.
    private func storedImageKey(identifier: UInt32, number: UInt32) -> UInt64? {
        if identifier != 0 {
            let key = UInt64(identifier)
            return _images.peek(key) != nil ? key : nil
        }
        if case .stored(let key) = newestImage(withNumber: number) {
            return key
        }
        return nil
    }

    // The frame number that kitty writes in its reply to a frame (a=f) with r=`r` for the image
    // with the given sequence: r when it names a frame the image has, and otherwise, r=0
    // included, the number a new frame would get. An image with no animation has only its root
    // frame, frame 1, as does an image left without data by a retransmission.
    private func resolvedFrameNumber(_ r: UInt32, imageSequence: Int) -> UInt32 {
        let frameCount = storedImageKey(withSequence: imageSequence)
            .flatMap { _images.peek($0)?.animationSlot.animation?.frameCount } ?? 1
        return KittyAnimation.resolvedFrameNumber(r, frameCount: frameCount)
    }

    // `decodedPayload` is the command's payload decoded as KittyBase64.decodedPrefix decodes it.
    func executeLoadAnimationFrame(_ command: KittyImageCommand.AnimationFrameLoading, decodedPayload: Data) {
        if accumulator != nil, command.sendsDataDirectly, command.expectsMoreChunks,
           command.identifier == 0 || command.number == 0 {
            continueChunkedTransmission(withFrameChunk: command, decodedPayload: decodedPayload)
            return
        }
        guard animationCommandNamesAnImage(identifier: command.identifier,
                                           number: command.number,
                                           placement: command.placement,
                                           frameNumber: command.r,
                                           q: command.q) else {
            return
        }
        if command.format == 8 || command.format == 16 ||
            namedImageIsIndexed(identifier: command.identifier, number: command.number) {
            // kitty refuses a frame for an indexed image, or a frame in an indexed format, before
            // it works out the frame number or starts loading the frame's data, so the reply
            // names the frame number only when the command gave one, and comes at the first
            // chunk of a chunked frame. The later chunks have no a key and no image id. Each is
            // handled as a transmission with no size, which is refused without a reply, in kitty
            // and here, so nothing is left in progress.
            RLog("executeLoadAnimationFrame: animation is not supported for indexed color images")
            respondToDisplay(error: Self.indexedAnimationNotSupportedError,
                             identifier: command.identifier,
                             imageNumber: command.number,
                             placement: command.placement,
                             frameNumber: command.r,
                             q: command.q)
            return
        }
        let imageSequence = sequenceOfNamedImage(identifier: command.identifier, number: command.number)
        // kitty checks the frame's size and format, and then the data of each chunk, as the load
        // goes, so these errors come at the chunk where kitty finds them and end the load.
        let startError = Self.frameLoadStartError(command)
        let capacity = startError == nil ? frameDataCapacity(command) : 0
        if let error = startError ?? (command.sendsDataDirectly && decodedPayload.count > capacity ? Self.chunkedDataTooLargeError : nil) {
            RLog("executeLoadAnimationFrame: ERROR - \(error)")
            respondToDisplay(error: error,
                             identifier: command.identifier,
                             imageNumber: command.number,
                             placement: command.placement,
                             frameNumber: resolvedFrameNumber(command.r, imageSequence: imageSequence),
                             q: command.q)
            return
        }
        if command.expectsMoreChunks {
            // kitty replies to a frame only once its last chunk has arrived.
            DLog("executeLoadAnimationFrame: the frame's data comes in chunks")
            frameLoad = FrameLoad(command: command,
                                  frameNumber: resolvedFrameNumber(command.r, imageSequence: imageSequence),
                                  imageSequence: imageSequence,
                                  data: decodedPayload,
                                  capacity: capacity)
            return
        }
        let (error, frameNumber) = loadFrame(command,
                                             r: command.r,
                                             decodedData: decodedPayload,
                                             imageSequence: imageSequence)
        respondToDisplay(error: error,
                         identifier: command.identifier,
                         imageNumber: command.number,
                         placement: command.placement,
                         frameNumber: frameNumber,
                         q: command.q)
    }

    // Reads, decodes and stores a frame whose first chunk is `command`, as kitty's
    // handle_animation_frame_load_command does once the frame's data has all arrived. `r` is
    // the frame number to resolve, and `decodedData` the decoded payload: the frame's data when it
    // is sent directly, and otherwise the name of what to read. Returns kitty's error, or nil when
    // the frame was stored, and the frame number for the reply.
    private func loadFrame(_ command: KittyImageCommand.AnimationFrameLoading,
                           r: UInt32,
                           decodedData: Data,
                           imageSequence: Int) -> (error: String?, frameNumber: UInt32) {
        let frameNumber = resolvedFrameNumber(r, imageSequence: imageSequence)
        let data: Data
        switch readMedium(command.transmission, decodedData: decodedData) {
        case .failed(let error):
            RLog("loadFrame: ERROR - \(error)")
            return (error, frameNumber)
        case .read(let read):
            data = read
        }
        let error = storeFrame(command, data: data, frameNumber: frameNumber, imageSequence: imageSequence)
        if let error {
            RLog("loadFrame: ERROR - \(error)")
            if command.transmission.medium == .file && Self.fileMediumAnswersEveryFailureAlike {
                // As for an image, a program learns nothing about a file it named beyond whether
                // it could be used.
                return (Self.fileReadFailedError, frameNumber)
            }
        }
        return (error, frameNumber)
    }

    // Inflates and decodes a frame's data and stores the frame as frame `frameNumber` of the
    // image. Returns kitty's error, or nil when the frame was stored.
    private func storeFrame(_ command: KittyImageCommand.AnimationFrameLoading,
                            data compressedOrRaw: Data,
                            frameNumber: UInt32,
                            imageSequence: Int) -> String? {
        let data: Data
        switch inflatedIfCompressed(compressedOrRaw, of: command.transmission) {
        case .failed(let error):
            return error
        case .read(let inflated):
            data = inflated
        }
        let transmitted: KittyAnimation.TransmittedFrame
        switch decodeFrame(command.transmission, data: data) {
        case .failed(let error):
            return error
        case .read(let frame):
            transmitted = frame
        }
        guard let key = storedImageKey(withSequence: imageSequence),
              let stored = _images.peek(key),
              let size = pixelSize(of: stored) else {
            // A retransmission left the image without data, so, as in kitty, it has no size.
            return "EINVAL:Frame width \(transmitted.width) larger than image width: 0"
        }
        if transmitted.width > size.width {
            return "EINVAL:Frame width \(transmitted.width) larger than image width: \(size.width)"
        }
        if transmitted.height > size.height {
            return "EINVAL:Frame height \(transmitted.height) larger than image height: \(size.height)"
        }
        let animation: KittyAnimation
        switch self.animation(of: stored) {
        case .found(let found):
            animation = found
        case .noData:
            return "EINVAL:Frame width \(transmitted.width) larger than image width: 0"
        case .noRoom:
            // The messages kitty gives when its cache cannot take a new frame or an edited one.
            return frameNumber == 1 ? "ENOSPC:Failed to cache data for image frame" : "ENOSPC:Cache size exceeded cannot add new frames"
        }
        let keys = KittyAnimation.FrameKeys(x: command.x,
                                            y: command.y,
                                            gap: command.z,
                                            blendMode: command.blendMode,
                                            backgroundColor: command.Y,
                                            baseFrameNumber: command.c)
        switch animation.load(transmitted,
                              frameNumber: frameNumber,
                              keys: keys,
                              byteLimit: frameByteLimit(of: stored),
                              now: clock()) {
        case .failed(let error):
            return error
        case .loaded(let change):
            attach(animation, to: stored)
            DLog("storeFrame: stored frame \(frameNumber) of \(animation.frameCount)")
            animationDidChange(stored, key: key, change: change)
            return nil
        }
    }

    private enum FrameRead {
        case read(KittyAnimation.TransmittedFrame)
        case failed(String)
    }

    // Decodes a frame's data, after inflating, to RGBA as kitty's process_image_data does.
    private func decodeFrame(_ transmission: KittyImageCommand.ImageTransmission, data: Data) -> FrameRead {
        let width = Int(transmission.width)
        let height = Int(transmission.height)
        switch transmission.format {
        case .raw24, .raw32:
            let bytesPerPixel = transmission.format.rawBytesPerPixel ?? 4
            let needed = width * height * bytesPerPixel
            if data.count < needed {
                if transmission.medium != .direct {
                    // As for an image, how much a file or shared memory object held is not told
                    // to the program, which may not be allowed to learn it.
                    return .failed(Self.fileReadFailedError)
                }
                return .failed("ENODATA:Insufficient image data \(data.count) < \(needed)")
            }
            let isOpaque = bytesPerPixel == 3
            let pixels = isOpaque ? dataByAddingAlphaTo3bppData(Data(data.prefix(needed)), 0xff) : Data(data.prefix(needed))
            return .read(KittyAnimation.TransmittedFrame(pixels: pixels, width: width, height: height, isOpaque: isOpaque))
        case .png:
            let pngData: Data
            switch Self.pngCheck(data) {
            case .refused(let error):
                return .failed(error)
            case .readable(let end):
                pngData = end.map { Self.png(data, endingAt: $0) } ?? data
            }
            guard let decoded = iTermImage(compressedData: pngData),
                  let nsimage = decoded.images.firstObject as? NSImage,
                  let cgImage = nsimage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                return .failed(Self.undecodableImageError)
            }
            // Pixels are composed with the image's as they are, as kitty does, so they are read
            // in the color space of the PNG.
            guard let pixels = KittyBitmapPixels.rgba(of: cgImage, colorSpace: KittyBitmapPixels.colorSpace(of: cgImage)) else {
                return .failed(Self.undecodableImageError)
            }
            return .read(KittyAnimation.TransmittedFrame(pixels: pixels,
                                                         width: cgImage.width,
                                                         height: cgImage.height,
                                                         isOpaque: false))
        case .indexed8, .indexed16, .unknown:
            // Refused before the data is read.
            return .failed("EINVAL:Unknown image format: \(Self.formatNumber(transmission.format))")
        }
    }

    private static func formatNumber(_ format: KittyImageCommand.ImageTransmission.Format) -> UInt32 {
        switch format {
        case .raw24: 24
        case .raw32: 32
        case .png: 100
        case .indexed8: 8
        case .indexed16: 16
        case .unknown(let value): value
        }
    }

    // The most bytes the image's frames may hold. The frames count against the budget the images
    // share, so that a change to them never takes the image over all of it, which would evict
    // the image itself.
    private func frameByteLimit(of image: Image) -> Int {
        return _images.maximumSize - (image.cost - (image.animationSlot.animation?.byteCount ?? 0))
    }

    private enum AnimationLookup {
        // The image's animation, or a new one that is not attached to the image yet: a command
        // attaches it with attach(_:to:) only once it succeeds, so one that fails leaves the image
        // and the store as they were.
        case found(KittyAnimation)
        // The image has no pixels that can be read.
        case noData
        // A copy of the image's pixels would take it over the budget the images share.
        case noRoom
    }

    // The image's animation, or a new one made from its pixels when it has none.
    private func animation(of image: Image) -> AnimationLookup {
        if let existing = image.animationSlot.animation {
            return .found(existing)
        }
        guard let bitmap = image.image.value,
              let nsimage = bitmap.images.firstObject as? NSImage,
              let cgImage = nsimage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return .noData
        }
        if image.cost + cgImage.width * cgImage.height * 4 + KittyAnimation.frameOverhead > _images.maximumSize {
            RLog("animation(of:): ERROR - no room for a copy of image \(image.metadata.identifier)'s pixels")
            return .noRoom
        }
        let colorSpace = KittyBitmapPixels.colorSpace(of: cgImage)
        guard let pixels = KittyBitmapPixels.rgba(of: cgImage, colorSpace: colorSpace) else {
            return .noData
        }
        // As in kitty, only an image sent as RGB without alpha (f=24) is opaque.
        let isOpaque = if case .raw24 = image.metadata.format { true } else { false }
        let animation = KittyAnimation(rootPixels: pixels,
                                       width: cgImage.width,
                                       height: cgImage.height,
                                       isOpaque: isOpaque,
                                       colorSpace: colorSpace)
        if let pending = image.animationSlot.pendingControl {
            _ = animation.control(pending, now: clock())
        }
        DLog("animation(of:): made an animation for image \(image.metadata.identifier)")
        return .found(animation)
    }

    // Attaches an animation from animation(of:) to the image, after a command that changed it
    // succeeded. animationDidChange then stores the image with the cost of its frames.
    private func attach(_ animation: KittyAnimation, to image: Image) {
        if image.animationSlot.animation == nil {
            image.animationSlot.animation = animation
            image.animationSlot.pendingControl = nil
        }
    }

    // The image's size in pixels, which its frames may not exceed, or nil when it has no pixels.
    private func pixelSize(of image: Image) -> (width: Int, height: Int)? {
        if let animation = image.animationSlot.animation {
            return (animation.width, animation.height)
        }
        return image.image.value.map { (Int($0.size.width), Int($0.size.height)) }
    }

    // Called after an animation command changed the frames or the state of the animation of the
    // image stored under `key`: shows the current frame when it may have changed, marks the
    // saved record stale when the root frame did, and stores the image again with its new cost.
    private func animationDidChange(_ image: Image, key: UInt64, change: KittyAnimation.Change) {
        if change.rootFrameChanged {
            image.animationSlot.rootEncodingGeneration = iTermGenerationNext()
        }
        if change.currentFrameChanged {
            showCurrentFrame(of: image)
        }
        if _images.cost(forKey: key) != image.cost {
            // The frames' bytes count against the budget, so the store evicts the images used
            // least recently when they take it over.
            if handleEvictions(storeImage(image, key: key)) {
                delegate?.kittyImageControllerPlacementsDidChange()
            }
        }
        if image.animationSlot.animation?.runs == true {
            hasRunningAnimations = true
        }
        if change.currentFrameChanged || hasRunningAnimations {
            // A frame is drawn, and with it advanceAnimations runs.
            delegate?.kittyImageControllerPlacementsDidChange()
        }
    }

    // Makes the image's bitmap show its animation's current frame. Every copy of the image shares
    // the bitmap, so the stored image and its placements all show it. The draws are built again,
    // with a new texture identifier, so renderers draw the new bitmap.
    private func showCurrentFrame(of image: Image) {
        guard let animation = image.animationSlot.animation,
              let canvas = animation.currentFrameCanvas(),
              let bitmap = self.image(data: canvas.pixels,
                                      bpp: 4,
                                      width: UInt(animation.width),
                                      height: UInt(animation.height),
                                      colorSpace: animation.colorSpace) else {
            // As in kitty, a frame whose base frame is gone cannot be drawn, and the image goes
            // on showing the last frame it showed.
            DLog("showCurrentFrame: the current frame of image \(image.metadata.identifier) cannot be composed")
            return
        }
        image.image.value = bitmap
        image.animationSlot.renditionId = UUID()
        cachedDraws = nil
    }

    // Handles a frame chunk (a=f with m=1, sending its data directly) that arrives during a
    // chunked transmission. kitty takes it as the transmission's next chunk, whatever image it
    // names: its data is added and it gets no reply. When kitty refuses it, the reply is built
    // from the chunk's keys, with the transmission's image id and number when it names neither,
    // and the transmission's frame number and quiet level when it has none.
    private func continueChunkedTransmission(withFrameChunk command: KittyImageCommand.AnimationFrameLoading,
                                             decodedPayload: Data) {
        guard let accumulator else {
            return
        }
        let first = accumulator.transmission
        if accumulator.query {
            // A query freed the image being loaded, so kitty refuses the chunk as naming an
            // image that does not exist, with the chunk's own keys. The load is not ended: the
            // next chunk is refused as one that refers to a freed image.
            RLog("continueChunkedTransmission(withFrameChunk:): ERROR - the image being loaded was freed by a query")
            respondToDisplay(error: "ENOENT:Animation command refers to non-existent image with id: \(command.identifier) and number: \(command.number)",
                             identifier: command.identifier,
                             imageNumber: command.number,
                             placement: command.placement,
                             frameNumber: command.r,
                             q: command.q)
            return
        }
        let namesAnImage = command.identifier != 0 || command.number != 0
        func refuse(_ error: String, firstFrameNumber: UInt32) {
            RLog("continueChunkedTransmission(withFrameChunk:): ERROR - \(error)")
            self.accumulator = nil
            respondToDisplay(error: error,
                             identifier: namesAnImage ? command.identifier : first.identifier,
                             imageNumber: namesAnImage ? command.number : first.imageNumber,
                             placement: command.placement,
                             frameNumber: command.r != 0 ? command.r : firstFrameNumber,
                             q: command.q != 0 ? command.q : Self.q(of: first.verbosity))
        }
        if first.format.isIndexed {
            // kitty refuses this before it resolves the frame number, so the transmission's r
            // key is used as it came.
            refuse(Self.indexedAnimationNotSupportedError, firstFrameNumber: first.frameNumber)
            return
        }
        let limit = min(maximumDataSize, Self.directDataCapacity(first) ?? Int.max)
        if accumulator.decodedData.count + decodedPayload.count > limit {
            // The image being loaded has only its root frame, so a new frame would be frame 2.
            refuse(Self.chunkedDataTooLargeError,
                   firstFrameNumber: KittyAnimation.resolvedFrameNumber(first.frameNumber, frameCount: 1))
            return
        }
        DLog("continueChunkedTransmission(withFrameChunk:): adding \(decodedPayload.count) bytes to the chunked transmission")
        accumulator.decodedData += decodedPayload
    }

    // Handles a command that arrives while a chunked animation frame is being sent, and returns
    // whether it was the frame's next chunk. As in kitty, the next chunk is any command that
    // sends its data directly and either has no a key (which iTerm2 parses as a=t) or is a=f,
    // whatever image it names; its data is added to the frame's, but a chunk that would take the
    // frame's data past what kitty accepts (see frameDataCapacity(_:)) is refused at once with
    // "EFBIG:Too much data", which ends the frame. The frame is stored when its last chunk
    // arrives. A chunk with no a key would, in kitty, load the frame's data as the image's root
    // frame instead; here it is a frame chunk like one with a=f. An animation control command
    // (a=a) acts, in kitty, on the image being loaded, whatever image it names, without a reply,
    // and so it does here, unless it names both an image id and an image number. A transmission
    // that is not one of these abandons the frame without a reply. For a=T and a=q sending data
    // directly, kitty would instead add the command to the frame in progress. For data from a
    // file, a temporary file or shared memory, kitty also abandons the frame; when such a command
    // has no a key, kitty then loads it as a new frame of the abandoned frame's image, while here
    // it is handled as a transmission. A command that names both an image id and an image
    // number, and any other command, leaves the frame in progress.
    private func continueFrameLoad(_ command: KittyImageCommand, decodedPayload: Data) -> Bool {
        guard let pending = frameLoad else {
            return false
        }
        // isFrameCommand says whether the chunk is an a=f command, as opposed to a transmission.
        let chunk: (identifier: UInt32, number: UInt32, placement: UInt32, frameNumber: UInt32, q: UInt32, more: Bool,
                    isFrameCommand: Bool)
        switch command.category {
        case .imageTransmission(let transmission) where command.action == .transmit && transmission.medium == .direct:
            chunk = (transmission.identifier, transmission.imageNumber, transmission.placement,
                     transmission.frameNumber, Self.q(of: transmission.verbosity), transmission.more == .expectMore, false)
        case .animationFrameLoading(let frame) where frame.sendsDataDirectly:
            chunk = (frame.identifier, frame.number, frame.placement, frame.r, frame.q, frame.expectsMoreChunks, true)
        case .imageTransmission(let transmission), .transmitAndDisplay(let transmission, _):
            // kitty answers a command that names both an image id and an image number before
            // anything else, and that leaves the frame in progress.
            if transmission.identifier == 0 || transmission.imageNumber == 0 {
                DLog("continueFrameLoad: a transmission abandons the animation frame")
                frameLoad = nil
            }
            return false
        case .animationFrameLoading(let frame):
            if frame.identifier == 0 || frame.number == 0 {
                DLog("continueFrameLoad: a transmission abandons the animation frame")
                frameLoad = nil
            }
            return false
        case .animationControl(let control):
            if control.identifier == 0 || control.number == 0 {
                DLog("continueFrameLoad: an animation control command acts on the image whose frame is loading")
                if let key = storedImageKey(withSequence: pending.imageSequence),
                   let image = _images.peek(key),
                   image.indexed == nil {
                    controlAnimation(control, image: image, key: key)
                }
                return true
            }
            return false
        case .imageDisplay, .animationFrameComposition, .deleteImage, .featureQuery:
            return false
        }
        if chunk.identifier != 0 && chunk.number != 0 {
            // kitty refuses a command that names both an image id and an image number before it
            // looks for a load in progress, so the frame stays in progress and this command is
            // not counted as one of its chunks. The reply is built from the command as it came,
            // so it names the frame number (r=) only for an a=f command.
            RLog("continueFrameLoad: ERROR - both i and I specified")
            respondToDisplay(error: Self.bothIdAndNumberError,
                             identifier: chunk.identifier,
                             imageNumber: chunk.number,
                             placement: chunk.placement,
                             frameNumber: chunk.isFrameCommand ? chunk.frameNumber : 0,
                             q: chunk.q)
            return true
        }
        if !imageExists(withSequence: pending.imageSequence) && command.hasActionKey && !chunk.isFrameCommand {
            // An explicit a=t goes, in kitty, to the image loader rather than the frame loader.
            // It finds the image gone, ends the frame and replies with the first chunk's keys
            // and the chunk's quiet level when nonzero.
            RLog("continueFrameLoad: ERROR - an a=t chunk for a frame whose image no longer exists")
            frameLoad = nil
            respondToDisplay(error: "EILSEQ:More payload loading refers to non-existent image",
                             identifier: pending.command.identifier,
                             imageNumber: pending.command.number,
                             placement: pending.command.placement,
                             frameNumber: pending.frameNumber,
                             q: chunk.q != 0 ? chunk.q : pending.command.q)
            return true
        }
        if !imageExists(withSequence: pending.imageSequence) {
            // kitty looks up the image being loaded at each chunk. Once the image is gone, each
            // chunk is refused as naming an image that does not exist, with the chunk's own keys,
            // so a chunk that names no image gets no reply, and the frame stays in progress.
            RLog("continueFrameLoad: ERROR - the image the frame is for no longer exists")
            respondToDisplay(error: "ENOENT:Animation command refers to non-existent image with id: \(chunk.identifier) and number: \(chunk.number)",
                             identifier: chunk.identifier,
                             imageNumber: chunk.number,
                             placement: chunk.placement,
                             frameNumber: chunk.isFrameCommand ? chunk.frameNumber : 0,
                             q: chunk.q)
            return true
        }
        let tooMuchData = pending.data.count + decodedPayload.count > pending.capacity
        if chunk.more && !tooMuchData {
            DLog("continueFrameLoad: adding \(decodedPayload.count) bytes to the animation frame")
            pending.data += decodedPayload
            return true
        }
        frameLoad = nil
        // As in kitty, the reply names the last chunk's image id or number, and its quiet level
        // when nonzero, and otherwise those of the first chunk. The frame goes to the frame the
        // first chunk's r= resolved to, resolved again in case frames came or went since. The
        // reply names the last chunk's r= as it was given when it has one, and otherwise the
        // frame the data went to. The placement id is always the last chunk's.
        let namesAnImage = chunk.identifier != 0 || chunk.number != 0
        let error: String?
        let loadedFrameNumber: UInt32
        if tooMuchData {
            RLog("continueFrameLoad: ERROR - too much data")
            error = Self.chunkedDataTooLargeError
            loadedFrameNumber = pending.frameNumber
        } else {
            pending.data += decodedPayload
            (error, loadedFrameNumber) = loadFrame(pending.command,
                                                   r: pending.frameNumber,
                                                   decodedData: pending.data,
                                                   imageSequence: pending.imageSequence)
        }
        let frameNumber = chunk.frameNumber != 0 ? chunk.frameNumber : loadedFrameNumber
        respondToDisplay(error: error,
                         identifier: namesAnImage ? chunk.identifier : pending.command.identifier,
                         imageNumber: namesAnImage ? chunk.number : pending.command.number,
                         placement: chunk.placement,
                         frameNumber: frameNumber,
                         q: chunk.q != 0 ? chunk.q : pending.command.q)
        return true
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
        func reply(_ error: String?) {
            respondToDisplay(error: error,
                             identifier: command.identifier,
                             imageNumber: command.number,
                             placement: command.placement,
                             q: command.q)
        }
        if namedImageIsIndexed(identifier: command.identifier, number: command.number) {
            RLog("executeComposeAnimationFrame: composition is not supported for indexed color images")
            reply(Self.indexedCompositionNotSupportedError)
            return
        }
        let key = storedImageKey(identifier: command.identifier, number: command.number)
        let image = key.flatMap { _images.peek($0) }
        if image?.animationSlot.animation == nil {
            let imageId = image?.metadata.identifier ?? unloadedImageIdentifier(identifier: command.identifier,
                                                                                 number: command.number)
            // The image has only its root frame, so a composition naming another frame fails
            // without making a copy of the image's pixels. kitty's messages end with a newline,
            // which a reply carries as a space.
            if command.r != 1 {
                RLog("executeComposeAnimationFrame: ERROR - no source frame \(command.r)")
                reply("ENOENT:No source frame number \(command.r) exists in image id: \(imageId)\n")
                return
            }
            if command.c != 1 {
                RLog("executeComposeAnimationFrame: ERROR - no destination frame \(command.c)")
                reply("ENOENT:No destination frame number \(command.c) exists in image id: \(imageId)\n")
                return
            }
        }
        // A retransmission may have left the image without data. kitty finds its root frame but
        // no pixels for it.
        let noDataError = "EINVAL:Failed to get data for src frame: 0"
        guard let key, let image else {
            RLog("executeComposeAnimationFrame: ERROR - the image has no data")
            reply(noDataError)
            return
        }
        let animation: KittyAnimation
        switch self.animation(of: image) {
        case .found(let found):
            animation = found
        case .noData:
            RLog("executeComposeAnimationFrame: ERROR - the image has no data")
            reply(noDataError)
            return
        case .noRoom:
            reply("ENOSPC:Failed to store image data in cache")
            return
        }
        let keys = KittyAnimation.CompositionKeys(sourceFrameNumber: command.r,
                                                  destinationFrameNumber: command.c,
                                                  destinationX: command.x,
                                                  destinationY: command.y,
                                                  sourceX: command.X,
                                                  sourceY: command.Y,
                                                  width: command.w,
                                                  height: command.h,
                                                  composeMode: command.composeMode)
        switch animation.compose(keys,
                                 imageId: image.metadata.identifier,
                                 byteLimit: frameByteLimit(of: image),
                                 now: clock()) {
        case .failed(let error):
            RLog("executeComposeAnimationFrame: ERROR - \(error)")
            // kitty ends these messages with a newline, which a reply carries as a space.
            reply(error.hasPrefix("ENOENT:") ? error + "\n" : error)
        case .composed(let change):
            attach(animation, to: image)
            animationDidChange(image, key: key, change: change)
            reply(nil)
        }
    }

    func executeControlAnimation(_ command: KittyImageCommand.AnimationControl) {
        if let accumulator, command.identifier == 0 || command.number == 0 {
            // kitty applies an animation control command that arrives during a chunked
            // transmission to the image being loaded, whatever image the command names, and
            // sends no reply. That image has only its root frame, so what the command sets is
            // kept for the image the transmission makes. When a query has freed
            // that image, kitty refuses the command as naming an image that does not exist. A
            // command that names both an image id and an image number is refused before any of
            // this, below.
            if accumulator.query {
                RLog("executeControlAnimation: ERROR - the image being loaded was freed by a query")
                respondToDisplay(error: "ENOENT:Animation command refers to non-existent image with id: \(command.identifier) and number: \(command.number)",
                                 identifier: command.identifier,
                                 imageNumber: command.number,
                                 placement: command.placement,
                                 frameNumber: command.r,
                                 q: command.q)
            }
            DLog("executeControlAnimation: an animation control command applies to the image being transmitted")
            accumulator.pendingControl = KittyAnimation.combined(accumulator.pendingControl, KittyAnimation.ControlKeys(command))
            return
        }
        // kitty sends no reply to an animation control command that names an existing image.
        guard animationCommandNamesAnImage(identifier: command.identifier,
                                           number: command.number,
                                           placement: command.placement,
                                           frameNumber: command.r,
                                           q: command.q) else {
            return
        }
        guard let key = storedImageKey(identifier: command.identifier, number: command.number),
              let image = _images.peek(key) else {
            DLog("executeControlAnimation: the image has no data")
            return
        }
        guard image.indexed == nil else {
            // An indexed image can have no frames but its root, and its bitmap is remade when
            // the palette changes, so it gets no animation.
            DLog("executeControlAnimation: ignoring an animation control command for an indexed color image")
            return
        }
        controlAnimation(command, image: image, key: key)
    }

    private func controlAnimation(_ command: KittyImageCommand.AnimationControl, image: Image, key: UInt64) {
        let keys = KittyAnimation.ControlKeys(command)
        guard let animation = image.animationSlot.animation else {
            // The image has only its root frame, so nothing changes that is drawn. What the
            // command sets is kept for when frames arrive, without a copy of the pixels.
            DLog("controlAnimation: remembering the command for image \(image.metadata.identifier), which has no frames")
            image.animationSlot.pendingControl = KittyAnimation.combined(image.animationSlot.pendingControl, keys)
            return
        }
        let change = animation.control(keys, now: clock())
        DLog("controlAnimation: image \(image.metadata.identifier) state=\(animation.state) current=\(animation.currentFrameIndex + 1)/\(animation.frameCount)")
        animationDidChange(image, key: key, change: change)
    }

    // Deletes an animation frame of the image a delete command (d=f or d=F) names, as kitty's
    // handle_delete_frame_command does. The r key gives the frame number: 0 means the root frame
    // and a number past the last frame means the last frame. For an image with no frames but its
    // root, d=f does nothing and d=F frees the image with its placements.
    private func deleteAnimationFrame(_ command: KittyImageCommand.DeleteImage) {
        guard command.imageId != 0 || command.I != 0 else {
            DLog("deleteAnimationFrame: a delete frame command with neither an image id nor an image number")
            return
        }
        let freesImage = command.d == "F"
        guard let key = storedImageKey(identifier: command.imageId, number: command.I),
              let image = _images.peek(key) else {
            if freesImage {
                // An image left without data by a retransmission has only its root frame.
                if command.imageId != 0 {
                    unloadedImages.removeValue(forKey: command.imageId)
                } else if case .unloaded(let identifier) = newestImage(withNumber: command.I) {
                    unloadedImages.removeValue(forKey: identifier)
                }
            }
            return
        }
        guard let animation = image.animationSlot.animation else {
            freeImageWithOnlyItsRootFrame(image, key: key, freesImage: freesImage)
            return
        }
        switch animation.deleteFrame(command.r, byteLimit: frameByteLimit(of: image), now: clock()) {
        case .onlyRootFrame:
            freeImageWithOnlyItsRootFrame(image, key: key, freesImage: freesImage)
        case .refused:
            RLog("deleteAnimationFrame: ERROR - the frames composed over frame \(command.r) could not be kept")
        case .deleted(let change):
            animationDidChange(image, key: key, change: change)
        }
    }

    // d=F frees an image that has only its root frame, with its placements; d=f leaves it.
    private func freeImageWithOnlyItsRootFrame(_ image: Image, key: UInt64, freesImage: Bool) {
        guard freesImage else {
            return
        }
        DLog("deleteAnimationFrame: freeing image \(image.metadata.identifier), which has only its root frame")
        let removedPlacements = removePlacements(ofImageWithUniqueId: image.uniqueId)
        deleteImage(forKey: key)
        if removedPlacements {
            delegate?.kittyImageControllerPlacementsDidChange()
        }
    }

    // MARK: - Running animations

    // Whether any image's animation may be running, so that advanceAnimations has work to do.
    // Set when a command starts an animation or changes a running one, and cleared by
    // advanceAnimations when it finds none running.
    @objc private(set) var hasRunningAnimations = false

    // The time on a clock that never goes back, in seconds. Tests replace it.
    var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    // Called before a frame is drawn. Moves each running animation whose image is drawn to the
    // frame due now, as kitty's scan_active_animations does. As kitty does, only an image with a
    // placement that will be drawn moves on: one whose rows include a line from absolute line
    // `first` up to but not including `end`, or, with `drawsVirtualPlacements`, any virtual
    // placement or placement relative to one, since their placeholders may be anywhere. Returns
    // whether an image now shows another frame. `secondsUntilNextFrame` is set to how long from
    // now the next frame is due without any command, or infinity when none is, so the caller can
    // refresh again in time to show it.
    @objc(advanceAnimationsFromLine:toLine:drawsVirtualPlacements:secondsUntilNextFrame:)
    func advanceAnimations(from first: Int64,
                           to end: Int64,
                           drawsVirtualPlacements: Bool,
                           secondsUntilNextFrame: UnsafeMutablePointer<Double>) -> Bool {
        secondsUntilNextFrame.pointee = .infinity
        guard hasRunningAnimations else {
            return false
        }
        var drawn = Set<UUID>()
        if let cellSize = usableCellSize {
            let top = CGFloat(first) * cellSize.height
            let bottom = CGFloat(end) * cellSize.height
            for draw in draws() {
                if draw.virtual || draw.anchorRefId != 0 {
                    if drawsVirtualPlacements {
                        drawn.insert(draw.imageUniqueID)
                    }
                } else if draw.destinationFrame.maxY > top && draw.destinationFrame.minY < bottom {
                    drawn.insert(draw.imageUniqueID)
                }
            }
        }
        let now = clock()
        var running = false
        var changed = false
        for (_, image) in _images {
            guard let animation = image.animationSlot.animation, animation.runs else {
                continue
            }
            running = true
            animation.isDrawn = drawn.contains(image.uniqueId)
            let advance = animation.advance(now: now)
            if advance.changed {
                showCurrentFrame(of: image)
                changed = true
            }
            if let nextFrameAt = advance.nextFrameAt {
                secondsUntilNextFrame.pointee = min(secondsUntilNextFrame.pointee,
                                                    max(0, nextFrameAt - now))
            }
        }
        hasRunningAnimations = running
        return changed
    }

    // The 1-based number of the frame that the image with the given id shows, or 0 when there is
    // no such image. Used by tests.
    func currentFrameNumber(imageID: UInt32) -> Int {
        guard let image = _images.peek(UInt64(imageID)) else {
            return 0
        }
        return (image.animationSlot.animation?.currentFrameIndex ?? 0) + 1
    }

    // The number of frames of the image with the given id, its root frame included, or 0 when
    // there is no such image. Used by tests.
    func frameCount(imageID: UInt32) -> Int {
        guard let image = _images.peek(UInt64(imageID)) else {
            return 0
        }
        return image.animationSlot.animation?.frameCount ?? 1
    }

    // The bytes the image with the given id counts for against the budget, or nil when there is
    // no such image. Used by tests.
    func storedCost(imageID: UInt32) -> Int? {
        return _images.cost(forKey: UInt64(imageID))
    }

    // The bitmap the image with the given id shows, or nil when there is no such image. Used by
    // tests.
    func bitmap(imageID: UInt32) -> iTermImage? {
        return _images.peek(UInt64(imageID))?.image.value
    }

    // The bitmap of the root frame of the image with the given id, as it is saved. Used by tests.
    func rootBitmap(imageID: UInt32) -> iTermImage? {
        return _images.peek(UInt64(imageID)).flatMap { bitmapForSaving($0) }
    }

    // The pixels to save for an image: its root frame's. An animated image may show another frame,
    // and animations are not saved.
    private func bitmapForSaving(_ image: Image) -> iTermImage? {
        guard let animation = image.animationSlot.animation else {
            return image.image.value
        }
        guard let canvas = animation.rootFrameCanvas() else {
            return nil
        }
        return self.image(data: canvas.pixels,
                          bpp: 4,
                          width: UInt(animation.width),
                          height: UInt(animation.height),
                          colorSpace: animation.colorSpace)
    }

    // The id of the image without data that a command names by id, or else by number. kitty gives
    // an image sent with only a number an id, which its errors name.
    private func unloadedImageIdentifier(identifier: UInt32, number: UInt32) -> UInt32 {
        if identifier != 0 {
            return identifier
        }
        if case .unloaded(let unloaded) = newestImage(withNumber: number) {
            return unloaded
        }
        return 0
    }

    // Whether the image that an animation command names by id, or else by number, is in an
    // indexed color format. An image left without data by a retransmission is not.
    private func namedImageIsIndexed(identifier: UInt32, number: UInt32) -> Bool {
        if identifier != 0 {
            return _images.peek(UInt64(identifier))?.indexed != nil
        }
        if case .stored(let key) = newestImage(withNumber: number) {
            return _images.peek(key)?.indexed != nil
        }
        return false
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
        // As in kitty, an image left without data by a retransmission still exists.
        let exists =
            if identifier != 0 {
                _images.peek(UInt64(identifier)) != nil || unloadedImages[identifier] != nil
            } else {
                newestImage(withNumber: number) != nil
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

    // Carries out a delete command as kitty does. A lowercase letter removes placements and keeps
    // the image data of images that have an id; an image with no id is freed once it has no
    // placements, because no command can display it again. An uppercase letter frees every image
    // the command leaves with no placements, and I, N and R with no p key also free a named image
    // that already had none. The letters that select placements by position, by z-index or by
    // reaching the screen (a, c, p, q, x, y, z and their capitals) never select virtual
    // placements, and select a placement by the cells it covers at the position where it was
    // put. A placement positioned relative to a removed placement is not removed here: it stays
    // until draws() next builds the draw objects, as in kitty, so a later delete can still select
    // it.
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
        if accumulator != nil {
            // As in kitty, a delete command abandons a chunked transmission in progress, so its
            // later chunks begin a new transmission.
            DLog("executeDeleteImage: abandoning the chunked transmission in progress")
            accumulator = nil
        }
        if frameLoad != nil {
            // kitty abandons a chunked animation frame in progress in the same way, without a
            // reply.
            DLog("executeDeleteImage: abandoning the chunked animation frame in progress")
            frameLoad = nil
        }
        DLog("executeDeleteImage: d='\(command.d)' imageId=\(command.imageId) placementId=\(command.placementId) current placements=\(placements.count)")
        let count = placements.count
        let freeImages = command.d.first?.isUppercase ?? false
        switch command.d {
        case "a", "A":
            // Delete the placements that reach the screen. As in kitty, a placement reaches the
            // screen when the last row it covers at the position where it was put is on the
            // screen; placements wholly in the scrollback stay.
            let screenTop = delegate.kittyImageControllerScreenAbsLine()
            let cellSize = delegate.kittyImageControllerCellSize()
            deletePlacements(freeImages: freeImages) { placement in
                !placement.virtual && Self.ownBottomRow(of: placement, cellSize: cellSize) >= screenTop
            }

        case "i", "I":
            // Delete the placements of the image with the id given by the i key, or only its
            // placement with the id given by the p key. As in kitty, i=0 names no image.
            guard command.imageId != 0 else {
                break
            }
            let key = UInt64(command.imageId)
            guard let image = _images.peek(key) else {
                if freeImages && command.placementId == 0 {
                    // d=I with no p frees the named image when it has no placements. An image
                    // left without data by a retransmission never has any, so it is forgotten.
                    unloadedImages.removeValue(forKey: command.imageId)
                }
                break
            }
            if freeImages && command.placementId == 0 && placementCount(ofImageWithUniqueId: image.uniqueId) == 0 {
                removeImageWithoutPlacements(key)
                break
            }
            deletePlacements(freeImages: freeImages, reachingHeldPlacements: true) { placement in
                placement.image.uniqueId == image.uniqueId &&
                (command.placementId == 0 || placement.effectivePlacementId == command.placementId)
            }

        case "n", "N":
            // Delete the placements of the newest image with the number given by the I key, or
            // only its placement with the id given by the p key. As in kitty, the image is then
            // freed if it has no placements left, when the letter is uppercase or the image has
            // no id, whether or not a placement was deleted.
            switch newestImage(withNumber: command.I) {
            case .unloaded(let identifier):
                if freeImages {
                    unloadedImages.removeValue(forKey: identifier)
                }
            case .stored(let key):
                guard let image = _images.peek(key) else {
                    break
                }
                deletePlacements(freeImages: false, reachingHeldPlacements: true) { placement in
                    placement.image.uniqueId == image.uniqueId &&
                    (command.placementId == 0 || placement.effectivePlacementId == command.placementId)
                }
                if (freeImages || image.metadata.identifier == 0) &&
                    placementCount(ofImageWithUniqueId: image.uniqueId) == 0 {
                    removeImageWithoutPlacements(key)
                }
            case nil:
                break
            }

        case "c", "C":
            // Delete all placements that intersect with the current cursor position.
            let cursorCoord = delegate.kittyImageControllerCursorCoord()
            let cellSize = delegate.kittyImageControllerCellSize()
            deletePlacements(freeImages: freeImages) { placement in
                !placement.virtual &&
                placementIntersects(placement, column: cursorCoord.x, row: cursorCoord.y, cellSize: cellSize)
            }

        case "f", "F":
            deleteAnimationFrame(command)

        case "p", "P":
            // Delete all placements that intersect a specific cell, the cell is specified using the x and y keys
            let offset = delegate.kittyImageControllerScreenAbsLine()
            let coord = VT100GridAbsCoord(x: Int32(clamping: command.x) - 1,
                                          y: Int64(command.y) - 1 + offset)
            let cellSize = delegate.kittyImageControllerCellSize()
            deletePlacements(freeImages: freeImages) { placement in
                !placement.virtual &&
                placementIntersects(placement, column: coord.x, row: coord.y, cellSize: cellSize)
            }

        case "q", "Q":
            // Delete all placements that intersect a specific cell having a specific z-index.
            // The cell and z-index is specified using the x, y and z keys.
            let offset = delegate.kittyImageControllerScreenAbsLine()
            // Like d=p, x and y are cursor positions, so x=1,y=1 is the top-left cell.
            let coord = VT100GridAbsCoord(x: Int32(clamping: command.x) - 1,
                                          y: Int64(command.y) - 1 + offset)
            let cellSize = delegate.kittyImageControllerCellSize()
            deletePlacements(freeImages: freeImages) { placement in
                !placement.virtual &&
                placement.zIndex == command.z &&
                placementIntersects(placement, column: coord.x, row: coord.y, cellSize: cellSize)
            }

        case "r", "R":
            // Delete the placements of every image whose id is at least the x key and at most the
            // y key (added in kitty version 0.33.0). Images with no id are never in the range.
            func inRange(_ identifier: UInt32) -> Bool {
                return identifier != 0 && identifier >= command.x && identifier <= command.y
            }
            if freeImages && command.placementId == 0 {
                // As in kitty, the uppercase letter also frees the images in the range that have
                // no placements, including images left without data by a retransmission.
                removeImages { _, image in
                    inRange(image.metadata.identifier) &&
                    placementCount(ofImageWithUniqueId: image.uniqueId) == 0
                }
                unloadedImages = unloadedImages.filter { identifier, _ in !inRange(identifier) }
            }
            deletePlacements(freeImages: freeImages, reachingHeldPlacements: true) { placement in
                inRange(placement.image.metadata.identifier)
            }

        case "x", "X":
            // Delete all placements that intersect the specified column, specified using the x key.
            // As kitty's x_filter_func tests no row, this also reaches the placements that folds
            // and portholes hold.
            let cellSize = delegate.kittyImageControllerCellSize()
            deletePlacements(freeImages: freeImages, reachingHeldPlacements: true) { placement in
                !placement.virtual &&
                placementIntersects(placement, column: Int32(clamping: command.x) - 1, row: nil, cellSize: cellSize)
            }

        case "y", "Y":
            // Delete all placements that intersect the specified row, specified using the y key.
            let offset = delegate.kittyImageControllerScreenAbsLine()
            let cellSize = delegate.kittyImageControllerCellSize()
            deletePlacements(freeImages: freeImages) { placement in
                !placement.virtual &&
                placementIntersects(placement, column: nil, row: Int64(command.y) - 1 + offset, cellSize: cellSize)
            }

        case "z", "Z":
            // Delete all placements that have the specified z-index, specified using the z key.
            // As kitty's z_filter_func tests no position, this also reaches the placements that
            // folds and portholes hold.
            deletePlacements(freeImages: freeImages, reachingHeldPlacements: true) { placement in
                !placement.virtual && placement.zIndex == command.z
            }

        default:
            // Undocumented
            // Not private: the delete command is a protocol letter, not user text.
            RLog("executeDeleteImage: unrecognized delete command '\(command.d)'")
            break
        }

        DLog("executeDeleteImage: finished, placements changed from \(count) to \(placements.count)")
        if placements.count != count {
            delegate.kittyImageControllerPlacementsDidChange()
        }
    }

    // Removes the placements that pass `test`, as a delete command does. With
    // `reachingHeldPlacements`, the placements that folds and portholes hold and that pass `test`
    // are dropped too, so they do not come back when their lines are restored. kitty's filters
    // for the letters that pass reachingHeldPlacements (by image, by column and by z-index) test
    // no row. Then, as kitty does, frees at once each image that had a placement that passed and
    // has none left, if `freeImages` is true or the image has no id (no command could display such
    // an image again).
    private func deletePlacements(freeImages: Bool,
                                  reachingHeldPlacements: Bool = false,
                                  where test: (Placement) -> Bool) {
        let matched = placements.values.filter(test) + (reachingHeldPlacements ? dropHeldPlacements(where: test) : [])
        guard !matched.isEmpty else {
            return
        }
        let candidates = Set(matched
            .filter { freeImages || $0.image.metadata.identifier == 0 }
            .map(\.image.uniqueId))
        removePlacements(withRefIds: Set(matched.map(\.refId)))
        removeImagesWithoutPlacements(candidates)
    }

    // Whether `placement`, at the cursor position where it was put, covers the given column and
    // row. A nil column or row matches any. As in kitty, a relative placement is selected by where
    // it was put, not by where it is drawn, so one whose parent was removed can still be selected.
    private func placementIntersects(_ placement: Placement,
                                     column: Int32?,
                                     row: Int64?,
                                     cellSize: NSSize) -> Bool {
        let rect = Self.ownPixelRect(of: placement, cellSize: cellSize)
        if let column, !Self.pixelRect(rect, intersectsColumn: column, cellSize: cellSize) {
            return false
        }
        if let row, !Self.pixelRect(rect, intersectsRow: row, cellSize: cellSize) {
            return false
        }
        return true
    }

    // Deletes the image stored under `key`, which the caller has made sure has no placements.
    private func removeImageWithoutPlacements(_ key: UInt64) {
        DLog("removeImageWithoutPlacements: key=0x\(String(key, radix: 16))")
        deleteImage(forKey: key)
    }

    // The draw objects for the placements, built when first read after a change and cached until
    // the next change, so a burst of commands costs one build. Building them also removes, as kitty
    // does, the placements that can no longer be drawn: non-virtual placements whose rows at the
    // position where they were put are all above the oldest line in the scrollback, and then the
    // placements whose parents cannot be followed to an absolute or a virtual placement. Images
    // left with no placements by the second kind are freed. A placement relative to a virtual
    // placement is never removed for want of a position: as in kitty it stays, and is drawn only
    // while placeholders of the virtual placement are shown. Like any non-virtual placement it is
    // removed once the rows it covers at the cursor position where it was put leave the
    // scrollback. A placement whose ancestor a fold or a porthole holds is kept but not drawn
    // until the ancestor is put back. Neither removing placements nor freeing images notifies the
    // delegate, so this never re-enters itself.
    @objc(draws)
    func draws() -> [iTermKittyImageDraw] {
        if let cachedDraws {
            return cachedDraws
        }
        guard let delegate else {
            DLog("draws(): no delegate, returning empty array")
            return []
        }
        drawsBuildCount += 1
        let cellSize = delegate.kittyImageControllerCellSize()
        DLog("draws(): cellSize=\(cellSize), placements.count=\(placements.count) firstRetainedAbsLine=\(firstRetainedAbsLine)")
        // As in kitty, a non-virtual placement goes once the rows it covers at the position where
        // it was put have left the scrollback, wherever its parents place it. kitty removes these
        // as lines scroll away, before it builds the next frame, so they go first here.
        var scrolledOut = Set<Int>()
        var lowestBottomRow: Int64?
        for placement in placements.values where !placement.virtual {
            let bottom = Self.ownBottomRow(of: placement, cellSize: cellSize)
            if bottom < firstRetainedAbsLine {
                DLog("draws(): refId=\(placement.refId) has scrolled out of the scrollback")
                scrolledOut.insert(placement.refId)
            } else {
                lowestBottomRow = min(lowestBottomRow ?? bottom, bottom)
            }
        }
        // The minimum covers every non-virtual placement that stays after this pass. Removing more
        // placements below can only raise the true minimum, so the value stays a lower bound.
        lowestPrunableBottomRow = lowestBottomRow
        if !scrolledOut.isEmpty {
            removePlacements(withRefIds: scrolledOut)
            // As in kitty, an image with no id whose placements are all gone is freed: no command
            // can display it again.
            removeImages { _, image in
                image.metadata.identifier == 0 && placementCount(ofImageWithUniqueId: image.uniqueId) == 0
            }
        }
        // As kitty does when it builds a frame, remove the placements whose parents cannot be
        // followed to an absolute or a virtual placement, such as those relative to a removed
        // placement, and free the images of those placements that are left with no placements,
        // whether or not they have an id.
        var drawable = [(placement: Placement, rect: NSRect, anchorRefId: Int)]()
        var unresolvable = Set<Int>()
        var imagesOfUnresolvable = Set<UUID>()
        let held = heldRefIds
        for placement in placementsInCreationOrder {
            DLog("draws(): placement refId=\(placement.refId) imageID=\(placement.image.metadata.identifier) placementID=\(placement.placementId) virtual=\(placement.virtual)")
            let origin: NSPoint
            var anchorRefId = 0
            switch resolvedOrigin(of: placement, cellSize: cellSize, held: held) {
            case .ancestorHeld:
                // It is kept, undrawn, and drawn again once its ancestor is put back.
                DLog("draws(): an ancestor of refId=\(placement.refId) is held by a fold or a porthole")
                continue
            case .unresolvable:
                DLog("draws(): cannot resolve the position of refId=\(placement.refId)")
                unresolvable.insert(placement.refId)
                imagesOfUnresolvable.insert(placement.image.uniqueId)
                continue
            case .anchored(let virtualRefId, let offset):
                origin = offset
                anchorRefId = virtualRefId
            case .origin(let resolved):
                origin = resolved
            }
            if !placement.virtual && (placement.sourceRect.width <= 0 || placement.sourceRect.height <= 0) {
                // The source rectangle starts past the image's right or bottom edge. kitty keeps
                // such a placement but nothing of it can be seen: whatever area it covers on the
                // screen, every pixel samples the transparent border outside the image's texture.
                DLog("draws(): refId=\(placement.refId) shows none of its image")
                continue
            }
            let rect = NSRect(origin: origin, size: placement.drawnPixelSize(cellSize: cellSize))
            drawable.append((placement, rect, anchorRefId))
        }
        if !unresolvable.isEmpty {
            removePlacements(withRefIds: unresolvable)
            removeImagesWithoutPlacements(imagesOfUnresolvable)
        }
        cachedDrawsShowIndexedImages = recolorIndexedImages(of: drawable.map(\.placement))
        // kitty draws in order of z-index, then of when the image was first transmitted, then of
        // when the placement was made (the sort at the end of grman_update_layers), so this is the
        // order from bottom to top.
        drawable.sort { lhs, rhs in
            let left = (lhs.placement.zIndex, lhs.placement.image.sequence, lhs.placement.refId)
            let right = (rhs.placement.zIndex, rhs.placement.image.sequence, rhs.placement.refId)
            return left < right
        }
        let result = drawable.compactMap { placement, rect, anchorRefId -> iTermKittyImageDraw? in
            return iTermKittyImageDraw(placement: placement,
                                       destinationFrame: rect,
                                       cellSize: cellSize,
                                       anchorRefId: anchorRefId)
        }
        DLog("draws(): returning \(result.count) draws")
        if gDebugLogging.boolValue {
            for (index, draw) in result.enumerated() {
                DLog("draws(): result[\(index)]: \(draw)")
            }
        }
        cachedDraws = result
        return result
    }
}

// MARK: - Saving and restoring

// The images and placements are saved with a session's contents, so they survive a relaunch.
// Positions are saved relative to the first line of the saved contents, as the interval tree's
// are. Each image's pixels go in a record of their own whose generation never changes, so a save
// writes them only once. Not saved: placements that a fold or porthole holds, a chunked
// transmission in progress, and the record of images whose new transmission has started.
extension KittyImageController {
    private enum RestorationKey {
        static let graphics = "Kitty Graphics"
        static let primary = "Primary"
        static let alternate = "Alternate"

        static let version = "Version"
        static let imageOrder = "Image Order"
        static let images = "Images"
        static let imageWrapper = "Image"
        static let placements = "Placements"
        static let nextRefId = "Next Ref ID"
        static let nextIdlessImageKey = "Next Idless Image Key"
        static let lastIdlessImageKey = "Last Idless Image Key"
        static let hiddenScreenTop = "Hidden Screen Top"

        // Image order entries
        static let persistentId = "Persistent ID"
        static let storeKey = "Key"

        // Image records
        static let generation = "Generation"
        static let identifier = "Identifier"
        static let imageNumber = "Number"
        static let pixelWidth = "Pixel Width"
        static let pixelHeight = "Pixel Height"
        static let width = "Width"
        static let height = "Height"
        static let pixels = "Pixels"
        static let colorSpaceName = "Color Space Name"
        static let colorSpaceICC = "Color Space ICC"
        static let indices = "Indices"
        static let indicesHaveAlpha = "Indices Have Alpha"

        // Placements
        static let refId = "Ref ID"
        static let imagePersistentId = "Image"
        static let placementId = "Placement ID"
        static let originX = "Origin X"
        static let originY = "Origin Y"
        static let parentRefId = "Parent Ref ID"
        static let displacementX = "Displacement X"
        static let displacementY = "Displacement Y"
        static let cursorX = "Cursor X"
        static let cursorY = "Cursor Y"
        static let offsetX = "Offset X"
        static let offsetY = "Offset Y"
        static let sourceRect = "Source Rect"
        static let rows = "Rows"
        static let columns = "Columns"
        static let zIndex = "Z"
        static let virtual = "Virtual"
        static let rowsClippedAtScreenTop = "Rows Clipped At Screen Top"
    }

    private static let restorationVersion = 1

    // Saves the images and placements of both screens' stores under the contents' encoder.
    // `lineOffset` is the absolute line number of the first line of the saved contents. A screen
    // with no images saves nothing. `alternate` is nil when there is no alternate screen.
    // `keepsUnplacedImagesWithIds` says whether to save images that have an id but no saved
    // placement. Only a program that knows the id can place such an image again, so they are
    // worth saving only when the restored session may reattach to the running job.
    @objc(encodeGraphicsWithEncoder:primary:alternate:lineOffset:keepsUnplacedImagesWithIds:)
    static func encodeGraphics(encoder: iTermEncoderAdapter,
                               primary: KittyImageController,
                               alternate: KittyImageController?,
                               lineOffset: Int64,
                               keepsUnplacedImagesWithIds: Bool) {
        let stores = [(RestorationKey.primary, primary), (RestorationKey.alternate, alternate)].compactMap { key, store in
            store.map { (key, $0) }
        }.filter { !$0.1._images.keys.isEmpty }
        guard !stores.isEmpty else {
            return
        }
        encoder.encodeDictionary(withKey: RestorationKey.graphics,
                                 generation: iTermGenerationAlwaysEncode) { subencoder in
            for (key, store) in stores {
                subencoder.encodeDictionary(withKey: key,
                                            generation: iTermGenerationAlwaysEncode) { storeEncoder in
                    store.encode(with: storeEncoder,
                                 lineOffset: lineOffset,
                                 keepsUnplacedImagesWithIds: store.keepsUnplacedImagesWithIdsForTesting ?? keepsUnplacedImagesWithIds)
                    return true
                }
            }
            return true
        }
    }

    // Restores what encodeGraphics(encoder:primary:alternate:lineOffset:) saved. `contents` is the
    // dictionary of the session's contents. `lineOffset` is the absolute line number that the
    // first line of the restored contents has.
    @objc(restoreGraphicsFromContents:primary:alternate:lineOffset:)
    static func restoreGraphics(contents: NSDictionary,
                                primary: KittyImageController,
                                alternate: KittyImageController,
                                lineOffset: Int64) {
        guard let graphics = contents[RestorationKey.graphics] as? [String: Any] else {
            return
        }
        if let dict = graphics[RestorationKey.primary] as? [String: Any] {
            primary.restore(from: dict, lineOffset: lineOffset)
        }
        if let dict = graphics[RestorationKey.alternate] as? [String: Any] {
            alternate.restore(from: dict, lineOffset: lineOffset)
        }
    }

    // Whether the parents of `placement` can be followed to an absolute or a virtual placement in
    // `placements` within the depth limit, as resolvedOrigin(of:cellSize:) follows them.
    private static func parentsResolve(of placement: Placement, among placements: [Int: Placement]) -> Bool {
        var current = placement
        var steps = 0
        while let parentRefId = current.parentRefId {
            guard steps < parentDepthLimit, let parent = placements[parentRefId] else {
                return false
            }
            steps += 1
            current = parent
        }
        return true
    }

    private func encode(with encoder: iTermEncoderAdapter,
                        lineOffset: Int64,
                        keepsUnplacedImagesWithIds: Bool) {
        let cellSize = usableCellSize
        // A non-virtual placement whose own rows are above the saved contents would be removed
        // as scrolled out as soon as it was restored.
        let placementsInSavedContents = placementsInCreationOrder.filter { placement in
            guard !placement.virtual, let cellSize else {
                return true
            }
            return Self.ownBottomRow(of: placement, cellSize: cellSize) >= lineOffset
        }
        // Forget images that have left the store.
        if !unserializableImageIds.isEmpty {
            unserializableImageIds.formIntersection(_images.map { $0.1.persistentId })
        }

        // The images' records are written first, because serializing an image can fail, and
        // then the placements of that image and those relative to them are left out too. Images
        // left out only because of that keep their records, which restore ignores because they
        // are not in the image order.
        let attempted = savedPlacementsAndImages(placementsInSavedContents: placementsInSavedContents,
                                                 keepsUnplacedImagesWithIds: keepsUnplacedImagesWithIds)
        let unserializableCountBefore = unserializableImageIds.count
        encoder.encodeArray(withKey: RestorationKey.images,
                            identifiers: attempted.images.map(\.image.persistentId),
                            generation: iTermGenerationAlwaysEncode) { imageEncoder, i, _, _ in
            let image = attempted.images[i].image
            // Runs only when the record's generation differs from the saved one, so the pixels
            // are serialized once per image.
            return imageEncoder.encodeDictionary(withKey: RestorationKey.imageWrapper,
                                                 generation: image.effectiveEncodingGeneration) { recordEncoder in
                imageRecordSerializationCount += 1
                guard imageSerializationFailsForTesting?(image.metadata.identifier) != true,
                      let record = Self.restorableRecord(of: image, bitmap: bitmapForSaving(image)) else {
                    RLog("Kitty image \(image.metadata.identifier) could not be serialized. It will not be saved.")
                    unserializableImageIds.insert(image.persistentId)
                    return false
                }
                recordEncoder.merge(record)
                return true
            }
        }
        let (savedPlacements, savedImages) = if unserializableImageIds.count == unserializableCountBefore {
            attempted
        } else {
            savedPlacementsAndImages(placementsInSavedContents: placementsInSavedContents,
                                     keepsUnplacedImagesWithIds: keepsUnplacedImagesWithIds)
        }

        var state: [String: Any] = [
            RestorationKey.version: Self.restorationVersion,
            // The order the images were first transmitted in, which decides the drawing order of
            // placements with the same z-index. It is not in the images' records because those
            // are written once and sequence numbers are not comparable across launches.
            RestorationKey.imageOrder: savedImages.map { entry in
                [RestorationKey.persistentId: entry.image.persistentId,
                 RestorationKey.storeKey: NSNumber(value: entry.key)]
            },
            RestorationKey.placements: savedPlacements.map { placement in
                Self.restorableDictionary(of: placement, lineOffset: lineOffset)
            },
            RestorationKey.nextRefId: nextRefId,
            RestorationKey.nextIdlessImageKey: NSNumber(value: nextIdlessImageKey),
        ]
        if let lastIdlessImageKey {
            state[RestorationKey.lastIdlessImageKey] = NSNumber(value: lastIdlessImageKey)
        }
        if let hiddenScreenTop {
            state[RestorationKey.hiddenScreenTop] = NSNumber(value: hiddenScreenTop - lineOffset)
        }
        encoder.merge(state)
    }

    // The placements and images to save, in creation order and transmission order. Images that
    // have no pixels or could not be serialized are not saved, and neither are their placements.
    // A relative placement whose parents cannot be followed to a saved absolute or virtual
    // placement would be removed, and its image freed, the first time the restored store draws,
    // so it is not saved either. An image with no id can be displayed again only through its
    // placements, and one with an id only through its placements or a program that knows its id.
    private func savedPlacementsAndImages(placementsInSavedContents: [Placement],
                                          keepsUnplacedImagesWithIds: Bool) -> (placements: [Placement], images: [(key: UInt64, image: Image)]) {
        let storable = _images.compactMap { key, image -> (key: UInt64, image: Image)? in
            guard image.image.value != nil, !unserializableImageIds.contains(image.persistentId) else {
                return nil
            }
            return (key, image)
        }
        let storableIds = Set(storable.map(\.image.uniqueId))
        let candidates = Dictionary(uniqueKeysWithValues: placementsInSavedContents.filter {
            storableIds.contains($0.image.uniqueId)
        }.map { ($0.refId, $0) })
        let placements = placementsInSavedContents.filter {
            candidates[$0.refId] != nil && Self.parentsResolve(of: $0, among: candidates)
        }
        let placedImages = Set(placements.map(\.image.uniqueId))
        let images = storable.filter { entry in
            placedImages.contains(entry.image.uniqueId) || (keepsUnplacedImagesWithIds && entry.image.metadata.identifier != 0)
        }.sorted { $0.image.sequence < $1.image.sequence }
        return (placements, images)
    }

    // Replaces this store's images and placements with saved ones.
    private func restore(from dict: [String: Any], lineOffset: Int64) {
        guard (dict[RestorationKey.version] as? NSNumber)?.intValue == Self.restorationVersion else {
            RLog("Not restoring kitty images: unknown version \(String(describing: dict[RestorationKey.version]))")
            return
        }
        clear()

        var records = [String: [String: Any]]()
        for case let wrapper as [String: Any] in dict[RestorationKey.images] as? [Any] ?? [] {
            guard let record = wrapper[RestorationKey.imageWrapper] as? [String: Any],
                  let persistentId = record[RestorationKey.persistentId] as? String else {
                continue
            }
            records[persistentId] = record
        }

        // Image persistent id -> unique id of the restored image.
        var restoredImages = [String: UUID]()
        var maximumIdlessKey: UInt64?
        for case let entry as [String: Any] in dict[RestorationKey.imageOrder] as? [Any] ?? [] {
            guard let persistentId = entry[RestorationKey.persistentId] as? String,
                  let key = (entry[RestorationKey.storeKey] as? NSNumber)?.uint64Value,
                  let record = records[persistentId],
                  let image = restoredImage(from: record, persistentId: persistentId) else {
                continue
            }
            // An image with an id is stored under its id; the others under keys of their own.
            if image.metadata.identifier != 0 {
                guard key == UInt64(image.metadata.identifier) else {
                    continue
                }
            } else {
                guard key > UInt64(UInt32.max) else {
                    continue
                }
                maximumIdlessKey = max(maximumIdlessKey ?? key, key)
            }
            _ = handleEvictions(storeImage(image, key: key))
            restoredImages[persistentId] = image.uniqueId
        }

        let storedImagesByUniqueId = Dictionary(_images.map { ($0.1.uniqueId, $0.1) },
                                                uniquingKeysWith: { first, _ in first })
        let cellSize = usableCellSize
        var loaded = [Placement]()
        var loadedRefIds = [Int: Placement]()
        for case let placementDict as [String: Any] in dict[RestorationKey.placements] as? [Any] ?? [] {
            guard let persistentId = placementDict[RestorationKey.imagePersistentId] as? String,
                  let uniqueId = restoredImages[persistentId],
                  let image = storedImagesByUniqueId[uniqueId],
                  let placement = Self.restoredPlacement(from: placementDict,
                                                         image: image,
                                                         lineOffset: lineOffset),
                  loadedRefIds[placement.refId] == nil else {
                continue
            }
            loaded.append(placement)
            loadedRefIds[placement.refId] = placement
        }
        // A placement relative to one that could not be restored, such as one whose image could
        // not be loaded, could not be drawn. As draws() would, remove it and free its image if
        // that leaves the image with no placements, whether or not it has an id.
        var imagesOfUnresolvable = Set<UUID>()
        var maximumRefId = 0
        for var placement in loaded {
            guard Self.parentsResolve(of: placement, among: loadedRefIds) else {
                DLog("Not restoring kitty placement \(placement.refId): its parents were not restored")
                imagesOfUnresolvable.insert(placement.image.uniqueId)
                continue
            }
            if let cellSize {
                placement.pixelOffset = Placement.clampedOffset(placement.pixelOffset, cellSize: cellSize)
            }
            // Without a cell size the lowest prunable row is a guess, but draws() sets it again
            // when it next builds the draws, and cellSizeDidChange() clamps the offsets once the
            // cell size is known.
            store(placement, cellSize: cellSize ?? NSSize(width: 1, height: 1))
            maximumRefId = max(maximumRefId, placement.refId)
        }
        removeImagesWithoutPlacements(imagesOfUnresolvable)

        nextRefId = max((dict[RestorationKey.nextRefId] as? NSNumber)?.intValue ?? 1, maximumRefId + 1)
        let savedNextIdlessKey = (dict[RestorationKey.nextIdlessImageKey] as? NSNumber)?.uint64Value ?? 0
        nextIdlessImageKey = max(nextIdlessImageKey,
                                 savedNextIdlessKey,
                                 maximumIdlessKey.map { $0 + 1 } ?? 0)
        if let key = (dict[RestorationKey.lastIdlessImageKey] as? NSNumber)?.uint64Value,
           _images.peek(key) != nil {
            lastIdlessImageKey = key
        }
        if let top = (dict[RestorationKey.hiddenScreenTop] as? NSNumber)?.int64Value {
            hiddenScreenTop = top + lineOffset
        }
        RLog("Restored \(_images.keys.count) kitty images and \(placements.count) placements")
        if !placements.isEmpty {
            delegate?.kittyImageControllerPlacementsDidChange()
        }
    }

    // MARK: Images

    // `bitmap` is the image's pixels to save (see bitmapForSaving(_:)). Only the root frame of an
    // animated image is saved, so it is restored without its animation.
    private static func restorableRecord(of image: Image, bitmap: iTermImage?) -> [String: Any]? {
        var record: [String: Any] = [
            RestorationKey.persistentId: image.persistentId,
            // The delta encoder doesn't give a record's generation back, so it is kept in the
            // record to be adopted when the image is restored.
            RestorationKey.generation: image.effectiveEncodingGeneration,
            RestorationKey.identifier: NSNumber(value: image.metadata.identifier),
            RestorationKey.imageNumber: NSNumber(value: image.metadata.imageNumber),
        ]
        if let indexed = image.indexed {
            // The colors come from the palette when the image is restored, as they would if the
            // palette changed.
            guard let compressed = Self.compressed(indexed.indices) else {
                return nil
            }
            record[RestorationKey.indices] = compressed
            record[RestorationKey.pixelWidth] = NSNumber(value: indexed.width)
            record[RestorationKey.pixelHeight] = NSNumber(value: indexed.height)
            record[RestorationKey.indicesHaveAlpha] = indexed.hasAlpha
            return record
        }
        guard let bitmap,
              let bitmapRecord = Self.restorableRecord(of: bitmap) else {
            return nil
        }
        record.merge(bitmapRecord) { _, new in new }
        return record
    }

    // The first frame's pixels as premultiplied RGBA in the image's own color space, compressed.
    // A bitmap decoded from an animated PNG is drawn by its first frame only.
    private static func restorableRecord(of bitmap: iTermImage) -> [String: Any]? {
        guard let nsimage = bitmap.images.firstObject as? NSImage,
              let cgImage = nsimage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else {
            return nil
        }
        let colorSpace: CGColorSpace
        if let space = cgImage.colorSpace, space.model == .rgb {
            colorSpace = space
        } else {
            colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        }
        let bytesPerRow = width * 4
        var pixels = Data(count: bytesPerRow * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress,
                                          width: width,
                                          height: height,
                                          bitsPerComponent: 8,
                                          bytesPerRow: bytesPerRow,
                                          space: colorSpace,
                                          bitmapInfo: Self.restoredBitmapInfo.rawValue) else {
                return false
            }
            context.setBlendMode(.copy)
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn, let compressed = Self.compressed(pixels) else {
            return nil
        }
        var record: [String: Any] = [
            RestorationKey.pixels: compressed,
            RestorationKey.pixelWidth: width,
            RestorationKey.pixelHeight: height,
            RestorationKey.width: Double(bitmap.scaledSize.width),
            RestorationKey.height: Double(bitmap.scaledSize.height),
        ]
        if let name = colorSpace.name {
            record[RestorationKey.colorSpaceName] = name as String
        } else if let icc = colorSpace.copyICCData() {
            record[RestorationKey.colorSpaceICC] = icc as Data
        }
        return record
    }

    private static let restoredBitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)

    private func restoredImage(from record: [String: Any], persistentId: String) -> Image? {
        guard let identifier = (record[RestorationKey.identifier] as? NSNumber)?.uint32Value,
              let imageNumber = (record[RestorationKey.imageNumber] as? NSNumber)?.uint32Value,
              let pixelWidth = (record[RestorationKey.pixelWidth] as? NSNumber)?.intValue,
              let pixelHeight = (record[RestorationKey.pixelHeight] as? NSNumber)?.intValue,
              pixelWidth > 0, pixelHeight > 0,
              case let (pixelCount, overflow) = pixelWidth.multipliedReportingOverflow(by: pixelHeight),
              !overflow, pixelCount <= maximumDataSize else {
            return nil
        }
        let bitmap: iTermImage?
        var indexed: IndexedPixels?
        if let compressedIndices = record[RestorationKey.indices] as? Data {
            let hasAlpha = (record[RestorationKey.indicesHaveAlpha] as? NSNumber)?.boolValue ?? false
            guard let indices = Self.decompressed(compressedIndices),
                  indices.count == pixelCount * (hasAlpha ? 2 : 1) else {
                return nil
            }
            let pixels = IndexedPixels(indices: indices,
                                       width: UInt(pixelWidth),
                                       height: UInt(pixelHeight),
                                       hasAlpha: hasAlpha,
                                       palette: freshIndexedColorPalette())
            indexed = pixels
            bitmap = image(of: pixels)
        } else {
            bitmap = Self.restoredBitmap(from: record, pixelWidth: pixelWidth, pixelHeight: pixelHeight)
        }
        guard let bitmap else {
            return nil
        }
        var image = Image(metadata: .restored(identifier: identifier, imageNumber: imageNumber),
                          image: ReferenceContainer(bitmap),
                          indexed: indexed)
        image.persistentId = persistentId
        if let generation = (record[RestorationKey.generation] as? NSNumber)?.intValue {
            // The pixels, id and number are those of the saved record, so the next save can reuse
            // it instead of serializing the pixels again.
            iTermGenerationRaiseFloorAbove(generation)
            image.encodingGeneration = generation
        }
        return image
    }

    private static func restoredBitmap(from record: [String: Any], pixelWidth: Int, pixelHeight: Int) -> iTermImage? {
        guard let compressed = record[RestorationKey.pixels] as? Data,
              let pixels = Self.decompressed(compressed),
              pixels.count == pixelWidth * pixelHeight * 4,
              let provider = CGDataProvider(data: pixels as CFData) else {
            return nil
        }
        let colorSpace: CGColorSpace
        if let name = record[RestorationKey.colorSpaceName] as? String,
           let space = CGColorSpace(name: name as CFString) {
            colorSpace = space
        } else if let icc = record[RestorationKey.colorSpaceICC] as? Data,
                  let space = CGColorSpace(iccData: icc as CFData) {
            colorSpace = space
        } else {
            colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        }
        guard let cgImage = CGImage(width: pixelWidth,
                                    height: pixelHeight,
                                    bitsPerComponent: 8,
                                    bitsPerPixel: 32,
                                    bytesPerRow: pixelWidth * 4,
                                    space: colorSpace,
                                    bitmapInfo: restoredBitmapInfo,
                                    provider: provider,
                                    decode: nil,
                                    shouldInterpolate: true,
                                    intent: .defaultIntent) else {
            return nil
        }
        // The size in points sets the ratio of points to pixels, so one that is not a positive
        // finite number falls back to the size in pixels.
        func points(_ key: String, _ pixels: Int) -> Double {
            guard let value = (record[key] as? NSNumber)?.doubleValue, value.isFinite, value > 0 else {
                return Double(pixels)
            }
            return value
        }
        let width = points(RestorationKey.width, pixelWidth)
        let height = points(RestorationKey.height, pixelHeight)
        // The size in points can differ from the size in pixels, as for a PNG that declares a
        // resolution other than 72 dpi. Placements are measured in pixels.
        return iTermImage(nativeImage: NSImage(cgImage: cgImage, size: NSSize(width: width, height: height)),
                          pixelSize: NSSize(width: pixelWidth, height: pixelHeight))
    }

    private static func compressed(_ data: Data) -> Data? {
        return try? (data as NSData).compressed(using: .lzfse) as Data
    }

    private static func decompressed(_ data: Data) -> Data? {
        return try? (data as NSData).decompressed(using: .lzfse) as Data
    }

    // MARK: Placements

    private static func restorableDictionary(of placement: Placement, lineOffset: Int64) -> [String: Any] {
        var dict: [String: Any] = [
            RestorationKey.refId: placement.refId,
            RestorationKey.imagePersistentId: placement.image.persistentId,
            RestorationKey.placementId: NSNumber(value: placement.placementId),
            RestorationKey.cursorX: NSNumber(value: placement.cursorAtPut.x),
            RestorationKey.cursorY: NSNumber(value: placement.cursorAtPut.y - lineOffset),
            RestorationKey.offsetX: Double(placement.pixelOffset.x),
            RestorationKey.offsetY: Double(placement.pixelOffset.y),
            RestorationKey.sourceRect: [Double(placement.sourceRect.minX),
                                        Double(placement.sourceRect.minY),
                                        Double(placement.sourceRect.width),
                                        Double(placement.sourceRect.height)],
            RestorationKey.zIndex: NSNumber(value: placement.zIndex),
            RestorationKey.virtual: placement.virtual,
            RestorationKey.rowsClippedAtScreenTop: NSNumber(value: placement.rowsClippedAtScreenTop),
        ]
        switch placement.origin {
        case .absolute(let coord):
            dict[RestorationKey.originX] = NSNumber(value: coord.x)
            dict[RestorationKey.originY] = NSNumber(value: coord.y - lineOffset)
        case .relative(parentRefId: let parentRefId, displacement: let displacement):
            dict[RestorationKey.parentRefId] = parentRefId
            dict[RestorationKey.displacementX] = NSNumber(value: displacement.x)
            dict[RestorationKey.displacementY] = NSNumber(value: displacement.y)
        }
        if let rows = placement.rows {
            dict[RestorationKey.rows] = NSNumber(value: rows)
        }
        if let columns = placement.columns {
            dict[RestorationKey.columns] = NSNumber(value: columns)
        }
        return dict
    }

    private static func restoredPlacement(from dict: [String: Any], image: Image, lineOffset: Int64) -> Placement? {
        func number(_ key: String) -> NSNumber? {
            return dict[key] as? NSNumber
        }
        guard let refId = number(RestorationKey.refId)?.intValue, refId > 0,
              let placementId = number(RestorationKey.placementId)?.uint32Value,
              let cursorX = number(RestorationKey.cursorX)?.int32Value,
              let cursorY = number(RestorationKey.cursorY)?.int64Value,
              let offsetX = number(RestorationKey.offsetX)?.doubleValue,
              let offsetY = number(RestorationKey.offsetY)?.doubleValue,
              let source = dict[RestorationKey.sourceRect] as? [NSNumber], source.count == 4,
              let zIndex = number(RestorationKey.zIndex)?.int32Value,
              let virtual = number(RestorationKey.virtual)?.boolValue else {
            return nil
        }
        let origin: Placement.Origin
        if let x = number(RestorationKey.originX)?.int32Value,
           let y = number(RestorationKey.originY)?.int64Value {
            origin = .absolute(VT100GridAbsCoord(x: x, y: y + lineOffset))
        } else if let parentRefId = number(RestorationKey.parentRefId)?.intValue,
                  let dx = number(RestorationKey.displacementX)?.int32Value,
                  let dy = number(RestorationKey.displacementY)?.int32Value {
            origin = .relative(parentRefId: parentRefId,
                               displacement: Placement.Displacement(x: dx, y: dy))
        } else {
            return nil
        }
        var placement = Placement(image: image,
                                  placementId: placementId,
                                  refId: refId,
                                  origin: origin,
                                  cursorAtPut: VT100GridAbsCoord(x: cursorX, y: cursorY + lineOffset),
                                  pixelOffset: NSPoint(x: offsetX, y: offsetY),
                                  sourceRect: NSRect(x: source[0].doubleValue,
                                                     y: source[1].doubleValue,
                                                     width: source[2].doubleValue,
                                                     height: source[3].doubleValue),
                                  rows: number(RestorationKey.rows)?.uint32Value,
                                  columns: number(RestorationKey.columns)?.uint32Value,
                                  zIndex: zIndex,
                                  virtual: virtual)
        placement.rowsClippedAtScreenTop = number(RestorationKey.rowsClippedAtScreenTop)?.int64Value ?? 0
        return placement
    }
}

// The 256 colors that a kitty graphics image in an indexed color format (f=8 or f=16) is drawn
// with, as kitty's graphics protocol defines them: indices 0 to 247 are the terminal's 256-color
// palette, and 248 to 255 are the default background color, the default foreground color, the
// selection color, the selected text color, the cursor color, the cursor text color, the link
// color and, again, the default foreground color.
@objc(iTermKittyIndexedColorPalette)
class KittyIndexedColorPalette: NSObject {
    // The red, green and blue bytes of each index in `colorSpace`: 768 bytes.
    let rgb: [UInt8]
    let colorSpace: NSColorSpace

    // Every index black.
    static let black = KittyIndexedColorPalette(rgb: [UInt8](repeating: 0, count: 768))

    init(rgb: [UInt8], colorSpace: NSColorSpace = .sRGB) {
        it_assert(rgb.count == 768, "A palette has 256 colors of three bytes each")
        self.rgb = rgb
        self.colorSpace = colorSpace
    }

    // Whether this palette has the same colors as `other`.
    func hasSameColors(as other: KittyIndexedColorPalette) -> Bool {
        return self === other || (rgb == other.rgb && colorSpace == other.colorSpace)
    }

    // The colors of `colorMap` as they are now. They are expressed in the app's default color
    // space (Display P3, or sRGB when the advanced setting asks for it), in which iTerm2 makes
    // the colors it stores, so a pixel of an image draws as text in the same color does, without
    // the clipping a conversion to sRGB would cause. The entries are the color map's own colors,
    // without minimum contrast, dimming or muting, which iTerm2 applies to text and not to
    // images.
    //
    // As kitty does for a special color that a setting takes from the cell it is drawn over,
    // the cursor color is the default foreground and the cursor text color the default
    // background when `smartCursorColor` is set (Smart Cursor Color, which takes both from the
    // cell), and the selected text color is the default background when
    // `selectedTextKeepsItsColor` is set (Use Selected Text Color turned off, so selected text
    // keeps the color of its cell). iTerm2 always draws the selection in its selection color.
    @objc(initWithColorMap:smartCursorColor:selectedTextKeepsItsColor:)
    convenience init(colorMap: iTermColorMapReading, smartCursorColor: Bool, selectedTextKeepsItsColor: Bool) {
        let specialKeys = [kColorMapBackground,
                           kColorMapForeground,
                           kColorMapSelection,
                           selectedTextKeepsItsColor ? kColorMapBackground : kColorMapSelectedText,
                           smartCursorColor ? kColorMapForeground : kColorMapCursor,
                           smartCursorColor ? kColorMapBackground : kColorMapCursorText,
                           kColorMapLink,
                           kColorMapForeground]
        let keys = (0..<Int32(248)).map { kColorMap8bitBase + $0 } + specialKeys
        let colorSpace = NSColorSpace.it_default()
        var rgb = [UInt8]()
        rgb.reserveCapacity(768)
        for key in keys {
            let color = colorMap.fastColor(forKey: key, colorSpace: colorSpace)
            for component in [color.x, color.y, color.z] {
                rgb.append(UInt8((min(1, max(0, component)) * 255).rounded()))
            }
        }
        self.init(rgb: rgb, colorSpace: colorSpace)
    }

    // RGBA pixels, four bytes each with straight alpha, for the first `pixelCount` pixels of
    // `data`: one byte per pixel, an index, or with `hasAlpha` two, an index and an alpha.
    // `data` holds at least that many pixels.
    func rgba(fromIndexed data: Data, pixelCount: Int, hasAlpha: Bool) -> Data {
        let stride = hasAlpha ? 2 : 1
        it_assert(data.count >= pixelCount * stride, "Too little indexed data")
        var result = Data(count: pixelCount * 4)
        rgb.withUnsafeBufferPointer { palette in
            data.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
                result.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) in
                    for pixel in 0..<pixelCount {
                        let index = Int(input[pixel * stride]) * 3
                        output[pixel * 4] = palette[index]
                        output[pixel * 4 + 1] = palette[index + 1]
                        output[pixel * 4 + 2] = palette[index + 2]
                        output[pixel * 4 + 3] = hasAlpha ? input[pixel * stride + 1] : 255
                    }
                }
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
    // Identifies the bitmap in `image`. It is the image's unique id, except for an image in an
    // indexed color format, whose bitmap is made again with a new identifier when the palette
    // changes, and an animated image, whose bitmap is made again with a new identifier each time
    // another frame is shown. A renderer that keeps a texture of the bitmap keys it by this.
    @objc let textureIdentifier: UUID
    // The refId of the placement this draws, which identifies it among the draws.
    @objc let refId: Int
    // Nonzero for a placement positioned relative to a virtual placement, directly or through
    // other relative placements: the refId of that virtual placement. Such a placement is drawn
    // relative to the Unicode placeholder cells that show the virtual placement, which only a
    // renderer knows, so its destinationFrame is relative to the topmost row and leftmost column
    // of those cells, taken separately, and KittyPlaceholderAnchors gives it its place on the
    // screen.
    @objc let anchorRefId: Int
    // Whether this is a virtual placement of the screen not in use, given to the renderers only
    // so that placeholder cells in the scrollback that screen wrote can show it (see
    // KittyPlaceholderDrawIndex). Such a draw is never drawn on its own and never anchors a
    // relative placement, since refIds are unique only within one screen's store.
    @objc fileprivate(set) var fromHiddenScreen = false

    // `cellSize` is in pixels. `anchorRefId` is as for the property.
    fileprivate init?(placement: KittyImageController.Placement,
                      destinationFrame: NSRect,
                      cellSize: NSSize,
                      anchorRefId: Int) {
        guard let image = placement.image.image.value else {
            return nil
        }
        self.refId = placement.refId
        self.anchorRefId = anchorRefId
        self.imageUniqueID = placement.image.uniqueId
        self.textureIdentifier = placement.image.indexed?.renditionId ??
            placement.image.animationSlot.renditionId ??
            placement.image.uniqueId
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
        // The source in pixels, measured from the image's top left. As in kitty's
        // grman_put_cell_image, a virtual placement's placeholders show the whole image whatever
        // its x, y, w and h keys.
        let sourceRect = placement.virtual ? NSRect(origin: .zero, size: pixelSize) : placement.sourceRect
        // sourceFrame is in physical units, measured from the image's bottom left.
        sourceFrame = NSRect(x: sourceRect.origin.x * pxToPhys.width,
                             y: sourceRect.origin.y * pxToPhys.height,
                             width: sourceRect.width * pxToPhys.width,
                             height: sourceRect.height * pxToPhys.height).flipped(in: physicalSize.height)
        self.image = image
        self.index = 0
        self.zIndex = placement.zIndex
        if placement.virtual {
            // As in kitty's grman_put_cell_image, a virtual placement without c or r gets the
            // number of cells the image needs at its own size, rounded up.
            placementSize = VT100GridSize(
                width: Int32(clamping: placement.columns.map(Int64.init) ?? Self.cells(pixelSize.width, cellSize.width)),
                height: Int32(clamping: placement.rows.map(Int64.init) ?? Self.cells(pixelSize.height, cellSize.height)))
        } else {
            placementSize = VT100GridSize(width: Int32(clamping: placement.columns ?? 0),
                                          height: Int32(clamping: placement.rows ?? 0))
        }
    }

    // The number of cells of `cellLength` pixels that `length` pixels need, or 0 when the cell
    // has no size, the length is not finite or the length is not positive.
    static func cells(_ length: CGFloat, _ cellLength: CGFloat) -> Int64 {
        guard cellLength > 0, length.isFinite else {
            return 0
        }
        return Int64(max(0, min(ceil(length / cellLength), CGFloat(UInt32.max))))
    }

    private init(copying other: iTermKittyImageDraw, anchorRefId: Int) {
        refId = other.refId
        self.anchorRefId = anchorRefId
        destinationFrame = other.destinationFrame
        sourceFrame = other.sourceFrame
        image = other.image
        index = other.index
        zIndex = other.zIndex
        virtual = other.virtual
        placementID = other.placementID
        imageID = other.imageID
        placementSize = other.placementSize
        imageUniqueID = other.imageUniqueID
        textureIdentifier = other.textureIdentifier
        fromHiddenScreen = other.fromHiddenScreen
    }

    // A copy that draws only the part of this draw above `maxY`, with the matching part of the
    // source. `maxY` must be inside the destination frame.
    fileprivate func cut(atMaxY maxY: CGFloat) -> iTermKittyImageDraw {
        let copy = iTermKittyImageDraw(copying: self, anchorRefId: anchorRefId)
        let frame = destinationFrame
        let bottomFraction = (frame.maxY - maxY) / frame.height
        copy.destinationFrame = NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: maxY - frame.minY)
        // The source frame is measured from the bottom of the image, so leaving out its bottom
        // part raises its origin.
        copy.sourceFrame = NSRect(x: sourceFrame.minX,
                                  y: sourceFrame.minY + sourceFrame.height * bottomFraction,
                                  width: sourceFrame.width,
                                  height: sourceFrame.height * (1 - bottomFraction))
        return copy
    }

    // A copy of this draw marked as belonging to the screen not shown (see fromHiddenScreen).
    fileprivate func markedAsFromHiddenScreen() -> iTermKittyImageDraw {
        let copy = iTermKittyImageDraw(copying: self, anchorRefId: anchorRefId)
        copy.fromHiddenScreen = true
        return copy
    }

    // A copy of a draw positioned relative to Unicode placeholder cells, moved by `offset` pixels
    // to its place on the screen. The copy is no longer relative to anything.
    func positioned(by offset: NSPoint) -> iTermKittyImageDraw {
        let copy = iTermKittyImageDraw(copying: self, anchorRefId: 0)
        copy.destinationFrame = destinationFrame.offsetBy(dx: offset.x, dy: offset.y)
        return copy
    }
}

extension iTermKittyImageDraw {
    // Where the legacy renderer draws a placement, in the text view's coordinates (points).
    // `frame` is the draw's destination frame, in pixels from the top left of the grid, `scale`
    // the number of pixels per point, `sideMargin` the width in points of the margin left of the
    // first column, and `scrollbackOverflowHeight` the height in points of the lines that have
    // left the scrollback, which the view no longer has.
    @objc(legacyDestinationForFrame:scale:sideMargin:scrollbackOverflowHeight:)
    static func legacyDestination(for frame: NSRect,
                                  scale: CGFloat,
                                  sideMargin: CGFloat,
                                  scrollbackOverflowHeight: CGFloat) -> NSRect {
        // The view's x coordinates start at the window's left edge, and the text of column n
        // starts at the side margin plus n cell widths.
        return NSRect(x: sideMargin + frame.minX / scale,
                      y: frame.minY / scale - scrollbackOverflowHeight,
                      width: frame.width / scale,
                      height: frame.height / scale)
    }
}

// Where the cursor goes after a put moves it, and how the screen scrolls to make room, as
// kitty's screen_handle_graphics_command, scroll_past_image and screen_ensure_bounds do it.
@objc(iTermKittyCursorMove)
class KittyCursorMove: NSObject {
    // kitty adds at most this many blank lines to the scrollback for one image.
    static let maximumLinesIntoScrollback = 10000

    // The cursor's final column and row on the screen.
    @objc let x: Int32
    @objc let y: Int32
    // The number of line feeds to send at the bottom of the scroll region before the cursor is
    // put at (x, y).
    @objc let lineFeeds: Int
    // After the line feeds, the number of rows by which the images alone move up, with no text
    // moving, so that a placement taller than the line feeds allow still ends on the last row.
    @objc let imageOnlyLines: Int

    private init(x: Int32, y: Int32, lineFeeds: Int, imageOnlyLines: Int) {
        self.x = x
        self.y = y
        self.lineFeeds = lineFeeds
        self.imageOnlyLines = imageOnlyLines
    }

    // `cursor` is the position before the put, whose column may be one past the last when a wrap
    // is pending. The cursor moves `dx` columns right and `dy` rows down. A column at or past
    // `width` wraps to the first column of the next row; kitty has no left and right margins,
    // so the screen's width is used whatever margins are set.
    //
    // Rows below `scrollBottom` (the last row of the scroll region) must scroll. As kitty does,
    // at most `height` of them scroll by line feeds, then, when `linesGoToScrollback`, at most
    // `scrollbackCapacity` more (and never more than 10,000) that add lines to the scrollback,
    // and the rest move only the images, unless a scroll region is set
    // (`hasRowScrollRegion`): kitty then moves only images wholly inside the region, and after
    // a screenful of line feeds there are none.
    //
    // Then the row is limited to the screen, or to the scroll region when origin mode is on and
    // the row after moving (before any wrap) was inside the region. That is kitty's behavior:
    // without origin mode the cursor can end below the scroll region.
    @objc(moveFromCursor:dx:dy:width:height:scrollTop:scrollBottom:originMode:linesGoToScrollback:scrollbackCapacity:hasRowScrollRegion:)
    static func move(from cursor: VT100GridCoord,
                     dx: Int,
                     dy: Int,
                     width: Int32,
                     height: Int32,
                     scrollTop: Int32,
                     scrollBottom: Int32,
                     originMode: Bool,
                     linesGoToScrollback: Bool,
                     scrollbackCapacity: Int,
                     hasRowScrollRegion: Bool) -> KittyCursorMove {
        var x = Int(cursor.x).addingReportingOverflow(dx).partialValue
        var y = Int(cursor.y).addingReportingOverflow(dy).partialValue
        let clampsToRegion = originMode && Int(scrollTop) <= y && y <= Int(scrollBottom)
        if x >= Int(width) {
            x = 0
            y += 1
        }
        let rowsToScroll = y > Int(scrollBottom) ? y - Int(scrollBottom) : 0
        let screenful = min(rowsToScroll, max(0, Int(height)))
        let intoScrollback = linesGoToScrollback ? min(rowsToScroll - screenful,
                                                       max(0, scrollbackCapacity),
                                                       maximumLinesIntoScrollback) : 0
        let lineFeeds = screenful + intoScrollback
        // kitty limits the images' move to INT32_MAX / 2 rows.
        let imageOnlyLines = hasRowScrollRegion ? 0 : min(rowsToScroll - lineFeeds, Int(Int32.max / 2))
        let top = clampsToRegion ? Int(scrollTop) : 0
        let bottom = clampsToRegion ? Int(scrollBottom) : Int(height) - 1
        x = min(x, Int(width) - 1)
        y = max(top, min(y, bottom))
        return KittyCursorMove(x: Int32(clamping: x),
                               y: Int32(clamping: y),
                               lineFeeds: lineFeeds,
                               imageOnlyLines: imageOnlyLines)
    }
}

// The layers kitty draws images in, bottom to top, relative to the cells' backgrounds and text.
@objc(iTermKittyImageLayer)
enum KittyImageLayer: Int {
    // Under the cells' non-default background colors, over the default background.
    case belowCellBackgrounds
    // Over the cells' background colors and under the text.
    case underText
    // Over the text.
    case overText
}

@objc(iTermKittyImageLayers)
class KittyImageLayers: NSObject {
    // The layer of an image with the given z-index, with kitty's thresholds (grman_update_layers):
    // below INT32_MIN / 2 under the cells' background colors, then negative values under the
    // text, and 0, the default, or more over the text.
    @objc(layerForZIndex:)
    static func layer(forZIndex zIndex: Int32) -> KittyImageLayer {
        if zIndex < Int32.min / 2 {
            return .belowCellBackgrounds
        }
        if zIndex < 0 {
            return .underText
        }
        return .overText
    }

    // The non-virtual draws in `layer`, in the order given. Virtual placements are drawn in their
    // Unicode placeholders instead. Draws relative to a virtual placement are left out until
    // KittyPlaceholderAnchors has given them their place on the screen.
    @objc(drawsInLayer:fromDraws:)
    static func draws(in layer: KittyImageLayer, from draws: [iTermKittyImageDraw]) -> [iTermKittyImageDraw] {
        return draws.filter { !$0.virtual && $0.anchorRefId == 0 && Self.layer(forZIndex: $0.zIndex) == layer }
    }
}

// The parts a cursor is drawn in, as far as how kitty images layer with them goes.
@objc(iTermKittyCursorPart)
enum KittyCursorPart: Int {
    // A block cursor in a focused window, which kitty draws as its cell's background color.
    // (Underline and bar cursors are drawn under the images over the text and over the
    // placeholder images in both renderers, so no layering decision asks about them.)
    case filledBox
    // The hollow box of an unfocused window, which kitty also draws with the text.
    case hollowBox
    // iTerm2's cursor shadow and its outline around underline and bar cursors. kitty has
    // neither; they go with the cursor they belong to.
    case shadow
    case outline
}

// A part of the cursor drawn after the text by the GPU renderer.
@objc(iTermCursorPartDrawnAfterText)
enum CursorPartDrawnAfterText: Int {
    case none
    case hollowBox
    case horizontalShadow
    case verticalShadow
}

@objc(iTermKittyCursorLayering)
class KittyCursorLayering: NSObject {
    // The lowest layer of kitty images drawn over `part`. Every layer above it is over the part
    // too, and every layer below it is under the part. Both renderers ask this when deciding
    // which images to draw over, or before, each part of the cursor.
    @objc(lowestLayerOverPart:)
    static func lowestLayer(over part: KittyCursorPart) -> KittyImageLayer {
        switch part {
        case .filledBox:
            return .underText
        case .hollowBox, .shadow, .outline:
            return .overText
        }
    }

    // `fill` drawn with source-over at `alpha` over `background`, as one color that can be drawn
    // in their place: red, green, blue and alpha, not premultiplied, in the color space of the
    // inputs. Components above 1, as in an HDR white, are kept. The result's alpha is what
    // source-over gives, so a see-through background stays partly see-through.
    static func sourceOver(fill: [CGFloat], alpha: CGFloat, background: [CGFloat]) -> [CGFloat] {
        let a = max(0, min(1, alpha)) * fill[3]
        let backgroundWeight = max(0, min(1, background[3])) * (1 - a)
        let total = a + backgroundWeight
        guard total > 0 else {
            return [0, 0, 0, 0]
        }
        var result = (0..<3).map { (fill[$0] * a + background[$0] * backgroundWeight) / total }
        result.append(total)
        return result
    }

    // The same for callers in Objective-C: `fill`, `background` and `result` each hold red,
    // green, blue and alpha.
    @objc(sourceOverFill:alpha:background:result:)
    static func sourceOver(fill: UnsafePointer<CGFloat>,
                           alpha: CGFloat,
                           background: UnsafePointer<CGFloat>,
                           result: UnsafeMutablePointer<CGFloat>) {
        let mixed = sourceOver(fill: Array(UnsafeBufferPointer(start: fill, count: 4)),
                               alpha: alpha,
                               background: Array(UnsafeBufferPointer(start: background, count: 4)))
        for i in 0..<4 {
            result[i] = mixed[i]
        }
    }

    // The same for colors. The result is in `fill`'s color space, so a color outside sRGB is not
    // clamped.
    @objc(colorByDrawingColor:withAlpha:overColor:)
    static func color(drawing fill: NSColor, alpha: CGFloat, over background: NSColor) -> NSColor {
        // A color that is not in an RGB space (a gray, or a named catalog color) is mixed in
        // the background's space when that is RGB, or in sRGB.
        let backgroundIsRGB = background.type == .componentBased && background.colorSpace.colorSpaceModel == .rgb
        let fallbackSpace = backgroundIsRGB ? background.colorSpace : NSColorSpace.sRGB
        var fg = fill.usingType(.componentBased) ?? fill
        if fg.type != .componentBased || fg.colorSpace.colorSpaceModel != .rgb {
            fg = fill.usingColorSpace(fallbackSpace) ?? fg
        }
        guard fg.type == .componentBased, fg.numberOfComponents == 4 else {
            DLog("Cannot mix the cursor color \(fill); drawing it unmixed")
            return fill
        }
        let space = fg.colorSpace
        var fgComponents = [CGFloat](repeating: 0, count: 4)
        fg.getComponents(&fgComponents)
        var bgComponents: [CGFloat] = [0, 0, 0, 0]
        if let bg = background.usingColorSpace(space), bg.numberOfComponents == 4 {
            bg.getComponents(&bgComponents)
        }
        let result = sourceOver(fill: fgComponents, alpha: alpha, background: bgComponents)
        return NSColor(colorSpace: space, components: result, count: 4)
    }

    // The color the GPU renderer paints in a cell whose background is `cellBackground`, which
    // has alpha 0 for the default background: the background renderer draws it over
    // `defaultBackground` (iTermBlendColors in iTermBackgroundColor.metal, the same blend as
    // sourceOver at full alpha). A fading block cursor is mixed over this. Each argument holds
    // red, green, blue and alpha in `colorSpace`.
    @objc(fadeBackgroundForCellBackground:defaultBackground:colorSpace:)
    static func fadeBackground(cellBackground: UnsafePointer<CGFloat>,
                               defaultBackground: UnsafePointer<CGFloat>,
                               colorSpace: NSColorSpace) -> NSColor {
        let painted = sourceOver(fill: Array(UnsafeBufferPointer(start: cellBackground, count: 4)),
                                 alpha: 1,
                                 background: Array(UnsafeBufferPointer(start: defaultBackground, count: 4)))
        return NSColor(colorSpace: colorSpace, components: painted, count: 4)
    }

    // Which part of the cursor the GPU renderer draws after the text and the images over the
    // text, and so may have to move before those images: the hollow box of an unfocused window
    // or the shadow of an underline or bar cursor. None for a hidden cursor, the password key,
    // or copy mode.
    @objc(partDrawnAfterTextForCursorType:frameOnly:shadow:visible:password:copyMode:)
    static func partDrawnAfterText(cursorType: ITermCursorType,
                                   frameOnly: Bool,
                                   shadow: Bool,
                                   visible: Bool,
                                   password: Bool,
                                   copyMode: Bool) -> CursorPartDrawnAfterText {
        guard visible, !password, !copyMode else {
            return .none
        }
        switch cursorType {
        case .CURSOR_UNDERLINE:
            return shadow ? .horizontalShadow : .none
        case .CURSOR_VERTICAL:
            return shadow ? .verticalShadow : .none
        case .CURSOR_BOX:
            return frameOnly ? .hollowBox : .none
        case .CURSOR_DEFAULT:
            return .none
        @unknown default:
            return .none
        }
    }

    // The kitty cursor part a part drawn after the text is.
    @objc(kittyCursorPartForPartDrawnAfterText:)
    static func kittyCursorPart(for part: CursorPartDrawnAfterText) -> KittyCursorPart {
        switch part {
        case .none:
            // Nothing is drawn after the text, so callers do not ask. The hollow box's answer is
            // as harmless as any.
            DLog("Asked for the kitty cursor part of a part that is not drawn")
            return .hollowBox
        case .hollowBox:
            return .hollowBox
        case .horizontalShadow, .verticalShadow:
            return .shadow
        }
    }

}

extension iTermKittyImageDraw {
    override var description: String {
        return "<iTermKittyImageDraw: \(it_addressString) dest=\(destinationFrame) source=\(sourceFrame) index=\(index) zIndex=\(zIndex) virtual=\(virtual) placement=\(placementID) image=\(imageID) placementSize=\(placementSize) imageUniqueID=\(imageUniqueID)>"
    }
}

// Absolute line ranges of the scrollback, kept sorted, without overlaps, and moved as lines are
// removed or replaced. While the screen is shown, `openStart` is the screen's top when it was
// shown; the lines from there to the screen's current top form a range that is still growing.
private struct ScrollbackLineRecord {
    private var closed = [Range<Int64>]() {
        didSet {
            generation += 1
        }
    }
    private var openStart: Int64? {
        didSet {
            generation += 1
        }
    }
    // Changes whenever the record changes, so that what is made from it can be reused until then.
    private(set) var generation = 0

    var closedRangeCount: Int {
        return closed.count
    }

    mutating func open(at screenTop: Int64) {
        openStart = screenTop
    }

    mutating func close(at screenTop: Int64) {
        if let openStart, screenTop > openStart {
            add(openStart..<screenTop)
        }
        openStart = nil
    }

    // The ranges, including the one still growing, which ends at `screenTop`, sorted and without
    // overlaps.
    func ranges(screenTop: Int64) -> [Range<Int64>] {
        guard let openStart, screenTop > openStart else {
            return closed
        }
        return Self.normalized(closed + [openStart..<screenTop])
    }

    private mutating func add(_ range: Range<Int64>) {
        closed.append(range)
        normalize()
    }

    private mutating func normalize() {
        closed = Self.normalized(closed)
    }

    private static func normalized(_ ranges: [Range<Int64>]) -> [Range<Int64>] {
        let sorted = ranges.filter { !$0.isEmpty }.sorted { $0.lowerBound < $1.lowerBound }
        var result = [Range<Int64>]()
        for range in sorted {
            if let last = result.last, range.lowerBound <= last.upperBound {
                result[result.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                result.append(range)
            }
        }
        return result
    }

    // The lines from `start` up to but not including `end` were removed and those after them
    // moved up.
    mutating func linesWereRemoved(from start: Int64, to end: Int64) {
        let count = end - start
        closed = closed.flatMap { range -> [Range<Int64>] in
            var parts = [Range<Int64>]()
            if range.lowerBound < start {
                parts.append(range.lowerBound..<min(range.upperBound, start))
            }
            if range.upperBound > end {
                parts.append((max(range.lowerBound, end) - count)..<(range.upperBound - count))
            }
            return parts
        }
        normalize()
        if let openStart {
            self.openStart = openStart >= end ? openStart - count : min(openStart, start)
        }
    }

    // The lines from `start` up to but not including `end` were replaced by `lineCount` lines and
    // those after them moved by the difference. The new lines belong to the record when the first
    // replaced line did, as a fold keeps the first line's text.
    mutating func linesWereReplaced(from start: Int64, to end: Int64, lineCount: Int64) {
        let delta = lineCount - (end - start)
        let firstLineWasRecorded = closed.contains { $0.contains(start) }
        closed = closed.flatMap { range -> [Range<Int64>] in
            var parts = [Range<Int64>]()
            if range.lowerBound < start {
                parts.append(range.lowerBound..<min(range.upperBound, start))
            }
            if range.upperBound > end {
                parts.append((max(range.lowerBound, end) + delta)..<(range.upperBound + delta))
            }
            return parts
        }
        if firstLineWasRecorded {
            closed.append(start..<(start + lineCount))
        }
        normalize()
        if let openStart {
            self.openStart = openStart >= end ? openStart + delta : min(openStart, start)
        }
    }

    // The lines from `line` on were erased.
    mutating func truncate(from line: Int64) {
        closed = closed.compactMap { range in
            range.lowerBound < line ? range.lowerBound..<min(range.upperBound, line) : nil
        }
        if let openStart {
            self.openStart = min(openStart, line)
        }
    }

    // The text was rewrapped and `transform` gives the new absolute line of each old one. It
    // must keep the order of lines.
    mutating func map(_ transform: (Int64) -> Int64) {
        closed = Self.normalized(closed.map { range in
            let lowerBound = transform(range.lowerBound)
            return lowerBound..<max(lowerBound, transform(range.upperBound))
        })
        if let openStart {
            self.openStart = transform(openStart)
        }
    }

    // Lines before `line` left the scrollback.
    mutating func prune(below line: Int64) {
        guard let first = closed.first, first.lowerBound < line else {
            return
        }
        closed = closed.compactMap { range in
            range.upperBound > line ? max(range.lowerBound, line)..<range.upperBound : nil
        }
    }
}

// A set of absolute line numbers: the lines within `limit` that are in `ranges`, or, when
// `inverted`, those within `limit` that are not. `ranges` is sorted and its ranges do not
// overlap.
@objc(iTermKittyLineSet)
final class KittyLineSet: NSObject {
    let ranges: [Range<Int64>]
    let inverted: Bool
    let limit: Range<Int64>

    init(ranges: [Range<Int64>], inverted: Bool, limit: Range<Int64>) {
        self.ranges = ranges
        self.inverted = inverted
        self.limit = limit
    }

    @objc(containsLine:)
    func contains(_ line: Int64) -> Bool {
        guard limit.contains(line) else {
            return false
        }
        // The first range that ends after `line`.
        var low = 0
        var high = ranges.count
        while low < high {
            let middle = (low + high) / 2
            if ranges[middle].upperBound <= line {
                low = middle + 1
            } else {
                high = middle
            }
        }
        let inRanges = low < ranges.count && ranges[low].contains(line)
        return inRanges != inverted
    }
}

private extension KittyAnimation.ControlKeys {
    init(_ command: KittyImageCommand.AnimationControl) {
        self.init(state: command.animationState,
                  frameNumber: command.r,
                  gap: command.z,
                  currentFrameNumber: command.c,
                  loops: command.v)
    }
}
