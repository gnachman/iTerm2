//
//  FoldMark.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 9/19/24.
//

import Foundation

@objc(iTermFoldMarkReading)
protocol FoldMarkReading: AnyObject, iTermMarkProtocol {
    var savedLines: [ScreenCharArray]? { get }
    var savedITOs: [SavedIntervalTreeObject]? { get }
    var contentString: String { get }
    var imageCodes: Set<Int32> { get }
}

@objc(iTermSavedIntervalTreeObject)
public class SavedIntervalTreeObject: NSObject {
    @objc var object: IntervalTreeObject

    struct ReflowableCoordinate {
        // Number of hard EOLs to skip
        var verticalAdvance: Int32
        // Number of cells after the last hard EOL to walk across to find the coordinate
        var horizontalAdvance: Int32

        private enum Keys: String {
            case v = "v"
            case h = "h"
        }

        init(horizontalAdvance: Int32, verticalAdvance: Int32) {
            self.verticalAdvance = verticalAdvance
            self.horizontalAdvance = horizontalAdvance
        }

        init?(dictionaryValue: [AnyHashable: Any]) {
            guard let v = dictionaryValue[Keys.v.rawValue] as? Int32,
                  let h = dictionaryValue[Keys.h.rawValue] as? Int32 else {
                return nil
            }
            verticalAdvance = v
            horizontalAdvance = h
        }

        var dictionaryValue: [AnyHashable: Any] {
            return [ Keys.v.rawValue: verticalAdvance,
                     Keys.h.rawValue: horizontalAdvance ]
        }

        struct PreprocessedState {
            var hardNewlineCounts: [Int32]
            var cellOffsets: [Int32]
        }

        // Preprocessing step to calculate hard newline counts and cell offsets
        static func preprocess(lines: [ScreenCharArray], width: Int32) -> PreprocessedState {
            var hardNewlineCounts = [Int32]()
            var cellOffsets = [Int32]()

            var hardNewlineCount: Int32 = 0
            var cellCountAfterLastHardNewline: Int32 = 0

            for line in lines {
                hardNewlineCounts.append(hardNewlineCount)
                cellOffsets.append(cellCountAfterLastHardNewline)

                switch line.eol {
                case EOL_HARD:
                    hardNewlineCount += 1
                    cellCountAfterLastHardNewline = 0
                case EOL_SOFT, EOL_DWC:
                    cellCountAfterLastHardNewline += width - (line.eol == EOL_DWC ? 1 : 0)
                default:
                    cellCountAfterLastHardNewline += width
                }
            }

            return PreprocessedState(hardNewlineCounts: hardNewlineCounts, cellOffsets: cellOffsets)
        }

        // Function to convert x, y into reflowable coordinates
        init?(x: Int32, y: Int, preprocessedState: PreprocessedState) {
            guard y >= 0, y < preprocessedState.hardNewlineCounts.count else {
                return nil
            }
            let hardNewlineCount = preprocessedState.hardNewlineCounts[y]
            var cellCountAfterLastHardNewline = preprocessedState.cellOffsets[y]

            cellCountAfterLastHardNewline += x
            horizontalAdvance = cellCountAfterLastHardNewline
            verticalAdvance = hardNewlineCount
        }
    }

    var start: ReflowableCoordinate
    var end: ReflowableCoordinate

    // Consider the following screen lines:
    //   abc+
    //   def+
    //   gh
    //   ijk+  // Interval starts at j
    //   lm
    //   nop+
    //   qrs+
    //   tu    // Interval ends at t (including t)
    // We can represent this as
    //   lineOffset=1          // Interval begins after the hard newline after `h`
    //   cellOffset=1          // Interval begins one cell after `i`
    //   verticalAdvance=1     // Interval ends on the line after `m`
    //   horizontalAdvance=7   // Include 7 chars at the line starting with n: nopqrst

    private enum Keys: String {
        case object = "object"
        case start = "start"
        case end = "end"
    }

    init(_ source: SavedIntervalTreeObject) {
        start = source.start
        end = source.end
        object = source.object
    }

