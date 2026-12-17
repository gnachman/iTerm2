//
//  main.swift
//  media-goldens
//
//  Writes the golden fixtures for the Android `media` module. Compiled by
//  ../generate_media_goldens.sh together with the real shared Swift sources
//  (CompanionFrameChannel, CompanionMediaFrame, CompanionHEVCFraming,
//  CompanionTouchMapper, CompanionHistoryWindow, the Mac's CompanionVideoEncoder
//  and CompanionPixelBufferPool), so the fixtures always describe what the Swift
//  code actually does.
//
//  The deterministic vectors are built in MediaVectors.swift.
//
//  Usage: media-goldens <output directory> <scratch directory>
//
//  Outputs:
//    <output>/media-vectors.json    deterministic vectors (frames, framing,
//                                   channel classification, touch mapping,
//                                   history window).
//    <output>/encoded-samples.json  real VideoToolbox output for HEVC (through the
//                                   Mac's own CompanionVideoEncoder) and H.264 (same
//                                   settings, H.264 codec), with the expected
//                                   MediaCodec csd buffers and Annex-B access units.
//    <scratch>/<codec>.annexb       raw Annex-B elementary streams, so the script
//                                   can check them with ffprobe.
//

import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

// MARK: - Helpers

func hex(_ data: Data) -> String {
    MediaGoldenVectors.hex(data)
}

func die(_ message: String) -> Never {
    FileHandle.standardError.write(Data("media-goldens: \(message)\n".utf8))
    exit(1)
}

func writeJSON<T: Encodable>(_ value: T, to url: URL) {
    do {
        try MediaGoldenVectors.encodeJSON(value).write(to: url)
    } catch {
        die("cannot write \(url.path): \(error)")
    }
}

guard CommandLine.arguments.count == 3 else {
    die("usage: media-goldens <output directory> <scratch directory>")
}
let outputDirectory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let scratchDirectory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)

// MARK: - Deterministic vectors

// Built by MediaVectors.swift, which ModernTests also compiles to catch a stale
// media-vectors.json.
do {
    try MediaGoldenVectors.fileContents()
        .write(to: outputDirectory.appendingPathComponent("media-vectors.json"))
} catch {
    die("cannot write media-vectors.json: \(error)")
}

// MARK: - Real encoded samples

/// Synthetic terminal-ish frames: a dark background, rows of "text" blocks, and a
/// cursor block that moves between frames so the second frame is a real P-frame.
func syntheticImage(width: Int, height: Int, frameIndex: Int) -> CGImage {
    let bytesPerRow = width * 4
    var bytes = [UInt8](repeating: 0, count: bytesPerRow * height)
    for y in 0..<height {
        for x in 0..<width {
            let offset = y * bytesPerRow + x * 4
            let row = y / 16
            let column = x / 8
            let ink = (row * 31 + column * 17 + (row % 3)) % 5 < 3 && (y % 16) > 2 && (x % 8) > 1
            let cursor = row == 3 && column == 10 + frameIndex * 3
            var value: UInt8 = ink ? 0xD0 : 0x18
            if cursor { value = 0xF0 }
            bytes[offset] = value
            bytes[offset + 1] = ink ? UInt8((column * 9) & 0xFF) : value
            bytes[offset + 2] = value
            bytes[offset + 3] = 0xFF
        }
    }
    guard let provider = CGDataProvider(data: Data(bytes) as CFData),
          let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                              bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                              provider: provider, decode: nil, shouldInterpolate: false,
                              intent: .defaultIntent) else {
        die("cannot make synthetic image")
    }
    return image
}

/// A frame from either encoder, in the shape of CompanionVideoEncoder.EncodedFrame.
struct CapturedFrame {
    var accessUnit: Data
    var isKeyframe: Bool
    var parameterSets: [Data]?
    var ptsMilliseconds: UInt64
}

let frameTimes: [UInt64] = [0, 33]

/// HEVC through the Mac's real encoder class.
func encodeHEVC(width: Int, height: Int) -> [CapturedFrame] {
    let lock = NSLock()
    var frames = [CapturedFrame]()
    let encoder: CompanionVideoEncoder
    do {
        encoder = try CompanionVideoEncoder(width: width, height: height) { frame in
            lock.lock()
            frames.append(CapturedFrame(accessUnit: frame.accessUnit, isKeyframe: frame.isKeyframe,
                                        parameterSets: frame.parameterSets,
                                        ptsMilliseconds: frame.ptsMilliseconds))
            lock.unlock()
        }
    } catch {
        die("HEVC encoder unavailable: \(error)")
    }
    let pool = CompanionPixelBufferPool(width: width, height: height)
    for (index, pts) in frameTimes.enumerated() {
        do {
            let buffer = try pool.pixelBuffer(from: syntheticImage(width: width, height: height, frameIndex: index))
            encoder.encode(buffer, ptsMilliseconds: pts, forceKeyframe: index == 0)
        } catch {
            die("pixel buffer: \(error)")
        }
    }
    encoder.finish()
    lock.lock(); defer { lock.unlock() }
    return frames
}

