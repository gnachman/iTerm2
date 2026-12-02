//
//  KittyImageCommand.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/27/24.
//

import Foundation

fileprivate func extractEnum<T: RawRepresentable>(from dict: [String: String],
                                                  key: String,
                                                  defaultValue: T) -> T? where T.RawValue == String {
    switch dict[key] {
    case .none:
        return defaultValue
    case .some(let value):
        return T(rawValue: value) ?? nil
    }
}

@objc(iTermKittyImageCommand)
class KittyImageCommand: NSObject {
    enum Action: String {
        case animationFrame = "f"  // transmit data for animation frames
        case query = "q"  // query terminal
        case transmit = "t"  // transmit data
        case transmitAndDisplay = "T"  // transmit data and display image
        case put = "p"  // put (display) previous transmitted image
        case delete = "d"  // delete image
        case controlAnimation = "a"  // control animation
        case compose = "c"  // compose animation frames
    }
    var action: Action  // a
    var payload: String

    struct ImageTransmission {
        enum Format: String {
            case raw24 = "24"
            case raw32 = "32"
            case png = "100"
        }
        enum Medium: String {
            case direct = "d"
            case file = "f"
            case temporaryFile = "t"
            case sharedMemory = "s"
        }
        enum Compression: String {
            case zlib = "z"
            case uncompressed = ""
        }
        enum More: String {
            case expectMore = "1"
            case finalChunk = "0"
        }
        enum Verbosity {
            case normal  // q=0: reply to success and to failure
            case query  // q=1: reply only to failure
            case quiet  // q=2 or more: never reply

            // kitty reads q= as an unsigned number and treats every value above 1 as q=2.
            init(level: UInt32) {
                switch level {
                case 0:
                    self = .normal
                case 1:
                    self = .query
                default:
                    self = .quiet
                }
            }
        }
        var format: Format  // f
        var medium: Medium  // t
        var width: UInt  // s
        var height: UInt  // v
        var size: UInt  // S
        var offset: UInt  // O
        var identifier: UInt32  // i
        var imageNumber: UInt32 // I
        var placement: UInt32  // p
        var compression: Compression  // o
        var more: More  // m
        var verbosity: Verbosity  // q
        var allocationAllowed = true