    init?(dictionaryValue: [AnyHashable : Any]) {
        guard let itoDict = dictionaryValue[Keys.object.rawValue] as? [AnyHashable: Any],
              let object = iTermMark.intervalTreeObjectWithDictionary(withTypeInformation: itoDict) else {
            return nil
        }
        self.object = object
        guard let startDict = dictionaryValue[Keys.start.rawValue] as? [AnyHashable: Any],
              let start = ReflowableCoordinate(dictionaryValue: startDict),
              let endDict = dictionaryValue[Keys.end.rawValue] as? [AnyHashable: Any],
              let end = ReflowableCoordinate(dictionaryValue: endDict) else {
            return nil
        }
        self.start = start
        self.end = end
    }

    var dictionaryValue: [String: Any] {
        return [Keys.object.rawValue: object.dictionaryValueWithTypeInformation(),
                Keys.start.rawValue: start.dictionaryValue,
                Keys.end.rawValue: end.dictionaryValue]
    }

    @objc
    static func from(objects: [IntervalTreeObject],
                     startLine: Int64,
                     screenCharArrays: [ScreenCharArray],
                     width: Int32) -> [SavedIntervalTreeObject] {
        let ps = ReflowableCoordinate.preprocess(lines: screenCharArrays, width: width)
        return objects.compactMap {
            SavedIntervalTreeObject(intervalTreeObject: $0,
                                    line: startLine,
                                    screenCharArrays: screenCharArrays,
                                    width: width,
                                    preprocessedState: ps)
        }
    }

    init?(intervalTreeObject: IntervalTreeObject,
          line: Int64,
          screenCharArrays: [ScreenCharArray],
          width: Int32,
          preprocessedState: ReflowableCoordinate.PreprocessedState) {
        guard let interval = intervalTreeObject.entry?.interval else {
            return nil
        }
        self.object = intervalTreeObject

        let absCoordRange = interval.absCoordRange(forWidth: width)
        let startY = Int(absCoordRange.start.y - line)
        let endY = Int(absCoordRange.end.y - line)
        // absCoordRangeForWidth: normalizes x == width to (0, y+1). When an
        // ITO sits at the sentinel column on the boundary of the range this
        // can push a y index past the end of screenCharArrays. Skip it.
        guard let startRC = ReflowableCoordinate(x: absCoordRange.start.x,
                                                  y: startY,
                                                  preprocessedState: preprocessedState),
              let endRC = ReflowableCoordinate(x: absCoordRange.end.x,
                                               y: endY,
                                               preprocessedState: preprocessedState) else {
            return nil
        }
        start = startRC
        end = endRC
    }
}

/// Converts saved objects' reflowable coordinates to absolute coordinates on restored lines that
/// begin at `baseLine`. Use one placer for all the objects restored onto the same lines. It reads
/// the EOLs of the restored rows in growing batches, only as far as the objects need, and keeps a
/// running count of their cells, so placing each object is a binary search.
@objc(iTermSavedIntervalTreeObjectPlacer)
final class SavedIntervalTreeObjectPlacer: NSObject {
    private let dataSource: iTermTextDataSource
    private let baseLine: Int64
    // One past the last absolute line the data source holds.
    private let endAbsLine: Int64
    // The number of cells in a row, less one when it ends with a split double-width character.
    private let width: Int64
    // cellsBefore[k] is the number of cells in the first k rows read.
    private var cellsBefore: [Int64] = [0]
    // rawLineStarts[i] is the row, counted from baseLine, on which the text after i hard EOLs
    // begins, for the rows read.
    private var rawLineStarts: [Int] = [0]
    private var batchSize = 256
    private static let maxBatchSize = 65536

    @objc init(baseLine: Int64, dataSource: iTermTextDataSource) {
        self.dataSource = dataSource
        self.baseLine = baseLine
        endAbsLine = dataSource.totalScrollbackOverflow() + Int64(dataSource.numberOfLines())
        width = Int64(max(1, dataSource.width()))
    }

    @objc(absCoordRangeForSavedObject:)
    func absCoordRange(for saved: SavedIntervalTreeObject) -> VT100GridAbsCoordRange {
        return VT100GridAbsCoordRange(start: absCoord(saved.start, open: false),
                                      end: absCoord(saved.end, open: true))
    }

    private var rowsRead: Int {
        return cellsBefore.count - 1
    }