/// H.264 with the same session settings CompanionVideoEncoder uses for HEVC. The Mac
/// host only produces HEVC today (CompanionHostBridge rejects a phone without
/// .hevc), so this mirrors that encoder with the codec and profile swapped.
func encodeH264(width: Int, height: Int) -> [CapturedFrame] {
    var created: VTCompressionSession?
    let status = VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height),
                                            codecType: kCMVideoCodecType_H264, encoderSpecification: nil,
                                            imageBufferAttributes: nil, compressedDataAllocator: nil,
                                            outputCallback: nil, refcon: nil,
                                            compressionSessionOut: &created)
    guard status == noErr, let session = created else {
        die("H.264 encoder unavailable: \(status)")
    }
    let averageBitRate = 1_000_000
    VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
    VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
    VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ProfileLevel,
                         value: kVTProfileLevel_H264_Main_AutoLevel)
    VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: Int.max as CFNumber)
    VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: averageBitRate as CFNumber)
    VTSessionSetProperty(session, key: kVTCompressionPropertyKey_DataRateLimits,
                         value: [averageBitRate * 2, 1] as CFArray)
    VTCompressionSessionPrepareToEncodeFrames(session)

    let lock = NSLock()
    var frames = [CapturedFrame]()
    let pool = CompanionPixelBufferPool(width: width, height: height)
    for (index, pts) in frameTimes.enumerated() {
        let buffer: CVPixelBuffer
        do {
            buffer = try pool.pixelBuffer(from: syntheticImage(width: width, height: height, frameIndex: index))
        } catch {
            die("pixel buffer: \(error)")
        }
        let properties: CFDictionary? = index == 0
            ? [kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue] as CFDictionary : nil
        VTCompressionSessionEncodeFrame(session, imageBuffer: buffer,
                                        presentationTimeStamp: CMTime(value: CMTimeValue(pts), timescale: 1000),
                                        duration: .invalid, frameProperties: properties,
                                        infoFlagsOut: nil) { status, _, sampleBuffer in
            guard status == noErr, let sampleBuffer, let block = CMSampleBufferGetDataBuffer(sampleBuffer) else {
                return
            }
            let length = CMBlockBufferGetDataLength(block)
            var bytes = [UInt8](repeating: 0, count: length)
            guard CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length,
                                             destination: &bytes) == kCMBlockBufferNoErr else {
                return
            }
            var isKeyframe = true
            if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[CFString: Any]], let first = attachments.first {
                isKeyframe = !((first[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false)
            }
            var parameterSets: [Data]?
            if isKeyframe, let format = CMSampleBufferGetFormatDescription(sampleBuffer) {
                var count = 0
                var headerLength: Int32 = 0
                CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                    format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil,
                    parameterSetCountOut: &count, nalUnitHeaderLengthOut: &headerLength)
                if headerLength != Int32(CompanionHEVCFraming.nalLengthSize) {
                    die("unexpected H.264 NAL length size \(headerLength)")
                }
                var sets = [Data]()
                for i in 0..<count {
                    var pointer: UnsafePointer<UInt8>?
                    var size = 0
                    if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                        format, parameterSetIndex: i, parameterSetPointerOut: &pointer,
                        parameterSetSizeOut: &size, parameterSetCountOut: nil,
                        nalUnitHeaderLengthOut: nil) == noErr, let pointer {
                        sets.append(Data(bytes: pointer, count: size))
                    }
                }
                parameterSets = sets
            }
            let presentation = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            lock.lock()
            frames.append(CapturedFrame(accessUnit: Data(bytes), isKeyframe: isKeyframe,
                                        parameterSets: parameterSets,
                                        ptsMilliseconds: UInt64(max(0, presentation.value * 1000
                                                                    / Int64(presentation.timescale)))))
            lock.unlock()
        }
    }
    VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
    VTCompressionSessionInvalidate(session)
    lock.lock(); defer { lock.unlock() }
    return frames
}

// An independent Swift reference for the Android conversion, so the Kotlin
// implementation is checked against something other than itself.
let startCode = Data([0x00, 0x00, 0x00, 0x01])

func annexB(_ nalUnits: [Data]) -> Data {
    var out = Data()
    for nal in nalUnits {
        out.append(startCode)
        out.append(nal)
    }
    return out
}

func nalType(_ nal: Data, codec: String) -> Int {
    guard let first = nal.first else { return -1 }
    return codec == "hevc" ? Int((first >> 1) & 0x3F) : Int(first & 0x1F)
}

struct EncodedFrameVector: Encodable {
    var isKeyframe: Bool
    var ptsMilliseconds: UInt64
    var accessUnit: String
    var nalTypes: [Int]
    var annexB: String
    /// The whole media-channel frame the Mac would send for this access unit
    /// (marker byte included), so a test can start where the transport hands off.
    var channelFrame: String
    var flags: Int
}

