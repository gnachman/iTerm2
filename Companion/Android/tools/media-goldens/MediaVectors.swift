//
//  MediaVectors.swift
//  media-goldens
//
//  Builds the deterministic golden vectors for the Android `media` module
//  (media-vectors.json): media frames, HEVC/H.264 framing, frame channel
//  classification, touch mapping and the history window, all computed by the
//  real shared Swift sources.
//
//  This file compiles in two places:
//    - ../generate_media_goldens.sh builds it with swiftc, together with the
//      shared sources and main.swift, in a single module.
//    - The ModernTests target, where ModernTests/AndroidMediaGoldenTests.swift
//      regenerates the vectors in memory and fails if the checked-in
//      media-vectors.json is stale. There the shared sources come from
//      iTerm2SharedARC.
//  Everything lives inside MediaGoldenVectors so nothing clashes with other
//  declarations in either module.
//

import CoreGraphics
import Foundation
#if canImport(iTerm2SharedARC)
@testable import iTerm2SharedARC
#endif

enum MediaGoldenVectors {
    struct Failure: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) {
            self.description = description
        }
    }

    static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    /// The JSON encoding used for every golden file, with the trailing newline.
    static func encodeJSON<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(value)
        data.append(0x0A)
        return data
    }

    /// Runs `body`, which must throw an error of type `E`, and returns that error.
    private static func expectError<E: Error>(_ name: String, as type: E.Type,
                                              _ body: () throws -> Void) throws -> E {
        do {
            try body()
        } catch let error as E {
            return error
        } catch {
            throw Failure("\(name): unexpected error \(error)")
        }
        throw Failure("expected \(name) to fail")
    }

    // MARK: - Media frames

    struct MediaFrameVector: Encodable {
        var name: String
        var version: Int
        var flags: Int
        var streamID: UInt32
        var sequence: UInt32
        var ptsMilliseconds: UInt64
        var generationId: UInt32
        var liveTop: Int64
        var payload: String
        var encoded: String
        /// What decoding `encoded` yields (v1 drops generationId and liveTop).
        var decodedGenerationId: UInt32
        var decodedLiveTop: Int64
    }

    struct MediaFrameErrorVector: Encodable {
        var name: String
        var encoded: String
        /// "truncated", "unsupportedVersion" or "payloadLengthMismatch".
        var error: String
        var version: Int?
        var declared: UInt32?
        var actual: Int?
    }

    static func mediaFrameVectors() throws -> [MediaFrameVector] {
        var vectors = [MediaFrameVector]()
        let payloads: [Data] = [Data(), Data([0xDE, 0xAD, 0xBE, 0xEF]), Data((0..<300).map { UInt8($0 & 0xFF) })]
        // Every combination of the three defined flags, plus an undefined bit that must survive.
        let flagValues: [UInt8] = Array(0..<8) + [0x80, 0xFF]
        var index = 0
        for version in [CompanionMediaFrame.version, CompanionMediaFrame.legacyVersion] {
            for rawFlags in flagValues {
                let payload = payloads[index % payloads.count]
                let frame = CompanionMediaFrame(
                    streamID: [0, 1, 0x01020304, UInt32.max][index % 4],
                    sequence: [0x0A0B0C0D, 0, UInt32.max, 7][index % 4],
                    ptsMilliseconds: [0x0102_0304_0506_0708, 0, UInt64.max, 33][index % 4],
                    flags: CompanionMediaFrame.Flags(rawValue: rawFlags),
                    payload: payload,
                    generationId: [0x11223344, 0, UInt32.max, 42][index % 4],
                    liveTop: [0x0506_0708_090A_0B0C, -1, Int64.min, 1_000_000][index % 4])
                index += 1
                let encoded = frame.encoded(version: version)
                let decoded: CompanionMediaFrame
                do {
                    decoded = try CompanionMediaFrame(decoding: encoded)
                } catch {
                    throw Failure("media frame failed to round trip: \(error)")
                }
                vectors.append(MediaFrameVector(
                    name: "v\(version) flags=0x\(String(rawFlags, radix: 16)) payload=\(payload.count)",
                    version: Int(version),
                    flags: Int(rawFlags),
                    streamID: frame.streamID,
                    sequence: frame.sequence,
                    ptsMilliseconds: frame.ptsMilliseconds,
                    generationId: frame.generationId,
                    liveTop: frame.liveTop,
                    payload: hex(payload),
                    encoded: hex(encoded),
                    decodedGenerationId: decoded.generationId,
                    decodedLiveTop: decoded.liveTop))
            }
        }
        return vectors
    }

    static func mediaFrameErrorVectors() throws -> [MediaFrameErrorVector] {
        let good = CompanionMediaFrame(streamID: 0x01020304, sequence: 0x0A0B0C0D,
                                       ptsMilliseconds: 0x0102_0304_0506_0708, flags: .keyframe,
                                       payload: Data([0xDE, 0xAD, 0xBE, 0xEF]))
        let v2 = good.encoded()
        let v1 = good.encoded(version: CompanionMediaFrame.legacyVersion)
        var bogusVersion = v2
        bogusVersion[bogusVersion.startIndex] = 99
        var longer = v2
        longer.append(0x00)
        var longerV1 = v1
        longerV1.append(contentsOf: [0x00, 0x00])
        let cases: [(String, Data)] = [
            ("empty", Data()),
            ("one byte", Data([2])),
            ("short header", Data([1, 0, 0, 0])),
            ("v2 header cut at v1 size", v2.prefix(CompanionMediaFrame.headerSizeV1)),
            ("v1 header minus one", v1.prefix(CompanionMediaFrame.headerSizeV1 - 1)),
            ("unsupported version", bogusVersion),
            ("version zero", Data([0, 0])),
            ("payload longer than declared", longer),
            ("payload shorter than declared", v2.dropLast()),
            ("v1 payload longer than declared", longerV1),
            ("v1 payload shorter than declared", v1.dropLast()),
        ]
        return try cases.map { name, data in
            let error = try expectError(name, as: CompanionMediaFrame.DecodeError.self) {
                _ = try CompanionMediaFrame(decoding: data)
            }
            switch error {
            case .truncated:
                return MediaFrameErrorVector(name: name, encoded: hex(data), error: "truncated")
            case .unsupportedVersion(let version):
                return MediaFrameErrorVector(name: name, encoded: hex(data), error: "unsupportedVersion",
                                             version: Int(version))
            case .payloadLengthMismatch(let declared, let actual):
                return MediaFrameErrorVector(name: name, encoded: hex(data), error: "payloadLengthMismatch",
                                             declared: declared, actual: actual)
            }
        }
    }

    // MARK: - Parameter sets and access units

    struct ParameterSetVector: Encodable {
        var name: String
        var sets: [String]
        var blob: String
    }

    struct AccessUnitVector: Encodable {
        var name: String
        var nalUnits: [String]
        var avcc: String
    }

    struct FramingErrorVector: Encodable {
        var name: String
        var data: String
        var error: String
    }

    static func parameterSetVectors() throws -> [ParameterSetVector] {
        let cases: [(String, [Data])] = [
            ("empty", []),
            ("one set", [Data([0xAB, 0xCD])]),
            ("hevc vps sps pps", [Data([0x40, 0x01, 0x0C]), Data([0x42, 0x01, 0x01, 0x02, 0x03]), Data([0x44, 0x01])]),
            ("h264 sps pps", [Data([0x67, 0x4D, 0x00, 0x1F, 0x95]), Data([0x68, 0xEE, 0x3C, 0x80])]),
            ("empty set inside", [Data([0x40]), Data(), Data([0x44])]),
            ("large set", [Data((0..<300).map { UInt8(($0 * 7) & 0xFF) })]),
        ]
        return try cases.map { name, sets in
            let blob = CompanionHEVCFraming.encodeParameterSets(sets)
            guard (try? CompanionHEVCFraming.decodeParameterSets(blob)) == sets else {
                throw Failure("parameter sets \(name) did not round trip")
            }
            return ParameterSetVector(name: name, sets: sets.map(hex), blob: hex(blob))
        }
    }

    static func parameterSetErrorVectors() throws -> [FramingErrorVector] {
        let cases: [(String, Data)] = [
            ("no count", Data()),
            ("half count", Data([0x00])),
            ("missing length", Data([0x00, 0x01])),
            ("short length", Data([0x00, 0x01, 0x00, 0x00, 0x00])),
            ("short set", Data([0x00, 0x01, 0x00, 0x00, 0x00, 0x04, 0xAB])),
            ("second set missing", Data([0x00, 0x02, 0x00, 0x00, 0x00, 0x01, 0xAB])),
        ]
        return try cases.map { name, data in
            let error = try expectError(name, as: CompanionHEVCFraming.FramingError.self) {
                _ = try CompanionHEVCFraming.decodeParameterSets(data)
            }
            return FramingErrorVector(name: name, data: hex(data), error: "\(error)")
        }
    }

    static func accessUnitVectors() throws -> [AccessUnitVector] {
        let cases: [(String, [Data])] = [
            ("empty", []),
            ("one nal", [Data([0xAA, 0xBB, 0xCC])]),
            ("two nals", [Data([0x26, 0x01, 0xAF, 0x00]), Data([0x02, 0x01])]),
            ("empty nal", [Data([0x26, 0x01]), Data(), Data([0x02])]),
            ("nal with start code lookalike", [Data([0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01])]),
        ]
        return try cases.map { name, nalUnits in
            let avcc = CompanionHEVCFraming.encodeAccessUnit(nalUnits: nalUnits)
            guard (try? CompanionHEVCFraming.decodeAccessUnit(avcc)) == nalUnits else {
                throw Failure("access unit \(name) did not round trip")
            }
            return AccessUnitVector(name: name, nalUnits: nalUnits.map(hex), avcc: hex(avcc))
        }
    }

    static func accessUnitErrorVectors() throws -> [FramingErrorVector] {
        let cases: [(String, Data)] = [
            ("short prefix", Data([0x00, 0x00])),
            ("overrunning length", Data([0x00, 0x00, 0x00, 0x09, 0x01, 0x02])),
            ("trailing partial prefix", Data([0x00, 0x00, 0x00, 0x01, 0xAA, 0x00])),
        ]
        return try cases.map { name, data in
            let error = try expectError(name, as: CompanionHEVCFraming.FramingError.self) {
                _ = try CompanionHEVCFraming.decodeAccessUnit(data)
            }
            return FramingErrorVector(name: name, data: hex(data), error: "\(error)")
        }
    }

    // MARK: - Frame channel

    struct FrameChannelVector: Encodable {
        var name: String
        var frame: String
        /// "media", "control" or "none".
        var kind: String
        /// The media payload or the control bytes; absent for "none".
        var bytes: String?
    }

    struct FrameMediaVector: Encodable {
        var payload: String
        var framed: String
    }

    static func frameChannelVectors() -> [FrameChannelVector] {
        let cases: [(String, Data)] = [
            ("empty", Data()),
            ("marker only", Data([0x01])),
            ("media", CompanionFrameChannel.frameMedia(Data([0xAA, 0xBB]))),
            ("media frame", CompanionFrameChannel.frameMedia(
                CompanionMediaFrame(streamID: 1, sequence: 2, ptsMilliseconds: 3, flags: .keyframe,
                                    payload: Data([0x00, 0x00, 0x00, 0x01, 0x26])).encoded())),
            ("json object", Data(#"{"requestID":1}"#.utf8)),
            ("json array", Data("[1,2]".utf8)),
            ("whitespace", Data(" {}".utf8)),
            ("zero byte", Data([0x00, 0x01])),
            ("two byte", Data([0x02])),
            ("double marker", Data([0x01, 0x01])),
        ]
        return cases.map { name, frame in
            switch CompanionFrameChannel.classify(frame) {
            case .none:
                return FrameChannelVector(name: name, frame: hex(frame), kind: "none")
            case .media(let payload):
                return FrameChannelVector(name: name, frame: hex(frame), kind: "media", bytes: hex(payload))
            case .control(let bytes):
                return FrameChannelVector(name: name, frame: hex(frame), kind: "control", bytes: hex(bytes))
            }
        }
    }

    static func frameMediaVectors() -> [FrameMediaVector] {
        [Data(), Data([0xAA, 0xBB]), Data([0x01])].map {
            FrameMediaVector(payload: hex($0), framed: hex(CompanionFrameChannel.frameMedia($0)))
        }
    }

    // MARK: - Touch mapper

    struct MapperSpec: Encodable {
        struct RowEdges: Encodable {
            var absLine: Int64
            var edges: [Double]
        }
        var imageWidth: Double
        var imageHeight: Double
        var cellWidth: Double
        var cellHeight: Double
        var leftMargin: Double
        var topMargin: Double
        var columns: Int
        var rows: Int
        var liveTop: Int64
        var rowEdges: [RowEdges]

        func make() -> CompanionTouchMapper {
            var mapper = CompanionTouchMapper(
                imageSize: CGSize(width: imageWidth, height: imageHeight),
                cellGeometry: CompanionCellGeometry(cellWidth: cellWidth, cellHeight: cellHeight,
                                                    leftMargin: leftMargin, topMargin: topMargin),
                columns: columns, rows: rows, liveTop: liveTop)
            let table = Dictionary(uniqueKeysWithValues: rowEdges.map { ($0.absLine, $0.edges) })
            mapper.rowEdges = { table[$0] }
            return mapper
        }
    }

    struct SelectionPointVector: Encodable {
        var mapper: Int
        var viewX: Double
        var viewY: Double
        var viewWidth: Double
        var viewHeight: Double
        var absLine: Int64
        var column: Int
    }

    struct ContentRectVector: Encodable {
        var mapper: Int
        var viewWidth: Double
        var viewHeight: Double
        var x: Double
        var y: Double
        var width: Double
        var height: Double
    }

    struct ImagePointVector: Encodable {
        var imageWidth: Double
        var imageHeight: Double
        var viewX: Double
        var viewY: Double
        var viewWidth: Double
        var viewHeight: Double
        var x: Double?
        var y: Double?
        var pixelsPerPoint: Double?
    }

    struct ViewPointVector: Encodable {
        var mapper: Int
        var column: Int
        var absLine: Int64
        var rightEdge: Bool
        var bottomEdge: Bool
        var viewWidth: Double
        var viewHeight: Double
        var x: Double?
        var y: Double?
    }

    struct CellCenterVector: Encodable {
        var mapper: Int
        var column: Int
        var absLine: Int64
        var x: Double
        var y: Double
    }

    struct RowColumnsVector: Encodable {
        struct XOfColumn: Encodable {
            var column: Int
            var x: Double
        }
        struct ColumnAt: Encodable {
            var x: Double
            var column: Int
            var nearestBoundary: Int
        }
        var edges: [Double]?
        var xOfColumn: [XOfColumn]
        var columnAt: [ColumnAt]
    }

    struct TouchVectors: Encodable {
        var mappers: [MapperSpec]
        var selectionPoints: [SelectionPointVector]
        var contentRects: [ContentRectVector]
        var imagePoints: [ImagePointVector]
        var viewPoints: [ViewPointVector]
        var cellCenters: [CellCenterVector]
        var rowColumns: [RowColumnsVector]
    }

    static func touchVectors() -> TouchVectors {
        let layoutEdges: [Double] = [0, 0.6, 1.2, 3, 4]
        let mappers: [MapperSpec] = [
            // 80x25 grid, 10x20 px cells, no margins (the Swift unit tests' mapper).
            MapperSpec(imageWidth: 800, imageHeight: 500, cellWidth: 10, cellHeight: 20,
                       leftMargin: 0, topMargin: 0, columns: 80, rows: 25, liveTop: 0, rowEdges: []),
            MapperSpec(imageWidth: 800, imageHeight: 500, cellWidth: 10, cellHeight: 20,
                       leftMargin: 0, topMargin: 0, columns: 80, rows: 25, liveTop: 1000, rowEdges: []),
            // Fractional cells, margins and a few rows with layouts.
            MapperSpec(imageWidth: 1283, imageHeight: 917, cellWidth: 15.5, cellHeight: 33.25,
                       leftMargin: 7, topMargin: 3.5, columns: 82, rows: 27, liveTop: 123_456,
                       rowEdges: [MapperSpec.RowEdges(absLine: 123_457, edges: layoutEdges),
                                  MapperSpec.RowEdges(absLine: 123_460, edges: [0, 1, 1, 2, 4.5, 5]),
                                  MapperSpec.RowEdges(absLine: 123_461, edges: [0, 2, 1])]),
            MapperSpec(imageWidth: 800, imageHeight: 500, cellWidth: 10, cellHeight: 20,
                       leftMargin: 0, topMargin: 0, columns: 80, rows: 25, liveTop: 100,
                       rowEdges: [MapperSpec.RowEdges(absLine: 101, edges: layoutEdges)]),
            // Degenerate geometry.
            MapperSpec(imageWidth: 0, imageHeight: 0, cellWidth: 0, cellHeight: 0,
                       leftMargin: 0, topMargin: 0, columns: 0, rows: 0, liveTop: 77, rowEdges: []),
            MapperSpec(imageWidth: 800, imageHeight: 500, cellWidth: 10, cellHeight: 0,
                       leftMargin: 0, topMargin: 0, columns: 80, rows: 25, liveTop: 5, rowEdges: []),
        ]
        let viewSizes: [CGSize] = [
            CGSize(width: 800, height: 500), CGSize(width: 1600, height: 500), CGSize(width: 800, height: 900),
            CGSize(width: 400, height: 250), CGSize(width: 393, height: 659.5), CGSize(width: 0, height: 100)
        ]
        let fractions: [Double] = [-0.25, 0.013, 0.37, 0.731, 0.999, 1.5]

        var selectionPoints = [SelectionPointVector]()
        var contentRects = [ContentRectVector]()
        var imagePoints = [ImagePointVector]()
        var viewPoints = [ViewPointVector]()
        var cellCenters = [CellCenterVector]()

        for (index, spec) in mappers.enumerated() {
            let mapper = spec.make()
            for viewSize in viewSizes {
                let rect = mapper.contentRect(viewSize: viewSize)
                contentRects.append(ContentRectVector(mapper: index, viewWidth: viewSize.width,
                                                      viewHeight: viewSize.height, x: rect.origin.x,
                                                      y: rect.origin.y, width: rect.size.width,
                                                      height: rect.size.height))
                for fx in fractions {
                    for fy in fractions {
                        let point = CGPoint(x: fx * viewSize.width, y: fy * viewSize.height)
                        let selection = mapper.selectionPoint(viewPoint: point, viewSize: viewSize)
                        selectionPoints.append(SelectionPointVector(
                            mapper: index, viewX: point.x, viewY: point.y, viewWidth: viewSize.width,
                            viewHeight: viewSize.height, absLine: selection.absLine, column: selection.column))
                    }
                }
                for column in [-1, 0, 2, 3, 100] {
                    for row in [-1, 1, 24] {
                        for (rightEdge, bottomEdge) in [(false, false), (true, true), (true, false)] {
                            let absLine = spec.liveTop + Int64(row)
                            let point = mapper.viewPoint(column: column, absLine: absLine, rightEdge: rightEdge,
                                                         bottomEdge: bottomEdge, viewSize: viewSize)
                            viewPoints.append(ViewPointVector(mapper: index, column: column, absLine: absLine,
                                                              rightEdge: rightEdge, bottomEdge: bottomEdge,
                                                              viewWidth: viewSize.width,
                                                              viewHeight: viewSize.height,
                                                              x: point.map { Double($0.x) }, y: point.map { Double($0.y) }))
                        }
                    }
                }
            }
            for column in [-2, 0, 1, 2, 3, 5, 79, 100] {
                for row in [-1, 0, 1, 4, 24] {
                    let absLine = spec.liveTop + Int64(row)
                    let center = mapper.cellCenterImagePoint(column: column, absLine: absLine)
                    cellCenters.append(CellCenterVector(mapper: index, column: column, absLine: absLine,
                                                        x: center.x, y: center.y))
                }
            }
        }

        let imageSizes: [CGSize] = [CGSize(width: 1000, height: 500), CGSize(width: 800, height: 500),
                                    CGSize(width: 1179, height: 2556), CGSize(width: 0, height: 500)]
        for imageSize in imageSizes {
            for viewSize in viewSizes {
                for (fx, fy) in [(0.0, 0.0), (0.5, 0.375), (0.123, 0.987), (1.2, -0.1)] {
                    let point = CGPoint(x: fx * viewSize.width, y: fy * viewSize.height)
                    let image = CompanionTouchMapper.imagePoint(viewPoint: point, viewSize: viewSize,
                                                                imageSize: imageSize)
                    let pixelsPerPoint = CompanionTouchMapper.imagePixelsPerViewPoint(viewSize: viewSize,
                                                                                      imageSize: imageSize)
                    imagePoints.append(ImagePointVector(imageWidth: imageSize.width, imageHeight: imageSize.height,
                                                        viewX: point.x, viewY: point.y, viewWidth: viewSize.width,
                                                        viewHeight: viewSize.height, x: image.map { Double($0.x) }, y: image.map { Double($0.y) },
                                                        pixelsPerPoint: pixelsPerPoint.map { Double($0) }))
                }
            }
        }

        let edgeCases: [[Double]?] = [
            nil, layoutEdges, [0, 1, 1, 2], [0, 2, 1, 3], [0], [], [-1.5, 0.25, 0.25, 0.25, 3.75],
            [10, 11, 13], [0, 0.5, 1, 1.5, 2, 2.5, 3, 3.5, 4, 4.5, 5],
        ]
        let probeXs: [Double] = [-1_000_001, -2.5, -1, -0.5, -0.0001, 0, 0.25, 0.3, 0.6, 0.7, 0.8, 0.9, 1, 1.0001,
                                 1.2, 1.3, 2.1, 2.4, 2.6, 2.9, 3, 3.5, 3.99, 4, 4.5, 5.2, 10.5, 12, 13, 14.7,
                                 1_000_000.5, 5e9]
        let rowColumns: [RowColumnsVector] = edgeCases.map { edges in
            let columns = CompanionRowColumns(edges: edges)
            return RowColumnsVector(
                edges: edges,
                xOfColumn: (-3...14).map { RowColumnsVector.XOfColumn(column: $0, x: columns.x(ofColumn: $0)) },
                columnAt: probeXs.map {
                    RowColumnsVector.ColumnAt(x: $0, column: columns.column(at: $0),
                                              nearestBoundary: columns.nearestBoundary(to: $0))
                })
        }

        return TouchVectors(mappers: mappers, selectionPoints: selectionPoints, contentRects: contentRects,
                            imagePoints: imagePoints, viewPoints: viewPoints, cellCenters: cellCenters,
                            rowColumns: rowColumns)
    }

    // MARK: - History window

    struct HistoryWindowVector: Encodable {
        struct Line: Encodable {
            var absLine: Int64
            var contains: Bool
            var relative: Int?
        }
        struct Clamp: Encodable {
            var absLine: Int64
            var count: Int
            var resultAbsLine: Int64?
            var resultCount: Int?
        }
        var firstAbsLine: Int64
        var lineCountIn: Int
        var lineCount: Int
        var endAbsLine: Int64
        var lines: [Line]
        var absForRelative: [[Int64]]
        var clamps: [Clamp]
    }

    static func historyWindowVectors() -> [HistoryWindowVector] {
        let windows: [(Int64, Int)] = [(100, 50), (0, 0), (0, 1), (5, -3), (1_000_000_000_000, 10_000)]
        return windows.map { first, count in
            let window = CompanionHistoryWindow(firstAbsLine: first, lineCount: count)
            let probes: [Int64] = [first - 1, first, first + 1, window.endAbsLine - 1, window.endAbsLine,
                                   window.endAbsLine + 1, 0, -5]
            let lines = probes.map {
                HistoryWindowVector.Line(absLine: $0, contains: window.contains(absLine: $0),
                                         relative: window.relativeLine(forAbs: $0))
            }
            let relatives = [0, 1, 10, 49, -1]
            let requests: [(Int64, Int)] = [
                (first + 10, 20), (first - 20, 40), (window.endAbsLine - 10, 30), (first - 100, 50),
                (window.endAbsLine + 50, 50), (first + 10, 0), (first + 10, -5), (first, Int(window.lineCount)),
                (first - 1, 1), (first - 1, 2), (window.endAbsLine - 1, 1), (window.endAbsLine, 1),
            ]
            let clamps = requests.map { absLine, count in
                let result = window.clamped(absLine: absLine, count: count)
                return HistoryWindowVector.Clamp(absLine: absLine, count: count, resultAbsLine: result?.absLine,
                                                 resultCount: result?.count)
            }
            return HistoryWindowVector(firstAbsLine: first, lineCountIn: count, lineCount: window.lineCount,
                                       endAbsLine: window.endAbsLine, lines: lines,
                                       absForRelative: relatives.map { [Int64($0), window.absLine(forRelative: $0)] },
                                       clamps: clamps)
        }
    }

    // MARK: - Deterministic vectors file

    struct MediaVectors: Encodable {
        var generator = "Companion/Android/tools/generate_media_goldens.sh"
        var headerSizeV1 = CompanionMediaFrame.headerSizeV1
        var headerSizeV2 = CompanionMediaFrame.headerSizeV2
        var mediaMarker = Int(CompanionFrameChannel.mediaMarker)
        var nalLengthSize = CompanionHEVCFraming.nalLengthSize
        var mediaFrames: [MediaFrameVector]
        var mediaFrameErrors: [MediaFrameErrorVector]
        var parameterSets: [ParameterSetVector]
        var parameterSetErrors: [FramingErrorVector]
        var accessUnits: [AccessUnitVector]
        var accessUnitErrors: [FramingErrorVector]
        var frameChannel: [FrameChannelVector]
        var frameMedia: [FrameMediaVector]
        var touch: TouchVectors
        var historyWindows: [HistoryWindowVector]
    }

    /// The complete contents of media-vectors.json.
    static func fileContents() throws -> Data {
        try encodeJSON(MediaVectors(mediaFrames: mediaFrameVectors(),
                                    mediaFrameErrors: mediaFrameErrorVectors(),
                                    parameterSets: parameterSetVectors(),
                                    parameterSetErrors: parameterSetErrorVectors(),
                                    accessUnits: accessUnitVectors(),
                                    accessUnitErrors: accessUnitErrorVectors(),
                                    frameChannel: frameChannelVectors(),
                                    frameMedia: frameMediaVectors(),
                                    touch: touchVectors(),
                                    historyWindows: historyWindowVectors()))
    }
}