    // Reads the EOLs of the next batch of rows. Returns false when there are none left.
    private func readMoreRows() -> Bool {
        let first = baseLine + Int64(rowsRead)
        guard first < endAbsLine else {
            return false
        }
        let count = Int(min(Int64(batchSize), endAbsLine - first))
        batchSize = min(batchSize * 2, Self.maxBatchSize)
        let before = rowsRead
        forEachEOL(from: first, count: count) { eol in
            cellsBefore.append(cellsBefore[cellsBefore.count - 1] + (eol == EOL_DWC ? width - 1 : width))
            if eol == EOL_HARD {
                rawLineStarts.append(rowsRead)
            }
        }
        return rowsRead > before
    }

    private func forEachEOL(from absY: Int64, count: Int, _ body: (Int32) -> Void) {
        let overflow = dataSource.totalScrollbackOverflow()
        // Lines that have scrolled away can't be read. Each counts as a one-row line.
        let goneCount = Int(max(0, min(Int64(count), overflow - absY)))
        for _ in 0..<goneCount {
            body(EOL_HARD)
        }
        guard count > goneCount else {
            return
        }
        let range = NSRange(location: Int(absY - overflow) + goneCount, length: count - goneCount)
        if let enumerate = dataSource.enumerateEOLsOfLines(in:block:) {
            enumerate(range, body)
            return
        }
        for y in range.lowerBound..<range.upperBound {
            let line = Int32(y)
            let sca = dataSource.screenCharArrayIgnoringLineAttribute?(forLine: line) ??
                dataSource.screenCharArray(forLine: line)
            body(sca.eol)
        }
    }

    // The row, counted from baseLine, on which the text after `verticalAdvance` hard EOLs begins.
    private func row(forVerticalAdvance verticalAdvance: Int32) -> Int64 {
        let index = Int(max(0, verticalAdvance))
        while rawLineStarts.count <= index && readMoreRows() {
        }
        if index < rawLineStarts.count {
            return Int64(rawLineStarts[index])
        }
        // Past the last line every raw line is one row, so there's nothing to read or remember.
        // This keeps a damaged saved coordinate from costing time or memory. The last raw line
        // known either begins after the last row, and so is one row long, or runs to the last row.
        let lastStart = rawLineStarts[rawLineStarts.count - 1]
        let nextStart = lastStart == rowsRead ? rowsRead + 1 : rowsRead
        return Int64(nextStart) + Int64(index - rawLineStarts.count)
    }

    // Takes whole rows off `horizontalAdvance`, from the row on which the raw line begins, while
    // it is at least a row long. For the half-open end of an interval, a remainder of exactly one
    // row stays on that row so the end can extend past its last cell.
    private func absCoord(_ rc: SavedIntervalTreeObject.ReflowableCoordinate,
                          open: Bool) -> VT100GridAbsCoord {
        let start = row(forVerticalAdvance: rc.verticalAdvance)
        let target = Int64(rc.horizontalAdvance)
        guard start <= Int64(rowsRead) else {
            return coordPastLastLine(row: start, remaining: target, open: open)
        }
        let s = Int(start)
        let cellsAtStart = cellsBefore[s]
        // Row k ends at cellsBefore[k + 1]. The coordinate is on the first row from `s` that ends
        // past the target or, for an open end, at it.
        let endsBeforeTarget = { (end: Int64) in
            let cells = end - cellsAtStart
            return open ? cells < target : cells <= target
        }
        while endsBeforeTarget(cellsBefore[cellsBefore.count - 1]) && readMoreRows() {
        }
        let r = cellsBefore[(s + 1)...].binarySearch(predicate: endsBeforeTarget) - 1
        if r < rowsRead {
            return VT100GridAbsCoord(x: Int32(target - (cellsBefore[r] - cellsAtStart)),
                                     y: baseLine + Int64(r))
        }
        return coordPastLastLine(row: Int64(rowsRead),
                                 remaining: target - (cellsBefore[rowsRead] - cellsAtStart),
                                 open: open)
    }