struct EncodedSampleVector: Encodable {
    var codec: String
    var width: Int
    var height: Int
    var extradata: String
    var parameterSets: [String]
    var parameterSetNalTypes: [Int]
    var csd0: String
    var csd1: String?
    var frames: [EncodedFrameVector]
}

func sampleVector(codec: String, width: Int, height: Int, frames: [CapturedFrame]) -> EncodedSampleVector {
    guard frames.count == frameTimes.count else {
        die("\(codec): expected \(frameTimes.count) frames, got \(frames.count)")
    }
    guard let keyframe = frames.first, keyframe.isKeyframe, let parameterSets = keyframe.parameterSets,
          !parameterSets.isEmpty else {
        die("\(codec): first frame is not a keyframe with parameter sets")
    }
    guard !frames[1].isKeyframe else {
        die("\(codec): second frame is a keyframe; expected a P-frame")
    }
    // Sanity-check the parameter sets the way the iOS app consumes them.
    if codec == "hevc" {
        do {
            let format = try CompanionHEVCSampleBuilder.makeFormatDescription(parameterSets: parameterSets)
            let dimensions = CMVideoFormatDescriptionGetDimensions(format)
            guard Int(dimensions.width) == width, Int(dimensions.height) == height else {
                die("hevc: format description is \(dimensions.width)x\(dimensions.height)")
            }
        } catch {
            die("hevc: parameter sets do not build a format description: \(error)")
        }
    }
    let extradata = CompanionHEVCFraming.encodeParameterSets(parameterSets)
    let types = parameterSets.map { nalType($0, codec: codec) }
    let csd0: Data
    var csd1: Data?
    func sets(ofType type: Int) -> [Data] {
        parameterSets.filter { nalType($0, codec: codec) == type }
    }
    if codec == "hevc" {
        // VPS, SPS, PPS, whatever order VideoToolbox listed them in.
        csd0 = annexB(sets(ofType: 32) + sets(ofType: 33) + sets(ofType: 34))
    } else {
        csd0 = annexB(sets(ofType: 7))
        csd1 = annexB(sets(ofType: 8))
    }
    var stream = csd0
    if let csd1 { stream.append(csd1) }

    let frameVectors: [EncodedFrameVector] = frames.enumerated().map { index, frame in
        let nalUnits: [Data]
        do {
            nalUnits = try CompanionHEVCFraming.decodeAccessUnit(frame.accessUnit)
        } catch {
            die("\(codec): access unit does not split: \(error)")
        }
        let converted = annexB(nalUnits)
        stream.append(converted)
        var flags: CompanionMediaFrame.Flags = []
        if frame.isKeyframe { flags.insert(.keyframe) }
        if index == 0 { flags.insert(.configChanged) }
        let media = CompanionMediaFrame(streamID: 9, sequence: UInt32(index), ptsMilliseconds: frame.ptsMilliseconds,
                                        flags: flags, payload: frame.accessUnit, generationId: 1,
                                        liveTop: 4242)
        return EncodedFrameVector(isKeyframe: frame.isKeyframe, ptsMilliseconds: frame.ptsMilliseconds,
                                  accessUnit: hex(frame.accessUnit),
                                  nalTypes: nalUnits.map { nalType($0, codec: codec) },
                                  annexB: hex(converted),
                                  channelFrame: hex(CompanionFrameChannel.frameMedia(media.encoded())),
                                  flags: Int(flags.rawValue))
    }
    do {
        try stream.write(to: scratchDirectory.appendingPathComponent("\(codec).annexb"))
    } catch {
        die("cannot write scratch stream: \(error)")
    }
    return EncodedSampleVector(codec: codec, width: width, height: height, extradata: hex(extradata),
                               parameterSets: parameterSets.map(hex), parameterSetNalTypes: types,
                               csd0: hex(csd0), csd1: csd1.map(hex), frames: frameVectors)
}

struct EncodedSamples: Encodable {
    var generator = "Companion/Android/tools/generate_media_goldens.sh"
    var note = "Real VideoToolbox output. HEVC comes from the Mac's CompanionVideoEncoder; H.264 uses the same settings with the H.264 codec and Main profile. Bytes vary by macOS version and hardware, so tests check structure and the conversion, not the encoder."
    var samples: [EncodedSampleVector]
}

let width = 320
let height = 240
writeJSON(EncodedSamples(samples: [
    sampleVector(codec: "hevc", width: width, height: height, frames: encodeHEVC(width: width, height: height)),
    sampleVector(codec: "h264", width: width, height: height, frames: encodeH264(width: width, height: height)),
]), to: outputDirectory.appendingPathComponent("encoded-samples.json"))

print("media-goldens: wrote fixtures to \(outputDirectory.path)")