        init?(_ dict: [String: String]) {
            // kitty reads s and v as 32-bit numbers and drops the whole command when one is
            // larger.
            for key in ["s", "v"] {
                if let value = dict[key],
                   !value.isEmpty,
                   value.utf8.allSatisfy({ $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") }),
                   UInt32(value) == nil {
                    return nil
                }
            }
            width = dict["s"].compactMap { UInt($0) } ?? 0
            height = dict["v"].compactMap { UInt($0) } ?? 0
            size = dict["S"].compactMap { UInt($0) } ?? 0
            offset = dict["O"].compactMap { UInt($0) } ?? 0
            identifier = dict["i"].compactMap { UInt32($0) } ?? 0
            imageNumber = dict["I"].compactMap { UInt32($0) } ?? 0
            placement = dict["p"].compactMap { UInt32($0) } ?? 0

            // Not documented but inferred from
            /*
             So for example, you could send:

             <ESC>_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA<ESC>\<ESC>[c
             */
            if let value = dict["q"] {
                // A value that is not a number makes the whole command invalid, as in kitty.
                guard let level = UInt32(value) else {
                    return nil
                }
                verbosity = Verbosity(level: level)
            } else {
                verbosity = .normal
            }
            if let format = extractEnum(from: dict, key: "f", defaultValue: Format.raw32) {
                self.format = format
            } else {
                return nil
            }
            if let medium = extractEnum(from: dict, key: "t", defaultValue: Medium.direct) {
                self.medium = medium
            } else {
                return nil
            }
            if let compression = extractEnum(from: dict, key: "o", defaultValue: Compression.uncompressed) {
                self.compression = compression
            } else {
                return nil
            }
            if let more = extractEnum(from: dict, key: "m", defaultValue: More.finalChunk) {
                self.more = more
            } else {
                return nil
            }
        }
    }

    enum Category {
        case imageTransmission(ImageTransmission)
        case imageDisplay(ImageDisplay)
        case transmitAndDisplay(ImageTransmission, ImageDisplay)
        case animationFrameLoading(AnimationFrameLoading)
        case animationFrameComposition(AnimationFrameComposition)
        case animationControl(AnimationControl)
        case deleteImage(DeleteImage)
    }
    var category: Category

    struct ImageDisplay {
        enum CursorMovementPolicy: String {
            case moveCursorToAfterImage = "0"
            case doNotMoveCursor = "1"
        }
        enum CreateUnicodePlaceholder: String {
            case doNotCreate = "0"
            case createPlaceholder = "1"
        }

        var x: UInt32
        var y: UInt32
        var w: UInt32
        var h: UInt32
        var X: UInt32
        var Y: UInt32
        var c: UInt32
        var r: UInt32
        var cursorMovementPolicy: CursorMovementPolicy  // C
        var createUnicodePlaceholder: CreateUnicodePlaceholder
        var z: Int32
        var parentImageIdentifier: UInt32? // P — the purpose of this is undocumented
        var parentPlacement: UInt32? // Q
        var H: Int32
        var V: Int32
        var q: UInt32
        var identifier: UInt32  // i
        var number: UInt32 // I
        var placement: UInt32 // p

        init?(_ dict: [String: String]) {
            x = dict["x"].compactMap { UInt32($0) } ?? 0
            y = dict["y"].compactMap { UInt32($0) } ?? 0
            w = dict["w"].compactMap { UInt32($0) } ?? 0
            h = dict["h"].compactMap { UInt32($0) } ?? 0
            X = dict["X"].compactMap { UInt32($0) } ?? 0
            Y = dict["Y"].compactMap { UInt32($0) } ?? 0
            c = dict["c"].compactMap { UInt32($0) } ?? 0
            r = dict["r"].compactMap { UInt32($0) } ?? 0
            q = dict["q"].compactMap { UInt32($0) } ?? 0
            identifier = dict["i"].compactMap { UInt32($0) } ?? 0
            number = dict["I"].compactMap { UInt32($0) } ?? 0
            placement = dict["p"].compactMap { UInt32($0) } ?? 0
            if let cursorMovementPolicy = extractEnum(from: dict, key: "C", defaultValue: CursorMovementPolicy.moveCursorToAfterImage) {
                self.cursorMovementPolicy = cursorMovementPolicy
            } else {
                return nil
            }
            if let createUnicodePlaceholder = extractEnum(from: dict, key: "U", defaultValue: CreateUnicodePlaceholder.doNotCreate) {
                self.createUnicodePlaceholder = createUnicodePlaceholder
            } else {
                return nil
            }
            z = dict["z"].compactMap { Int32($0) } ?? 0
            parentImageIdentifier = dict["P"].compactMap { UInt32($0) }
            parentPlacement = dict["Q"].compactMap { UInt32($0) }
            H = dict["H"].compactMap { Int32($0) } ?? 0
            V = dict["V"].compactMap { Int32($0) } ?? 0
        }
    }

    struct AnimationFrameLoading {
        enum AnimationComposition: String {
            case fullAlphaBlend = "0"
            case simpleReplacement = "1"
        }
        // Region of image to replace
        var x: UInt32
        var y: UInt32
        var s: UInt32
        var v: UInt32

        // 1-based frame number to initialize with.
        var c: UInt32

        // Gives the 1-based frame number to edit.
        var r: UInt32

        // If positive, delay in milliseconds before displaying this frame.
        // If negative, skip over the frame without displaying it.
        // If 0, the spec doesn't say what to do.
        var z: Int32

        var animationComposition: AnimationComposition  // X

        // Background color including alpha channel.
        // For example: 0xff0000ff is opaque red. 0x00ff0088 is translucent green
        var Y: UInt32

        var identifier: UInt32  // i
        var number: UInt32  // I
        var placement: UInt32  // p
        var q: UInt32

        init?(_ dict: [String: String]) {
            identifier = dict["i"].compactMap { UInt32($0) } ?? 0
            number = dict["I"].compactMap { UInt32($0) } ?? 0
            placement = dict["p"].compactMap { UInt32($0) } ?? 0
            q = dict["q"].compactMap { UInt32($0) } ?? 0
            x = dict["x"].compactMap { UInt32($0) } ?? 0
            y = dict["y"].compactMap { UInt32($0) } ?? 0
            s = dict["s"].compactMap { UInt32($0) } ?? 0
            v = dict["v"].compactMap { UInt32($0) } ?? 0
            c = dict["c"].compactMap { UInt32($0) } ?? 0
            r = dict["r"].compactMap { UInt32($0) } ?? 0
            z = dict["z"].compactMap { Int32($0) } ?? 0
            if let animationComposition = extractEnum(from: dict, key: "X", defaultValue: AnimationComposition.fullAlphaBlend) {
                self.animationComposition = animationComposition
            } else {
                return nil
            }
            Y = dict["Y"].compactMap { UInt32($0) } ?? 0
        }
    }

    struct AnimationFrameComposition {
        enum BlendingMode: String {
            case fullAlphaBlending = "0"
            case simplerOverwrite = "1"
        }

        var c: UInt32
        var r: UInt32
        var x: UInt32
        var y: UInt32
        var w: UInt32
        var h: UInt32
        var X: UInt32
        var Y: UInt32
        var blendingMode: BlendingMode  // C
        var identifier: UInt32  // i
        var number: UInt32  // I
        var placement: UInt32  // p
        var q: UInt32

        init?(_ dict: [String: String]) {
            identifier = dict["i"].compactMap { UInt32($0) } ?? 0
            number = dict["I"].compactMap { UInt32($0) } ?? 0
            placement = dict["p"].compactMap { UInt32($0) } ?? 0
            q = dict["q"].compactMap { UInt32($0) } ?? 0
            c = dict["c"].compactMap { UInt32($0) } ?? 0
            r = dict["r"].compactMap { UInt32($0) } ?? 0
            x = dict["x"].compactMap { UInt32($0) } ?? 0
            y = dict["y"].compactMap { UInt32($0) } ?? 0
            w = dict["w"].compactMap { UInt32($0) } ?? 0
            h = dict["h"].compactMap { UInt32($0) } ?? 0
            X = dict["X"].compactMap { UInt32($0) } ?? 0
            Y = dict["Y"].compactMap { UInt32($0) } ?? 0
            if let blendingMode = extractEnum(from: dict, key: "C", defaultValue: BlendingMode.fullAlphaBlending) {
                self.blendingMode = blendingMode
            } else {
                return nil
            }
        }
    }

    struct AnimationControl {
        enum AnimationMode: String {
            case noMode = "0"
            case stop = "1"
            case runAndWait = "2"
            case runWithoutWaiting = "3"
        }

        var animationMode: AnimationMode  // s
        var r: UInt32
        var z: Int32
        var c: UInt32
        var v: UInt32
        var identifier: UInt32  // i
        var number: UInt32  // I
        var placement: UInt32  // p
        var q: UInt32

        init?(_ dict: [String: String]) {
            number = dict["I"].compactMap { UInt32($0) } ?? 0
            placement = dict["p"].compactMap { UInt32($0) } ?? 0
            q = dict["q"].compactMap { UInt32($0) } ?? 0
            if let animationMode = extractEnum(from: dict, key: "s", defaultValue: AnimationMode.noMode) {
                self.animationMode = animationMode
            } else {
                return nil
            }
            r = dict["r"].compactMap { UInt32($0) } ?? 0
            z = dict["z"].compactMap { Int32($0) } ?? 0
            c = dict["c"].compactMap { UInt32($0) } ?? 0
            v = dict["v"].compactMap { UInt32($0) } ?? 0

            // Not documented but inferred from:
            /*
             The simplest is client driven animations, where the client transmits the frame data and then also instructs the terminal to make a particular frame the current frame. To change the current frame, use the c key:

             <ESC>_Ga=a,i=3,c=7<ESC>\
             */
            identifier = dict["i"].compactMap { UInt32($0) } ?? 0
        }
    }

    struct DeleteImage {
        var d: String
        var imageId: UInt32  // i
        var placementId: UInt32  // p
        var I: UInt32  // I
        var x: UInt32  // x
        var y: UInt32  // y
        var z: Int32  // z
        var q: UInt32

        init?(_ dict: [String: String]) {
            q = dict["q"].compactMap { UInt32($0) } ?? 0
            d = dict["d"] ?? "a"
            imageId = dict["i"].compactMap { UInt32($0) } ?? 0
            placementId = dict["p"].compactMap { UInt32($0) } ?? 0
            I = dict["I"].compactMap { UInt32($0) } ?? 0
            x = dict["x"].compactMap { UInt32($0) } ?? 0
            y = dict["y"].compactMap { UInt32($0) } ?? 0
            z = dict["z"].compactMap { Int32($0) } ?? 0
        }
    }

    @objc(initWithAPCString:)
    init?(_ string: String) {
        let parts = string.components(separatedBy: ";")
        guard parts.count >= 1 else {
            return nil
        }
        let controls = parts[0].components(separatedBy: ",")
        let dict = controls.reduce(into: [String: String]()) { partialResult, kvp in
            guard let (key, value) = kvp.keyValuePair("=") else {
                return
            }
            partialResult[String(key)] = String(value)
        }
        if let action = extractEnum(from: dict, key: "a", defaultValue: Action.transmit) {
            self.action = action
        } else {
            return nil
        }

        let category: Category? =
            switch action {
            case .animationFrame:  // transmit data for animation frames
                AnimationFrameLoading(dict).compactMap { afl in
                    Category.animationFrameLoading(afl)
                }
            case .query, .transmit:
                ImageTransmission(dict).map { Category.imageTransmission($0) }
            case .transmitAndDisplay:  // transmit data and display image
                ImageTransmission(dict).compactMap { tx in
                    ImageDisplay(dict).map { disp in
                        Category.transmitAndDisplay(tx, disp)
                    }
                }
            case .put:  // put (display) previous transmitted image
                ImageDisplay(dict).map { Category.imageDisplay($0) }
            case .delete:  // delete image
                DeleteImage(dict).map { Category.deleteImage($0) }
            case .controlAnimation:  // control animation
                AnimationControl(dict).map { Category.animationControl($0) }
            case .compose:  // compose animation frames
                AnimationFrameComposition(dict).map { Category.animationFrameComposition($0) }
            }
        if let category {
            self.category = category
        } else {
            return nil
        }
        payload = parts.count > 1 ? parts[1] : ""
    }
}

// Decodes the base64 payload of a kitty graphics command as kitty does. kitty never rejects a
// payload: it decodes characters up to the first one that is not in the standard base64
// alphabet (A-Z, a-z, 0-9, "+" and "/"), so a padding "=", a newline, a space or any other
// character ends the data, and the bytes decoded before it are kept. A trailing group of two
// or three characters gives one or two bytes, and a single trailing character gives none. For
// valid base64 the result is the same as Foundation's.
enum KittyBase64 {
    private static let invalid: UInt8 = 0xFF