    // Past the last line every row holds `width` cells, so there's nothing to read or remember.
    // This keeps a damaged saved coordinate from costing time or memory.
    private func coordPastLastLine(row: Int64, remaining: Int64, open: Bool) -> VT100GridAbsCoord {
        let extraRows = max(0, open ? (remaining - 1) / width : remaining / width)
        return VT100GridAbsCoord(x: Int32(remaining - extraRows * width),
                                 y: baseLine + row + extraRows)
    }
}

// MARK: - FoldMarkContent

private let kFoldMarkSavedLinesKey = "saved lines"
private let kFoldMarkSavedITOsKey = "saved ITOs"

/// Protocol for fold mark content providers.
private protocol FoldMarkContentProtocol: AnyObject {
    var savedLines: [ScreenCharArray]? { get }
    var savedITOs: [SavedIntervalTreeObject]? { get }
    func largeDictionaryValue() -> [AnyHashable: Any]?
}

/// Holds fold mark content (savedLines and savedITOs). Immutable and shared between
/// progenitor and doppelganger FoldMarks.
private final class FoldMarkContent: FoldMarkContentProtocol {
    let savedLines: [ScreenCharArray]?
    let savedITOs: [SavedIntervalTreeObject]?

    init(savedLines: [ScreenCharArray]?, savedITOs: [SavedIntervalTreeObject]?) {
        self.savedLines = savedLines
        self.savedITOs = savedITOs
    }

    init(dictionary: [AnyHashable: Any]) {
        savedLines = (dictionary[kFoldMarkSavedLinesKey] as? [[AnyHashable: Any]])?.compactMap {
            ScreenCharArray(dictionary: $0)
        }
        savedITOs = (dictionary[kFoldMarkSavedITOsKey] as? [[AnyHashable: Any]])?.compactMap {
            SavedIntervalTreeObject(dictionaryValue: $0)
        }
    }

    func largeDictionaryValue() -> [AnyHashable: Any]? {
        var result: [AnyHashable: Any] = [:]
        if let lines = savedLines?.map({ $0.dictionaryValue }) {
            result[kFoldMarkSavedLinesKey] = lines
        }
        if let itos = savedITOs?.map({ $0.dictionaryValue }) {
            result[kFoldMarkSavedITOsKey] = itos
        }
        return result.isEmpty ? nil : result
    }
}

// MARK: - LazyFoldMarkContent

/// Defers loading until first access, using a provider to fetch data on demand.
/// Once loaded, content is immutable. Can be shared between progenitor and doppelganger.
private final class LazyFoldMarkContent: FoldMarkContentProtocol {
    private enum State {
        /// Content dictionary is available inline, just needs parsing.
        case inlineContent([AnyHashable: Any])
        /// Content must be fetched from database via provider.
        case deferred(provider: iTermLargeContentProvider, metadata: [AnyHashable: Any])
        /// Content has been loaded and parsed.
        case loaded(savedLines: [ScreenCharArray]?, savedITOs: [SavedIntervalTreeObject]?)
    }

    private var state: MutableAtomicObject<State>

    var savedLines: [ScreenCharArray]? {
        return load().savedLines
    }

    var savedITOs: [SavedIntervalTreeObject]? {
        return load().savedITOs
    }

    init(inlineContent: [AnyHashable: Any]?,
         provider: iTermLargeContentProvider?,
         metadata: [AnyHashable: Any]?) {
        if let inlineContent {
            self.state = .init(.inlineContent(inlineContent))
        } else if let provider, let metadata {
            self.state = .init(.deferred(provider: provider, metadata: metadata))
        } else {
            self.state = .init(.loaded(savedLines: nil, savedITOs: nil))
        }
    }

    func largeDictionaryValue() -> [AnyHashable: Any]? {
        let (lines, itos) = load()
        var result: [AnyHashable: Any] = [:]
        if let lines = lines?.map({ $0.dictionaryValue }) {
            result[kFoldMarkSavedLinesKey] = lines
        }
        if let itos = itos?.map({ $0.dictionaryValue }) {
            result[kFoldMarkSavedITOsKey] = itos
        }
        return result.isEmpty ? nil : result
    }

