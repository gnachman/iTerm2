//
//  KittyImageCommand.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/27/24.
//

import Foundation

// The control keys of a kitty graphics command, as kitty's parser reads them. A key that is
// absent is 0, as in kitty, which does not tell an absent key from one given as 0.
fileprivate struct KittyGraphicsKeys {
    // Flag keys: one character each.
    var a: UInt8 = 0
    var d: UInt8 = 0
    var t: UInt8 = 0
    var o: UInt8 = 0
    var e: UInt8 = 0
    // Unsigned keys.
    var f: UInt32 = 0
    var m: UInt32 = 0
    var i: UInt32 = 0
    var I: UInt32 = 0
    var p: UInt32 = 0
    var q: UInt32 = 0
    var w: UInt32 = 0
    var h: UInt32 = 0
    var x: UInt32 = 0
    var y: UInt32 = 0
    var v: UInt32 = 0
    var s: UInt32 = 0
    var S: UInt32 = 0
    var O: UInt32 = 0
    var c: UInt32 = 0
    var r: UInt32 = 0
    var X: UInt32 = 0
    var Y: UInt32 = 0
    var C: UInt32 = 0
    var U: UInt32 = 0
    var P: UInt32 = 0
    var Q: UInt32 = 0
    var N: UInt32 = 0
    // Signed keys.
    var z: Int32 = 0
    var H: Int32 = 0
    var V: Int32 = 0

    private enum Kind {
        case flag
        case unsigned
        case signed
    }

    private static func kind(of key: UInt8) -> Kind? {
        switch key {
        case UInt8(ascii: "a"), UInt8(ascii: "d"), UInt8(ascii: "t"), UInt8(ascii: "o"), UInt8(ascii: "e"):
            return .flag
        case UInt8(ascii: "z"), UInt8(ascii: "H"), UInt8(ascii: "V"):
            return .signed
        case UInt8(ascii: "f"), UInt8(ascii: "m"), UInt8(ascii: "i"), UInt8(ascii: "I"), UInt8(ascii: "p"),
             UInt8(ascii: "q"), UInt8(ascii: "w"), UInt8(ascii: "h"), UInt8(ascii: "x"), UInt8(ascii: "y"),
             UInt8(ascii: "v"), UInt8(ascii: "s"), UInt8(ascii: "S"), UInt8(ascii: "O"), UInt8(ascii: "c"),
             UInt8(ascii: "r"), UInt8(ascii: "X"), UInt8(ascii: "Y"), UInt8(ascii: "C"), UInt8(ascii: "U"),
             UInt8(ascii: "P"), UInt8(ascii: "Q"), UInt8(ascii: "N"):
            return .unsigned
        default:
            return nil
        }
    }

    private static func isLetter(_ value: UInt8) -> Bool {
        return (value >= UInt8(ascii: "A") && value <= UInt8(ascii: "Z")) ||
            (value >= UInt8(ascii: "a") && value <= UInt8(ascii: "z"))
    }

    // Stores a flag value, or returns false when kitty does not allow it for the key.
    private mutating func setFlag(_ key: UInt8, _ value: UInt8) -> Bool {
        switch key {
        case UInt8(ascii: "a"):
            guard "Tacdfpqt".utf8.contains(value) else {
                return false
            }
            a = value
        case UInt8(ascii: "d"):
            guard "ACFINPQRXYZ".utf8.contains(value) || "acfinpqrxyz".utf8.contains(value) else {
                return false
            }
            d = value
        case UInt8(ascii: "t"):
            guard "dfst".utf8.contains(value) else {
                return false
            }
            t = value
        case UInt8(ascii: "o"):
            guard value == UInt8(ascii: "z") else {
                return false
            }
            o = value
        case UInt8(ascii: "e"):
            guard Self.isLetter(value) else {
                return false
            }
            e = value
        default:
            return false
        }
        return true
    }

    private mutating func setUnsigned(_ key: UInt8, _ value: UInt32) {
        switch key {
        case UInt8(ascii: "f"): f = value
        case UInt8(ascii: "m"): m = value
        case UInt8(ascii: "i"): i = value
        case UInt8(ascii: "I"): I = value
        case UInt8(ascii: "p"): p = value
        case UInt8(ascii: "q"): q = value
        case UInt8(ascii: "w"): w = value
        case UInt8(ascii: "h"): h = value
        case UInt8(ascii: "x"): x = value
        case UInt8(ascii: "y"): y = value
        case UInt8(ascii: "v"): v = value
        case UInt8(ascii: "s"): s = value
        case UInt8(ascii: "S"): S = value
        case UInt8(ascii: "O"): O = value
        case UInt8(ascii: "c"): c = value
        case UInt8(ascii: "r"): r = value
        case UInt8(ascii: "X"): X = value
        case UInt8(ascii: "Y"): Y = value
        case UInt8(ascii: "C"): C = value
        case UInt8(ascii: "U"): U = value
        case UInt8(ascii: "P"): P = value
        case UInt8(ascii: "Q"): Q = value
        case UInt8(ascii: "N"): N = value
        default: break
        }
    }

    private mutating func setSigned(_ key: UInt8, _ value: Int32) {
        switch key {
        case UInt8(ascii: "z"): z = value
        case UInt8(ascii: "H"): H = value
        case UInt8(ascii: "V"): V = value
        default: break
        }
    }

    // The value of a flag key, or 0 for any other key.
    func flag(_ key: UInt8) -> UInt8 {
        switch key {
        case UInt8(ascii: "a"): a
        case UInt8(ascii: "d"): d
        case UInt8(ascii: "t"): t
        case UInt8(ascii: "o"): o
        case UInt8(ascii: "e"): e
        default: 0
        }
    }

    // The value of an unsigned key, or 0 for any other key.
    func unsigned(_ key: UInt8) -> UInt32 {
        switch key {
        case UInt8(ascii: "f"): f
        case UInt8(ascii: "m"): m
        case UInt8(ascii: "i"): i
        case UInt8(ascii: "I"): I
        case UInt8(ascii: "p"): p
        case UInt8(ascii: "q"): q
        case UInt8(ascii: "w"): w
        case UInt8(ascii: "h"): h
        case UInt8(ascii: "x"): x
        case UInt8(ascii: "y"): y
        case UInt8(ascii: "v"): v
        case UInt8(ascii: "s"): s
        case UInt8(ascii: "S"): S
        case UInt8(ascii: "O"): O
        case UInt8(ascii: "c"): c
        case UInt8(ascii: "r"): r
        case UInt8(ascii: "X"): X
        case UInt8(ascii: "Y"): Y
        case UInt8(ascii: "C"): C
        case UInt8(ascii: "U"): U
        case UInt8(ascii: "P"): P
        case UInt8(ascii: "Q"): Q
        case UInt8(ascii: "N"): N
        default: 0
        }
    }

    // The value of a signed key, or 0 for any other key.
    func signed(_ key: UInt8) -> Int32 {
        switch key {
        case UInt8(ascii: "z"): z
        case UInt8(ascii: "H"): H
        case UInt8(ascii: "V"): V
        default: 0
        }
    }

    // Reads the bytes of an APC after its "G" as kitty's parse_graphics_code does. Returns the
    // keys and the range of the payload, which here runs from after the first ";" to the next
    // ";" or the end, or nil when kitty would drop the whole command. kitty drops a command when
    // a key is not one of its one-character keys, a key is not followed by "=", a flag value is
    // not one the key allows, a number has no digits, more than ten digits or a value above
    // 4294967295, a value is followed by anything but "," or ";", or the control data ends
    // after a key, an "=" or a "-". An APC holding only "G" is too short for kitty to look at.
    static func parse(_ bytes: UnsafeBufferPointer<UInt8>) -> (keys: KittyGraphicsKeys, payload: Range<Int>)? {
        guard !bytes.isEmpty else {
            return nil
        }
        enum State {
            case key
            case equal
            case value
            case afterValue
        }
        var keys = KittyGraphicsKeys()
        var state = bytes[0] == UInt8(ascii: ";") ? State.afterValue : State.key
        var key: UInt8 = 0
        var kind = Kind.flag
        var pos = 0
        while pos < bytes.count {
            switch state {
            case .key:
                key = bytes[pos]
                pos += 1
                guard let keyKind = Self.kind(of: key) else {
                    return nil
                }
                kind = keyKind
                state = .equal
            case .equal:
                guard bytes[pos] == UInt8(ascii: "=") else {
                    return nil
                }
                pos += 1
                state = .value
            case .value:
                if kind == .flag {
                    guard keys.setFlag(key, bytes[pos]) else {
                        return nil
                    }
                    pos += 1
                } else {
                    var negative = false
                    if kind == .signed && bytes[pos] == UInt8(ascii: "-") {
                        negative = true
                        pos += 1
                    }
                    // kitty reads at most ten digits, so an eleventh digit is left for the
                    // separator check, which refuses it.
                    let end = min(bytes.count, pos + 10)
                    var digitsEnd = pos
                    var number: UInt64 = 0
                    while digitsEnd < end {
                        let digit = bytes[digitsEnd] &- UInt8(ascii: "0")
                        guard digit <= 9 else {
                            break
                        }
                        number = number * 10 + UInt64(digit)
                        digitsEnd += 1
                    }
                    guard digitsEnd > pos, number <= UInt64(UInt32.max) else {
                        return nil
                    }
                    pos = digitsEnd
                    let unsigned = UInt32(number)
                    if kind == .signed {
                        // kitty keeps the low 32 bits as a signed number and negates it with
                        // wrap-around, so z=4294967295 is -1 and z=-2147483649 is 2147483647.
                        let signed = Int32(bitPattern: unsigned)
                        keys.setSigned(key, negative ? 0 &- signed : signed)
                    } else {
                        keys.setUnsigned(key, unsigned)
                    }
                }
                state = .afterValue
            case .afterValue:
                let separator = bytes[pos]
                pos += 1
                if separator == UInt8(ascii: ";") {
                    var end = pos
                    while end < bytes.count && bytes[end] != UInt8(ascii: ";") {
                        end += 1
                    }
                    return (keys, pos..<end)
                }
                guard separator == UInt8(ascii: ",") else {
                    return nil
                }
                state = .key
            }
        }
        switch state {
        case .equal, .value:
            return nil
        case .key, .afterValue:
            return (keys, bytes.count..<bytes.count)
        }
    }
}

