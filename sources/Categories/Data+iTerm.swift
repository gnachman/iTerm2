//
//  Data+iTerm.swift
//  iTerm2
//
//  Created by George Nachman on 6/5/25.
//

extension Data {
    var lossyString: String {
        return String(decoding: self, as: UTF8.self)
    }
}

@objc extension NSData {
    // The bytes decoded as UTF-8, with each sequence that is not valid UTF-8 replaced by U+FFFD
    // REPLACEMENT CHARACTER. Unlike -[NSString initWithData:encoding:], this never fails.
    @objc(it_lossyUTF8String)
    var it_lossyUTF8String: String {
        return (self as Data).lossyString
    }
}

extension Data {
    func nonEmptyBase64EncodedString() -> String {
        if isEmpty {
            return "="
        }
        return base64EncodedString()
    }
}

extension Data {
    func last(_ n: Int) -> Data {
        if count < n {
            return self
        }
        let i = count - n
        return self[i...]
    }

    var semiVerboseDescription: String {
        if count > 32 {
            return self[..<16].semiVerboseDescription + "…" + self.last(16).semiVerboseDescription
        }
        if let string = String(data: self, encoding: .utf8) {
            let safe = (string as NSString).escapingControlCharactersAndBackslash()
            return "“\(safe)”"
        }
        return (self as NSData).it_hexEncoded()
    }
}

// Big-endian fixed-width integer framing moved to Data+BigEndian.swift so it can be
// shared with the standalone Companion Xcode project (which does not compile this file).

extension Data {
    func chunks(of size: Int) -> [SubData] {
        var result: [SubData] = []
        result.reserveCapacity(count / size + 1)

        var index = 0

        while index < count {
            let end = Swift.min(index + size, count)
            let range = index..<end
            result.append(SubData(data: self, range: range))
            index = end
        }

        return result
    }
}