    // Maps a byte to its 6-bit value, or to `invalid` for a byte outside the alphabet.
    private static let table: [UInt8] = {
        var table = [UInt8](repeating: invalid, count: 256)
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8)
        for (value, character) in alphabet.enumerated() {
            table[Int(character)] = UInt8(value)
        }
        return table
    }()

    static func decodedPrefix(_ string: String) -> Data {
        var string = string
        return string.withUTF8 { decodedPrefix($0) }
    }

    static func decodedPrefix(_ input: UnsafeBufferPointer<UInt8>) -> Data {
        return table.withUnsafeBufferPointer { table in
            var length = 0
            while length < input.count && table[Int(input[length])] != invalid {
                length += 1
            }
            let wholeGroups = length / 4
            let leftover = length % 4
            let outputCount = wholeGroups * 3 + max(0, leftover - 1)
            var output = Data(count: outputCount)
            guard outputCount > 0 else {
                return output
            }
            output.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
                let out = raw.bindMemory(to: UInt8.self)
                var i = 0
                var o = 0
                for _ in 0..<wholeGroups {
                    let a = table[Int(input[i])]
                    let b = table[Int(input[i + 1])]
                    let c = table[Int(input[i + 2])]
                    let d = table[Int(input[i + 3])]
                    out[o] = (a << 2) | (b >> 4)
                    out[o + 1] = (b << 4) | (c >> 2)
                    out[o + 2] = (c << 6) | d
                    i += 4
                    o += 3
                }
                if leftover >= 2 {
                    let a = table[Int(input[i])]
                    let b = table[Int(input[i + 1])]
                    out[o] = (a << 2) | (b >> 4)
                    if leftover == 3 {
                        let c = table[Int(input[i + 2])]
                        out[o + 1] = (b << 4) | (c >> 2)
                    }
                }
            }
            return output
        }
    }
}
