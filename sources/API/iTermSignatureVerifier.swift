//
//  iTermSignatureVerifier.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/27/18.
//

import CryptoKit
import Foundation
import Security

@objc(iTermSignatureVerifierErrorCode)
enum iTermSignatureVerifierErrorCode: Int {
    case badPublicKeyError
    case base64Error
    case fileNotFound
    case readError
    case internalError
    case signatureVerificationFailedError
    case signatureDoesNotMatchError
}

// Usage Guide
// -----------
// First, create a key pair. Do this once. Use a 4096 bit key because this doesn't have to be fast
// but the signatures might need to be validated for a long time. NIST suggests at least 2048 bits
// for RSA signatures: https://csrc.nist.gov/publications/detail/sp/800-131a/rev-1/final
//    openssl genrsa -des3 -out rsa_priv.pem 4096
//    openssl rsa -in rsa_priv.pem -outform PEM -pubout -out rsa_pub.pem
//
// To create a base-64 encoded signature:
//    openssl dgst -sha256 -sign rsa_priv.pem $FILENAME_TO_SIGN | openssl enc -base64 > $BASE64_SIGNATURE_FILENAME
//
// To verify (same thing this class does):
//    openssl base64 -d -in $BASE64_SIGNATURE_FILENAME -out /tmp/sig.bin
//    openssl dgst -sha256 -verify rsa_pub.pem -signature /tmp/sig.bin $FILENAME_TO_VERIFY
//
// To verify in code:
//    if let error = iTermSignatureVerifier.validateFileURL(URL(fileURLWithPath: "/path/to/file/to/validate"),
//                                                          withEncodedSignature: "base64 signature here",
//                                                          publicKey: "-----BEGIN PUBLIC KEY-----\n...") {
//        DLog("Validation failed: \(error.localizedDescription)")
//    } else {
//        DLog("lgtm")
//    }
@objc(iTermSignatureVerifier)
class iTermSignatureVerifier: NSObject {
    private static let errorDomain = "com.iterm2.signature-verifier"

    private let publicKey: SecKey