// What iTerm2 supports of the kitty graphics protocol, action by action, in the form that a
// feature query reports it. A feature query is a query (a=q) with e=<action>: the terminal
// replies with e=<action> when it supports the action, followed by each other key of the query
// whose value it supports for that action, so that a program can detect features such as
// Unicode placeholders (U=1) before it uses them. kitty builds its reply in
// supported_keys_for_query (graphics.c), and the keys here are listed in kitty's order, so that
// a reply lists them in the order kitty's does.
//
// Every key listed is one KittyImageController carries out for that action. Keys and values
// kitty would report that are left out, and why:
// - N (usage hints) with a=t, a=T, a=q and a=f: the key is read but has no effect. kitty uses
//   N=1 to keep an image out of its disk cache, and iTerm2 has no such cache.
enum KittyGraphicsFeatures {
    // How a key of a feature query is checked before it is echoed in the reply.
    enum Rule: Equatable {
        // A flag key, echoed when its value is one of `values`.
        case flag(Character, values: String)
        // The format key f, echoed when its value is one of `formats`. f=0, which means f=32,
        // is a default value and so is never echoed, as in kitty.
        case format([UInt32])
        // An unsigned key, echoed when it is nonzero and at most `limit`.
        case unsigned(Character, limit: UInt32 = UInt32.max)
        // An unsigned key whose only meaningful value is 1 (C and U), echoed when it is 1.
        case one(Character)
        // A signed key, echoed when it is nonzero.
        case signed(Character)
    }