    private func load() -> (savedLines: [ScreenCharArray]?, savedITOs: [SavedIntervalTreeObject]?) {
        return state.mutableAccess { state in
            switch state {
            case .loaded(let savedLines, let savedITOs):
                return (savedLines, savedITOs)
            case .inlineContent(let content):
                let (lines, itos) = parse(content)
                state = .loaded(savedLines: lines, savedITOs: itos)
                return (lines, itos)
            case .deferred(let provider, let metadata):
                guard let content = provider.loadLargeContent(withMetadata: metadata) else {
                    state = .loaded(savedLines: nil, savedITOs: nil)
                    return (nil, nil)
                }
                let (lines, itos) = parse(content)
                state = .loaded(savedLines: lines, savedITOs: itos)
                return (lines, itos)
            }
        }
    }

    private func parse(_ content: [AnyHashable: Any]) -> (savedLines: [ScreenCharArray]?, savedITOs: [SavedIntervalTreeObject]?) {
        let savedLines = (content[kFoldMarkSavedLinesKey] as? [[AnyHashable: Any]])?.compactMap {
            ScreenCharArray(dictionary: $0)
        }
        let savedITOs = (content[kFoldMarkSavedITOsKey] as? [[AnyHashable: Any]])?.compactMap {
            SavedIntervalTreeObject(dictionaryValue: $0)
        }
        return (savedLines, savedITOs)
    }
}

// MARK: - FoldMark

@objc(iTermFoldMark)
class FoldMark: iTermMark, FoldMarkReading, iTermLargeContentObject, iTermWidthSavingMark {
    // The kitty image placements of the folded lines, put back when they are unfolded. Kept in
    // memory only: not saved and not copied to a doppelganger.
    @objc var kittySavedPlacements: [NSObject]?

    /// Content is shared between progenitor and doppelganger. It's immutable once created.
    private let content: FoldMarkContentProtocol
    private let promptLength: Int
    let imageCodes: Set<Int32>
    /// The screen width at the time the fold was created. Needed to convert
    /// coordinates within the fold when unfolding at a different width.
    /// Falls back to inferring from the longest saved line when not explicitly set
    /// (legacy data or lazy-loaded content that predates this field).
    private var _savedWidth: Int32
    var savedWidth: Int32 {
        if _savedWidth > 0 {
            return _savedWidth
        }
        let inferred = Self.inferWidth(from: savedLines)
        if inferred > 0 {
            _savedWidth = inferred
        }
        return inferred
    }

    /// Indicates this FoldMark is a doppelganger (mutation thread copy).
    /// When true, savedITOs returns doppelganger versions of the ITOs.
    private var _isDoppelganger = false

    /// Cached doppelganger ITOs, created lazily on first access when _isDoppelganger is true.
    private var _doppelgangerITOs: [SavedIntervalTreeObject]?

    /// Generation number for delta encoding. Returns 0 because savedLines is immutable,
    /// so the content never changes and should only be encoded once.
    @objc var generation: Int { 0 }

    private static let promptLengthKey = "prompt length"
    private static let imageCodesKey = "image codes"
    private static let savedWidthKey = "saved width"

    /// Infer the width from saved lines for legacy data that lacks an explicit savedWidth.
    /// The longest saved line gives the width.
    private static func inferWidth(from savedLines: [ScreenCharArray]?) -> Int32 {
        guard let savedLines, !savedLines.isEmpty else { return 0 }
        return Int32(savedLines.lazy.map { Int($0.length) }.max() ?? 0)
    }

    var savedLines: [ScreenCharArray]? { content.savedLines }

    var savedITOs: [SavedIntervalTreeObject]? {
        if _isDoppelganger {
            // Lazily create doppelganger ITOs on first access
            if _doppelgangerITOs == nil, let itos = content.savedITOs {
                _doppelgangerITOs = itos.map { ito in
                    let copy = SavedIntervalTreeObject(ito)
                    copy.object = ito.object.doppelganger()
                    return copy
                }
            }
            return _doppelgangerITOs
        }
        return content.savedITOs
    }

    // MARK: - iTermLargeContentObject

    @objc func smallDictionaryValue() -> [AnyHashable: Any] {
        var result: [AnyHashable: Any] = super.dictionaryValue()
        result[Self.promptLengthKey] = promptLength
        result[Self.imageCodesKey] = Array(imageCodes)
        result[Self.savedWidthKey] = NSNumber(value: savedWidth)
        return result
    }