    // Fails when the data is not an RSA public key.
    private init?(publicKeyData: Data) {
        let options: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic
        ]
        // SWIFT-MIGRATION-UNSAFE(system): SecKeyCreateWithData's out-parameter holds an Unmanaged CFError, so the variable it fills must have that type.
        var unmanagedError: Unmanaged<CFError>?
        // SWIFT-MIGRATION-UNSAFE(system): SecKeyCreateWithData reports its error through a CFErrorRef out-parameter, and Security has no Swift form that throws instead.
        let key = SecKeyCreateWithData(publicKeyData as CFData, options as CFDictionary, &unmanagedError)
        let error = unmanagedError?.takeRetainedValue()
        guard let key, error == nil else {
            return nil
        }
        publicKey = key
        super.init()
    }

    // Checks if a file matches an RSA signature and public key. Uses SHA-256 for the digest.
    //
    // url: URL of file to validate
    // encodedSignature: base64-encoded signature
    // encodedPublicKey: PEM-encoded public key (starts with "-----BEGIN PUBLIC KEY-----")
    //
    // Returns: nil on success or an error if the file could not be validated.
    // A nil URL is reported as a file that was not found. A nil signature or
    // public key is a programming error and stops the app.
    @objc(validateFileURL:withEncodedSignature:publicKey:)
    class func validateFileURL(_ url: URL?,
                               withEncodedSignature encodedSignature: String?,
                               publicKey encodedPublicKey: String?) -> Error? {
        guard let publicKeyData = derKeyData(fromPEMString: encodedPublicKey) else {
            return error(.badPublicKeyError, "Invalid public key format")
        }
        guard let verifier = iTermSignatureVerifier(publicKeyData: publicKeyData) else {
            return error(.badPublicKeyError, "Could not initialize verifier. Bad public key?")
        }
        return verifier.validateFileURL(url, withEncodedSignature: encodedSignature)
    }

    private class func error(_ code: iTermSignatureVerifierErrorCode, _ description: String) -> NSError {
        return NSError(domain: errorDomain,
                       code: code.rawValue,
                       userInfo: [NSLocalizedDescriptionKey: description])
    }

    // Throws the NSError to report when the file cannot be opened or read.
    private func sha256DigestOfFile(at url: URL?) throws -> Data {
        guard let url, let stream = InputStream(url: url) else {
            throw Self.error(.fileNotFound, "File not found")
        }
        stream.open()
        guard stream.streamStatus == .open else {
            throw Self.error(.fileNotFound, "File not found")
        }

        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 4096)
        var count = 0
        repeat {
            // SWIFT-MIGRATION-UNSAFE(system): InputStream's read(_:maxLength:) fills a caller's buffer through a pointer, and Foundation has no stream read that returns a value instead.
            count = stream.read(&buffer, maxLength: buffer.count)
            if count > 0 {
                hasher.update(data: buffer[0..<count])
            }
        } while count > 0
        stream.close()
        if count < 0 {
            throw Self.error(.readError, "Could not read input file")
        }
        return Data(hasher.finalize())
    }

    private func validateFileURL(_ url: URL?, withEncodedSignature encodedSignature: String?) -> Error? {
        guard let encodedSignature else {
            it_fatalError("iTermSignatureVerifier was given a nil signature")
        }
        let strippedSignature = encodedSignature.trimmingCharacters(in: .whitespacesAndNewlines)
        // NSData's base64 decoder is used because Data's rejects some
        // malformed input that NSData's accepts and accepts some that it
        // rejects: NSData refuses a padding character after a full final
        // group and a character after the padding, both of which Data
        // accepts.
        guard let signature = NSData(base64Encoded: strippedSignature, options: []) as Data? else {
            return Self.error(.base64Error, "Could not base-64 decode signature")
        }

        let digest: Data
        do {
            digest = try sha256DigestOfFile(at: url)
        } catch {
            return error
        }

        // The reason for a failure is not reported, so no error is requested.
        let ok = SecKeyVerifySignature(publicKey,
                                       .rsaSignatureDigestPKCS1v15SHA256,
                                       digest as CFData,
                                       signature as CFData,
                                       nil)
        if !ok {
            return Self.error(.signatureDoesNotMatchError,
                              "RSA signature does not match. Data does not match signature or wrong public key.")
        }
        return nil
    }

    // Returns the key data in a PEM string, or the whole string decoded as
    // base64 if it does not contain both the header and the footer.
    // Characters that are not base64 are ignored.
    private class func derKeyData(fromPEMString pemString: String?) -> Data? {
        guard let pemString else {
            it_fatalError("iTermSignatureVerifier was given a nil public key")
        }
        let header = "-----BEGIN PUBLIC KEY-----"
        let footer = "-----END PUBLIC KEY-----"
        var keyString = pemString

        // The range arithmetic is in UTF-16 code units, so the search is
        // made on the NSString.
        let pem = pemString as NSString
        if pem.contains(header) && pem.contains(footer) {
            let start = pem.range(of: header)
            let end = pem.range(of: footer)
            let location = NSMaxRange(start)
            // Both locations are between 0 and the string's length, so the
            // subtraction cannot overflow. A footer before the header gives
            // a negative length, and substring(with:) then raises an
            // exception that stops the app.
            let length = end.location - location
            keyString = pem.substring(with: NSRange(location: location, length: length))
        }

        keyString = keyString.trimmingCharacters(in: .whitespacesAndNewlines)

        // NSData's base64 decoder is used because Data's, given the same
        // option, accepts or rejects different malformed input: NSData
        // refuses a padding character after a full final group and keeps
        // decoding after padding in the middle, where Data does the
        // opposite.
        return NSData(base64Encoded: keyString, options: .ignoreUnknownCharacters) as Data?
    }
}