    // The keys of a transmission (a=t and a=q, and the first part of a=T).
    static let transmissionRules: [Rule] = [
        .flag("t", values: "dfst"),
        .flag("o", values: "z"),
        .format([8, 16, 24, 32, 100]),
        .unsigned("s", limit: 10000),
        .unsigned("v", limit: 10000),
        .unsigned("S"),
        .unsigned("O"),
    ]

    // The keys of a placement (a=p, and the second part of a=T).
    static let placementRules: [Rule] = [
        .unsigned("p"),
        .unsigned("x"),
        .unsigned("y"),
        .unsigned("w"),
        .unsigned("h"),
        .unsigned("X"),
        .unsigned("Y"),
        .unsigned("c"),
        .unsigned("r"),
        .one("C"),
        .one("U"),
        .signed("z"),
        .unsigned("P"),
        .unsigned("Q"),
        .signed("H"),
        .signed("V"),
    ]

    // The keys of an animation frame (a=f). kitty: “ESC_Gi=1,e=f,t=f,o=z,f=32,s=10,v=20,S=30,
    // O=40,N=1,x=3,y=4,c=9,r=10,z=-3,X=1,Y=8;OKESC\”. The indexed color formats are not reported,
    // because kitty refuses frames in them.
    static let frameRules: [Rule] = [
        .flag("t", values: "dfst"),
        .flag("o", values: "z"),
        .format([24, 32, 100]),
        .unsigned("s", limit: 10000),
        .unsigned("v", limit: 10000),
        .unsigned("S"),
        .unsigned("O"),
        .unsigned("x"),
        .unsigned("y"),
        .unsigned("c"),
        .unsigned("r"),
        .signed("z"),
        .one("X"),
        .unsigned("Y"),
    ]