    @objc func largeDictionaryValue() -> [AnyHashable: Any]? {
        return content.largeDictionaryValue()
    }

    // Lazy loading path. savedWidth may be absent in old data; it will be
    // inferred from the saved lines when they're loaded (returns 0 until then).
    @objc required init?(smallDictionary: [AnyHashable: Any],
                         largeContent: [AnyHashable: Any]?,
                         provider: iTermLargeContentProvider?,
                         metadata: [AnyHashable: Any]?) {
        self.promptLength = (smallDictionary[Self.promptLengthKey] as? Int) ?? 0
        self.imageCodes = Set((smallDictionary[Self.imageCodesKey] as? [Int32]) ?? [])
        self._savedWidth = (smallDictionary[Self.savedWidthKey] as? NSNumber)?.int32Value ?? 0
        self.content = LazyFoldMarkContent(inlineContent: largeContent,
                                           provider: provider,
                                           metadata: metadata)
        super.init(dictionary: smallDictionary)
    }

    // MARK: - Standard Initializers

    @objc(initWithLines:savedITOs:promptLength:imageCodes:width:)
    init(savedLines: [ScreenCharArray]?,
         savedITOs: [SavedIntervalTreeObject],
         promptLength: Int,
         imageCodes: Set<Int32>,
         width: Int32) {
        self.content = FoldMarkContent(savedLines: savedLines, savedITOs: savedITOs)
        self.promptLength = promptLength
        self.imageCodes = imageCodes
        self._savedWidth = width
        super.init()
    }

    /// Copy initializer - shares content with source (no loading triggered).
    init(_ source: FoldMark) {
        self.content = source.content
        self.promptLength = source.promptLength
        self.imageCodes = source.imageCodes
        self._savedWidth = source._savedWidth
        super.init()
        self.copyGuid(from: source)
    }

    // Non-graph path (archived sessions)
    required init?(dictionary dict: [AnyHashable : Any]) {
        let content = FoldMarkContent(dictionary: dict)
        self.content = content
        self.promptLength = (dict[Self.promptLengthKey] as? Int) ?? 0
        self.imageCodes = Set((dict[Self.imageCodesKey] as? [Int32]) ?? [])
        self._savedWidth = (dict[Self.savedWidthKey] as? NSNumber)?.int32Value ?? 0
        super.init(dictionary: dict)
    }

    override func dictionaryValue() -> [AnyHashable : Any] {
        var result: [AnyHashable: Any] = super.dictionaryValue()
        if let largeDict = content.largeDictionaryValue() {
            for (key, value) in largeDict {
                result[key] = value
            }
        }
        result[Self.promptLengthKey] = promptLength
        result[Self.imageCodesKey] = Array(imageCodes)
        result[Self.savedWidthKey] = NSNumber(value: savedWidth)
        return result
    }

    var contentString: String {
        (savedLines ?? []).dropFirst(promptLength).map {
            $0.stringValueIncludingNewline
        }.joined(separator: "")
    }

    @objc(foldedContentUsesImageWithCode:)
    func foldedContentUsesImage(code: Int32) -> Bool {
        return imageCodes.contains(code)
    }

    // Call after restoring state to ensure images that are in the fold (and
    // will therefore not have marks) do not get garbage collected.
    @objc(recursivelyClearProvisionalFlagForSavedImageMarks)
    func recursivelyClearProvisionalFlagForSavedImageMarks() {
        for code in imageCodes {
            ScreenCharClearProvisionalFlagForImageWithCode(code)
        }
    }

    // The default implementation serializes and deserializes. That causes
    // duplicate image marks to be created. That is a problem because the
    // lifecycle of the progenitor image mark is used to determine when to
    // release images. If we do not keep a strong reference to the image mark,
    // the image will be released even though we have a copy of the image mark.
    // So instead, we use cloning functionality that preserves references to
    // marks.
    override func copy(with zone: NSZone? = nil) -> Any {
        return FoldMark(self)
    }

    // Mark this as a doppelganger. When savedITOs is accessed, doppelganger
    // versions of the ITOs will be created lazily.
    override func becomeDoppelganger(withProgenitor progenitor: iTermMark) {
        super.becomeDoppelganger(withProgenitor: progenitor)
        _isDoppelganger = true
    }
}