    // The keys of an animation control command (a=a). kitty: “ESC_Gi=1,e=a,s=3,v=4,r=10,c=9,
    // z=-3;OKESC\”.
    static let controlRules: [Rule] = [
        // kitty echoes s only when it names a state.
        .unsigned("s", limit: 3),
        .unsigned("v"),
        .unsigned("r"),
        .unsigned("c"),
        .signed("z"),
    ]

    // The keys of a composition (a=c). kitty: “ESC_Gi=1,e=c,r=10,c=9,x=3,y=4,w=5,h=6,X=7,Y=8,
    // C=1;OKESC\”.
    static let compositionRules: [Rule] = [
        .unsigned("r"),
        .unsigned("c"),
        .unsigned("x"),
        .unsigned("y"),
        .unsigned("w"),
        .unsigned("h"),
        .unsigned("X"),
        .unsigned("Y"),
        .one("C"),
    ]

    // The keys of a deletion (a=d).
    static let deletionRules: [Rule] = [
        .flag("d", values: "aAiInNpPqQrRxXyYzZcCfF"),
        .unsigned("p"),
        .unsigned("x"),
        .unsigned("y"),
        .signed("z"),
    ]

    // The rules for an action letter, or nil when iTerm2 does not support the action.
    static func rules(forAction action: Character) -> [Rule]? {
        switch action {
        case "t", "q":
            return transmissionRules
        case "T":
            return transmissionRules + placementRules
        case "p":
            return placementRules
        case "d":
            return deletionRules
        case "f":
            return frameRules
        case "a":
            return controlRules
        case "c":
            return compositionRules
        default:
            return nil
        }
    }

    // The keys a feature query's reply carries before its ";": ",e=<action>" and each supported
    // key of the query with its value, in kitty's format. Empty when the action is not supported,
    // so that the reply has no e key.
    fileprivate static func reportedKeys(_ keys: KittyGraphicsKeys) -> String {
        let action = Character(UnicodeScalar(keys.e))
        guard let rules = rules(forAction: action) else {
            return ""
        }
        var result = ",e=\(action)"
        for rule in rules {
            switch rule {
            case .flag(let key, let values):
                let value = keys.flag(key.asciiValue!)
                if value != 0 && values.utf8.contains(value) {
                    result += ",\(key)=\(Character(UnicodeScalar(value)))"
                }
            case .format(let formats):
                if formats.contains(keys.f) {
                    result += ",f=\(keys.f)"
                }
            case .unsigned(let key, let limit):
                let value = keys.unsigned(key.asciiValue!)
                if value != 0 && value <= limit {
                    result += ",\(key)=\(value)"
                }
            case .one(let key):
                if keys.unsigned(key.asciiValue!) == 1 {
                    result += ",\(key)=1"
                }
            case .signed(let key):
                let value = keys.signed(key.asciiValue!)
                if value != 0 {
                    result += ",\(key)=\(value)"
                }
            }
        }
        return result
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
    // Whether the command had an a key. A command without one is parsed as a=t, but kitty
    // routes it differently while an animation frame is being loaded.
    let hasActionKey: Bool
    var payload: String

    // Whether the command asks to draw an image on the screen: a=T or a=p without U=1. A virtual
    // placement (U=1) draws nothing until its placeholder characters are printed. A placement
    // relative to a virtual one also counts, since the command alone cannot tell that its parent
    // is virtual.
    @objc var displaysImage: Bool {
        switch category {
        case .imageDisplay(let display), .transmitAndDisplay(_, let display):
            return display.createUnicodePlaceholder == .doNotCreate
        case .imageTransmission, .animationFrameLoading, .animationFrameComposition,
                .animationControl, .deleteImage, .featureQuery:
            return false
        }
    }

    struct ImageTransmission {
        enum Format: Equatable {
            case raw24  // f=24
            case raw32  // f=32, or f=0 as in kitty
            case png  // f=100
            // One byte per pixel, an index into the terminal's color palette (f=8), or two, the
            // index and then the pixel's alpha (f=16).
            case indexed8
            case indexed16

            // The number of bytes each pixel takes in the data of a format whose pixels are sent
            // as they are, or nil for PNG and for a format kitty does not know.
            var rawBytesPerPixel: Int? {
                switch self {
                case .indexed8: 1
                case .indexed16: 2
                case .raw24: 3
                case .raw32: 4
                case .png, .unknown: nil
                }
            }

            var isIndexed: Bool {
                return self == .indexed8 || self == .indexed16
            }
            // Any other number, which kitty refuses with an error reply once the transmission
            // has started.
            case unknown(UInt32)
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
        enum More {
            case expectMore  // any nonzero m
            case finalChunk  // m=0 or no m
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
        // The r key, which a transmission does not use. It is the frame number when this command
        // is the next chunk of an animation frame.
        var frameNumber: UInt32  // r
        var allocationAllowed = true

        fileprivate init(_ keys: KittyGraphicsKeys) {
            switch keys.f {
            case 0, 32:
                format = .raw32
            case 24:
                format = .raw24
            case 100:
                format = .png
            case 8:
                format = .indexed8
            case 16:
                format = .indexed16
            default:
                format = .unknown(keys.f)
            }
            switch keys.t {
            case UInt8(ascii: "f"):
                medium = .file
            case UInt8(ascii: "t"):
                medium = .temporaryFile
            case UInt8(ascii: "s"):
                medium = .sharedMemory
            default:
                medium = .direct
            }
            width = UInt(keys.s)
            height = UInt(keys.v)
            size = UInt(keys.S)
            offset = UInt(keys.O)
            identifier = keys.i
            imageNumber = keys.I
            placement = keys.p
            compression = keys.o == UInt8(ascii: "z") ? .zlib : .uncompressed
            more = keys.m != 0 ? .expectMore : .finalChunk
            verbosity = Verbosity(level: keys.q)
            frameNumber = keys.r
        }

        // The metadata of an image restored from saved state. Once an image is stored only its id
        // and number are used, so the other keys have their defaults.
        static func restored(identifier: UInt32, imageNumber: UInt32) -> ImageTransmission {
            var keys = KittyGraphicsKeys()
            keys.i = identifier
            keys.I = imageNumber
            return ImageTransmission(keys)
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
        case featureQuery(FeatureQuery)
    }
    var category: Category

    // A query (a=q) with the e key, which asks which keys the terminal supports for the action
    // that e names. It transmits nothing: any payload and the m key are ignored, and an upload in
    // progress is left alone.
    struct FeatureQuery {
        var identifier: UInt32  // i
        var imageNumber: UInt32  // I
        var placement: UInt32  // p
        var verbosity: ImageTransmission.Verbosity  // q
        // What the reply carries between the image id and the ";", in kitty's format: ",e=" and
        // the action letter followed by each supported key of the query, or nothing when the
        // action is not supported.
        var reportedKeys: String

        fileprivate init(_ keys: KittyGraphicsKeys) {
            identifier = keys.i
            imageNumber = keys.I
            placement = keys.p
            verbosity = ImageTransmission.Verbosity(level: keys.q)
            reportedKeys = KittyGraphicsFeatures.reportedKeys(keys)
        }
    }

    struct ImageDisplay {
        enum CursorMovementPolicy {
            case moveCursorToAfterImage  // any C other than 1
            case doNotMoveCursor  // C=1
        }
        enum CreateUnicodePlaceholder {
            case doNotCreate  // U=0
            case createPlaceholder  // any nonzero U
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

        fileprivate init(_ keys: KittyGraphicsKeys) {
            x = keys.x
            y = keys.y
            w = keys.w
            h = keys.h
            X = keys.X
            Y = keys.Y
            c = keys.c
            r = keys.r
            q = keys.q
            identifier = keys.i
            number = keys.I
            placement = keys.p
            cursorMovementPolicy = keys.C == 1 ? .doNotMoveCursor : .moveCursorToAfterImage
            createUnicodePlaceholder = keys.U != 0 ? .createPlaceholder : .doNotCreate
            z = keys.z
            // kitty treats P=0 and Q=0 as absent.
            parentImageIdentifier = keys.P != 0 ? keys.P : nil
            parentPlacement = keys.Q != 0 ? keys.Q : nil
            H = keys.H
            V = keys.V
        }
    }

    struct AnimationFrameLoading {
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

        // How the frame is drawn over the frame beneath it: 1 replaces it, and kitty alpha blends
        // for any other value, so every value is accepted.
        var blendMode: UInt32  // X

        // Background color including alpha channel.
        // For example: 0xff0000ff is opaque red. 0x00ff0088 is translucent green
        var Y: UInt32

        // The format of the frame's data (the f key, 0 when absent).
        var format: UInt32

        // Whether the frame's data is compressed with zlib (o=z).
        var compressed: Bool

        // The S key: for PNG data, its size in bytes.
        var size: UInt32

        var identifier: UInt32  // i
        var number: UInt32  // I
        var placement: UInt32  // p
        var q: UInt32

        // Whether the frame's data is in the payload (t=d or no t key) rather than in a file, a
        // temporary file or shared memory.
        var sendsDataDirectly: Bool

        // Whether more chunks of the frame's data follow this command: m is nonzero and the data
        // is sent directly. As for an image, kitty ignores m when the data is in a file, a
        // temporary file or shared memory.
        var expectsMoreChunks: Bool

        // The keys that say how the frame's data is sent, read as a transmission's: the format,
        // the medium, the size (s and v), S, O and the compression. The frame's data is read and
        // decoded as an image's is.
        var transmission: ImageTransmission

        fileprivate init(_ keys: KittyGraphicsKeys) {
            identifier = keys.i
            number = keys.I
            placement = keys.p
            q = keys.q
            x = keys.x
            y = keys.y
            s = keys.s
            v = keys.v
            c = keys.c
            r = keys.r
            z = keys.z
            sendsDataDirectly = keys.t != UInt8(ascii: "f") && keys.t != UInt8(ascii: "t") && keys.t != UInt8(ascii: "s")
            expectsMoreChunks = keys.m != 0 && sendsDataDirectly
            blendMode = keys.X
            Y = keys.Y
            format = keys.f
            compressed = keys.o == UInt8(ascii: "z")
            size = keys.S
            transmission = ImageTransmission(keys)
        }
    }

    struct AnimationFrameComposition {

        var c: UInt32
        var r: UInt32
        var x: UInt32
        var y: UInt32
        var w: UInt32
        var h: UInt32
        var X: UInt32
        var Y: UInt32
        // How the source is drawn over the destination: 0 alpha blends, and kitty overwrites for
        // any other value, so every value is accepted.
        var composeMode: UInt32  // C
        var identifier: UInt32  // i
        var number: UInt32  // I
        var placement: UInt32  // p
        var q: UInt32

        fileprivate init(_ keys: KittyGraphicsKeys) {
            identifier = keys.i
            number = keys.I
            placement = keys.p
            q = keys.q
            c = keys.c
            r = keys.r
            x = keys.x
            y = keys.y
            w = keys.w
            h = keys.h
            X = keys.X
            Y = keys.Y
            composeMode = keys.C
        }
    }

    struct AnimationControl {
        // The animation state to set: 1 stops the animation, 2 runs it while waiting for more
        // frames, 3 runs it, and 0 leaves it as it is. kitty accepts every value; one above 3
        // does not change the state.
        var animationState: UInt32  // s
        var r: UInt32
        var z: Int32
        var c: UInt32
        var v: UInt32
        var identifier: UInt32  // i
        var number: UInt32  // I
        var placement: UInt32  // p
        var q: UInt32

        fileprivate init(_ keys: KittyGraphicsKeys) {
            number = keys.I
            placement = keys.p
            q = keys.q
            animationState = keys.s
            r = keys.r
            z = keys.z
            c = keys.c
            v = keys.v
            identifier = keys.i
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
        // The frame number, for d=f and d=F.
        var r: UInt32  // r
        var q: UInt32

        fileprivate init(_ keys: KittyGraphicsKeys) {
            q = keys.q
            r = keys.r
            // kitty treats a delete with no d key as d=a.
            d = keys.d != 0 ? String(UnicodeScalar(keys.d)) : "a"
            imageId = keys.i
            placementId = keys.p
            I = keys.I
            x = keys.x
            y = keys.y
            z = keys.z
        }
    }

    // `string` is the APC after its "G". Returns nil for a command kitty's parser drops.
    @objc(initWithAPCString:)
    init?(_ string: String) {
        var string = string
        let parsed = string.withUTF8 { bytes -> (KittyGraphicsKeys, String)? in
            guard let (keys, range) = KittyGraphicsKeys.parse(bytes) else {
                return nil
            }
            return (keys, String(decoding: UnsafeBufferPointer(rebasing: bytes[range]), as: UTF8.self))
        }
        guard let (keys, payload) = parsed else {
            return nil
        }
        let action: Action =
            switch keys.a {
            case UInt8(ascii: "f"): .animationFrame
            case UInt8(ascii: "q"): .query
            case UInt8(ascii: "T"): .transmitAndDisplay
            case UInt8(ascii: "p"): .put
            case UInt8(ascii: "d"): .delete
            case UInt8(ascii: "a"): .controlAnimation
            case UInt8(ascii: "c"): .compose
            default: .transmit  // a=t, or no a key
            }
        self.action = action
        self.hasActionKey = keys.a != 0

        let category: Category =
            switch action {
            case .animationFrame:
                Category.animationFrameLoading(AnimationFrameLoading(keys))
            case .query where keys.e != 0:
                Category.featureQuery(FeatureQuery(keys))
            case .query, .transmit:
                Category.imageTransmission(ImageTransmission(keys))
            case .transmitAndDisplay:
                Category.transmitAndDisplay(ImageTransmission(keys), ImageDisplay(keys))
            case .put:
                Category.imageDisplay(ImageDisplay(keys))
            case .delete:
                Category.deleteImage(DeleteImage(keys))
            case .controlAnimation:
                Category.animationControl(AnimationControl(keys))
            case .compose:
                Category.animationFrameComposition(AnimationFrameComposition(keys))
            }
        self.category = category
        self.payload = payload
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
