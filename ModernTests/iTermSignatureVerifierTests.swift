//
//  iTermSignatureVerifierTests.swift
//  ModernTests
//
//  Characterization tests for iTermSignatureVerifier, which checks that a
//  file matches a base64 RSA PKCS #1 v1.5 signature of its SHA-256 digest
//  under a PEM public key, returning nil on success and otherwise an error
//  in its own domain whose code says which step failed. The keys and
//  signatures below were made once with openssl for these tests:
//      openssl genrsa -out k.pem 2048
//      openssl rsa -in k.pem -pubout -out kpub.pem
//      openssl dgst -sha256 -sign k.pem content.txt | openssl enc -base64 -A
//  where content.txt holds `content` below.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

final class iTermSignatureVerifierTests: XCTestCase {
    private let domain = "com.iterm2.signature-verifier"
    private let content = "The quick brown fox jumps over the lazy dog.\n"

    private let publicKey = """
        -----BEGIN PUBLIC KEY-----
        MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA04hxgaxc8tyKGPOrxQsY
        XT+hLgt00QOccg5DaYE90SklZ9Dcdxb6q/l7Fm3hLVWCdQdKBzdZ7SFhZjM+l7tG
        19zK7s82rHNi0CmZ0pxCLv3Drec5rf/01pLxuhoJqSvK7X/s9c4ldXdUcEx+eS5D
        IE2XM+nfaOMD1vTu6AgMV20pMf+OQF+u2s+9RUHfponm2nd2LveWVlaCXmonUoRr
        GRhJP3fySOzoeQ2T2gPqz7mzxyA0etO1+3CoX7kdXblE3V5lkpLaXPvJihrxRe4Q
        BcHbGzSypxw3doB4hC+2doU5YW3F6twLFHuC5gHkjTL6crFfIlrz2qFj/ietWjB1
        iQIDAQAB
        -----END PUBLIC KEY-----

        """

    // The same key's base64 body with no PEM header or footer.
    private var publicKeyBody: String {
        return publicKey
            .components(separatedBy: "\n")
            .filter { !$0.hasPrefix("-----") }
            .joined(separator: "\n")
    }

    private let otherPublicKey = """
        -----BEGIN PUBLIC KEY-----
        MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAvKXnXj4E963Mz0JC7JhP
        1z7mJ3jv4VA221EG4hUT4C50bXech09+sWLMkvdYOigvdtrwq2y7YZ081B4Sh6iB
        xp2EvR4UTDHVzVjp5dQDVh4efvnIHM+J6lvqi2OwVNDdGjsZDZMqfOhq6UY/IV/W
        V0OdcJdB4Xn2lg3qFVpyRwL9zP7tXNG8N+fD1ffWvm0DggToDa0NOfUcftxgNBDK
        x6QtukB5AEwlD7yvytaFoHBQoy8PeXRTa2bk4KbXGEXq3SL3u1OTqpL71BGtTVJY
        E4dnN8ER8X+hjWKQq6rTsIRoQqBfSRtq28zrRCtzd/4Y4DzJDTa6tlsqf+/TtYRq
        +wIDAQAB
        -----END PUBLIC KEY-----
        """

    // A 3072-bit key, whose signatures fill their last base64 group, so
    // they end with no padding.
    private let publicKey3072 = """
        -----BEGIN PUBLIC KEY-----
        MIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEApzO4/B6ZQi5LDdQ4ktb2
        hNR8+oBxZLXNuKs0iy9RPEyFD3BXX7TKSsEtfPJoe9KXM7Xfr81gcbOKU+GcbwJ3
        +m1tCggI7EjQYm9G2s/1sTlc6zoMQxCvUDW+ladUTJfu4D9UnbVvbFxD9vsKOZV8
        t0Fc6cRToN79KYZKVOgTjo4TjfA1LM6hVkOumZY0ANTWfWAo6RKE07hBRKcW79fI
        ZsNHbCwT084dqjbio4avvMQkzOE+nvikNZsoIHXBntK0Uc3RVBzfyee4Mop64im5
        f2Epyro5x33q3IWfAKTFC+7X+UpdBxF17qTr2LU4R38fQEeSWED+Ky+mmXEqA2id
        n+dI26VJRZjRxV08Vr2R33uDLR05P2uYNwuxdwTD2Kf6EOVQMrXgahF0UMgrUWsn
        376b/y4cNXi8iuCvbUIlCXIRR1we/F7n2hh/85H/xXOxzAGSlRKnxsKdgwA0LdQU
        cURRePOPMDT8MmJZAZPo5d8PmA0eH1HPxCRGpMQRcdZfAgMBAAE=
        -----END PUBLIC KEY-----
        """

    // The signature of content made with the private half of publicKey3072.
    private let signature3072 = "NUm69d38U4EHRP3E2ssNl7LfGwx78+J+O3v1531OAkADBY8r4YYaQjbSnJwBj72gO44g5ebBJfNzQrA+2E+qezD+AlgQsEzN/9pAWkaTJYwtp+sCE4SGsrTxIS3sHtA44Pd0aos/JFCSud9uxLnY5yLVK74kW535lpTD2xUuquREbKJANmltw1zEb4z4Qlhkh9dHhemaa7Uhwfols6px2bJ7vIZT/jhdS5goNcOPElO6mNaWNWO2tfCDf1+IHMo+xwdcdlbZy9QS4q8pr9s6FV7x6m2EIC+ReoU73Daxv5gJruFKr4D/aWNE4aYKxfSAqugE4Lt8YjNpDW5CKrSsyUs3TcDC2mnw1PEIwpV078SNF657ekk622JXpV2cIkSs9/xBRx7RXCMsWuEXvmPQ0rZa4vAlHb8aC6vdgRBf7FvYIyxwHlDQ0k3GZU8vKRKV79j/yj1CsHszc4+go7FhYV1JWgK+BmpIdk2Nxq1o6UDqkWmHoyFXpHNYu1r4rQJY"

    // The signature of content made with the private half of publicKey.
    private let signature = "K+3O82u/1Noo12oaOgJorKvjv0MUH0UlVFy50ucZZYL4m7irw7W67PImDYN9Ujte/AKrjeH4K/JYxgyaO/sKBqF/NP/LwbMOe/Q3nbRAjcDzCt1ljpLdaV+j2wFKMXCr2efEc643WmZ17GrCkjA4cyT8btYxqjFAYCPKwRGXIGg4UBV1ytypofN+QoQ0T3xOkxPivC7jMm/2+QVXivJqfRqN4CzUfhejYIsLClq7+zySzfR84HANd17EIF0Zlu50drOkFxxSQ6lJf0la0Pcv+uVOefEf5YeIY6Nd9X9phYg5RBB8bmFZS6KScprUFLiLhWN2jptcXkUu4MHNqBgbpA=="

    // The signature of content made with the private half of otherPublicKey.
    private let otherSignature = "UUglfPQ37EGgzM+x7Xvk2zWYu8c96XZEYn3T9XOArX2pHILyW2eJt/9nmtAFf35fwf9KJ5MUKWuZeJeOyV/Ghlw+eUrRIss9YXgOlwnlFQzmWmLmh+LxsYFJkBed8iQ+rl4m3CzXowRvXLfpm2Y8n8UhUFywsGanAqtIgSD4FmtcGDgEPP/cBbsiJ1upDIuFhPQQsRx5iXFpSx5O6ysLC+uFj6Di+mUDyk4vFb2iqInNZ9s3v4CXFgHB/4Jpa29lNDDZEt7LI/y0hLT28RXpNJokUHHwEprqGyHmGBm8Oq9oHb5KP1rQfvLwOt0QSSiRUpNAmKtb/gFtgTpd7byA9Q=="

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("iTermSignatureVerifierTests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func file(_ text: String, name: String = "content.txt") throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    // Swift sees the method's NSError result as an Error.
    private func assertError(_ result: Error?,
                             code: Int,
                             description: String,
                             file: StaticString = #filePath,
                             line: UInt = #line) {
        guard let error = result as NSError? else {
            XCTFail("Expected an error with code \(code)", file: file, line: line)
            return
        }
        XCTAssertEqual(error.domain, domain, file: file, line: line)
        XCTAssertEqual(error.code, code, file: file, line: line)
        XCTAssertEqual(error.userInfo as NSDictionary,
                       [NSLocalizedDescriptionKey: description] as NSDictionary,
                       file: file,
                       line: line)
    }

    // MARK: - The runtime interface

    func testClassMethodAndEncoding() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermSignatureVerifier"))
        XCTAssertTrue(cls is NSObject.Type)
        let method = try XCTUnwrap(class_getClassMethod(cls, NSSelectorFromString("validateFileURL:withEncodedSignature:publicKey:")))
        XCTAssertEqual(String(cString: try XCTUnwrap(method_getTypeEncoding(method))), "@40@0:8@16@24@32")
    }

    func testErrorCodeValues() {
        XCTAssertEqual(iTermSignatureVerifierErrorCode.badPublicKeyError.rawValue, 0)
        XCTAssertEqual(iTermSignatureVerifierErrorCode.base64Error.rawValue, 1)
        XCTAssertEqual(iTermSignatureVerifierErrorCode.fileNotFound.rawValue, 2)
        XCTAssertEqual(iTermSignatureVerifierErrorCode.readError.rawValue, 3)
        XCTAssertEqual(iTermSignatureVerifierErrorCode.internalError.rawValue, 4)
        XCTAssertEqual(iTermSignatureVerifierErrorCode.signatureVerificationFailedError.rawValue, 5)
        XCTAssertEqual(iTermSignatureVerifierErrorCode.signatureDoesNotMatchError.rawValue, 6)
    }

    // MARK: - Success

    func testAMatchingSignatureGivesNoError() throws {
        let url = try file(content)
        XCTAssertNil(iTermSignatureVerifier.validateFileURL(url, withEncodedSignature: signature, publicKey: publicKey))
    }

    func testWhitespaceAroundTheSignatureIsIgnored() throws {
        let url = try file(content)
        XCTAssertNil(iTermSignatureVerifier.validateFileURL(url,
                                                            withEncodedSignature: " \n\t" + signature + "\n\n ",
                                                            publicKey: publicKey))
    }

    func testAKeyWithoutItsPEMHeaderAndFooterIsAccepted() throws {
        let url = try file(content)
        XCTAssertNil(iTermSignatureVerifier.validateFileURL(url, withEncodedSignature: signature, publicKey: publicKeyBody))
    }

    func testTextAroundThePEMBlockIsIgnored() throws {
        let url = try file(content)
        let key = "not base64 at all: ***\n" + publicKey + "trailing !!! text"
        XCTAssertNil(iTermSignatureVerifier.validateFileURL(url, withEncodedSignature: signature, publicKey: key))
    }

    func testUnknownCharactersInTheKeyAreIgnored() throws {
        let url = try file(content)
        let key = publicKeyBody.replacingOccurrences(of: "\n", with: "*\n#")
        XCTAssertNil(iTermSignatureVerifier.validateFileURL(url, withEncodedSignature: signature, publicKey: key))
    }

    func testAFileLongerThanOneReadIsDigestedWhole() throws {
        // The file is read 4096 bytes at a time. Its signature covers all
        // 10,000 bytes, and changing the last byte breaks the match.
        let digits = String(repeating: "0123456789", count: 1000)
        let longSignature = "m+yqTWCW8HsJrmFxR7R1U+E6A+AnFcv+Q93zsGsWHhCKhRqHSO0Qhco2KP4usy3QpV3qZLn7RpHqDaukI+XWudEzPV5aWXgVwC0aMOr1sNcPZUwIqQU/fPMPfUouauTD4QRSOAxVF/QZMXaiqogf/jOClG5OitKVJ1JwWGq3gu7Km466Da5yT+8vQFDYhkPRjJrrz6+mVrSOUlqprk2+LRWcDTeS91bkg8YArTb+rp2B5ConjufOIjFZk+LG4RmAEFc7gxtvEpujWe02SKl0JXOn0x7/qTnxwLc9oE8UKuBVDWD6Ac1JLc2V9ElqVkEQVEc2V/uwWNRAs0vsMx4HWg=="
        let long = try file(digits, name: "long.txt")
        XCTAssertNil(iTermSignatureVerifier.validateFileURL(long, withEncodedSignature: longSignature, publicKey: publicKey))
        let changed = try file(String(digits.dropLast()) + "8", name: "changed.txt")
        assertError(iTermSignatureVerifier.validateFileURL(changed, withEncodedSignature: longSignature, publicKey: publicKey),
                    code: 6,
                    description: "RSA signature does not match. Data does not match signature or wrong public key.")
    }

    // MARK: - Failures

    func testAModifiedFileDoesNotMatch() throws {
        let url = try file(content + " ")
        assertError(iTermSignatureVerifier.validateFileURL(url, withEncodedSignature: signature, publicKey: publicKey),
                    code: 6,
                    description: "RSA signature does not match. Data does not match signature or wrong public key.")
    }

    func testAnotherKeysSignatureDoesNotMatch() throws {
        let url = try file(content)
        assertError(iTermSignatureVerifier.validateFileURL(url, withEncodedSignature: otherSignature, publicKey: publicKey),
                    code: 6,
                    description: "RSA signature does not match. Data does not match signature or wrong public key.")
        XCTAssertNil(iTermSignatureVerifier.validateFileURL(url, withEncodedSignature: otherSignature, publicKey: otherPublicKey))
    }

    func testAnEmptySignatureDoesNotMatch() throws {
        let url = try file(content)
        assertError(iTermSignatureVerifier.validateFileURL(url, withEncodedSignature: "  ", publicKey: publicKey),
                    code: 6,
                    description: "RSA signature does not match. Data does not match signature or wrong public key.")
    }

    func testASignatureThatIsNotBase64IsABase64Error() throws {
        let url = try file(content)
        assertError(iTermSignatureVerifier.validateFileURL(url, withEncodedSignature: "!!!!", publicKey: publicKey),
                    code: 1,
                    description: "Could not base-64 decode signature")
    }

    func testABadSignatureIsReportedBeforeAMissingFile() {
        let missing = directory.appendingPathComponent("missing.txt")
        assertError(iTermSignatureVerifier.validateFileURL(missing, withEncodedSignature: "a b c", publicKey: publicKey),
                    code: 1,
                    description: "Could not base-64 decode signature")
    }

    func testAMissingFileIsFileNotFound() {
        let missing = directory.appendingPathComponent("missing.txt")
        assertError(iTermSignatureVerifier.validateFileURL(missing, withEncodedSignature: signature, publicKey: publicKey),
                    code: 2,
                    description: "File not found")
    }

    func testANilURLIsFileNotFound() {
        assertError(iTermSignatureVerifier.validateFileURL(nil, withEncodedSignature: signature, publicKey: publicKey),
                    code: 2,
                    description: "File not found")
    }

    func testADirectoryIsAReadError() {
        assertError(iTermSignatureVerifier.validateFileURL(directory, withEncodedSignature: signature, publicKey: publicKey),
                    code: 3,
                    description: "Could not read input file")
    }

    func testAKeyThatIsNotBase64IsAnInvalidFormat() throws {
        let url = try file(content)
        assertError(iTermSignatureVerifier.validateFileURL(url, withEncodedSignature: signature, publicKey: "abc"),
                    code: 0,
                    description: "Invalid public key format")
    }

    func testAKeyThatIsBase64ButNotAKeyCannotMakeAVerifier() throws {
        let url = try file(content)
        assertError(iTermSignatureVerifier.validateFileURL(url, withEncodedSignature: signature, publicKey: "AAAA"),
                    code: 0,
                    description: "Could not initialize verifier. Bad public key?")
    }

    func testAnEmptyKeyCannotMakeAVerifier() throws {
        let url = try file(content)
        assertError(iTermSignatureVerifier.validateFileURL(url, withEncodedSignature: signature, publicKey: ""),
                    code: 0,
                    description: "Could not initialize verifier. Bad public key?")
    }

    func testABadKeyIsReportedBeforeABadSignatureOrAMissingFile() {
        assertError(iTermSignatureVerifier.validateFileURL(nil, withEncodedSignature: "!!!!", publicKey: "abc"),
                    code: 0,
                    description: "Invalid public key format")
    }

    func testAHeaderWithoutAFooterIsDecodedAsAWholeAndFails() throws {
        // Without both markers the whole string is decoded, ignoring
        // characters that are not base64, so the header's letters become
        // part of the key data.
        let url = try file(content)
        let key = publicKey.replacingOccurrences(of: "-----END PUBLIC KEY-----", with: "")
        assertError(iTermSignatureVerifier.validateFileURL(url, withEncodedSignature: signature, publicKey: key),
                    code: 0,
                    description: "Invalid public key format")
    }

    // MARK: - Malformed base64, decoded as NSData decodes it

    func testAPaddingCharacterAfterAFullFinalGroupIsABase64Error() throws {
        let url = try file(content)
        XCTAssertNil(iTermSignatureVerifier.validateFileURL(url, withEncodedSignature: signature3072, publicKey: publicKey3072))
        assertError(iTermSignatureVerifier.validateFileURL(url,
                                                           withEncodedSignature: signature3072 + "=",
                                                           publicKey: publicKey3072),
                    code: 1,
                    description: "Could not base-64 decode signature")
    }

    func testACharacterAfterThePaddingIsABase64Error() throws {
        // The signature ends "A==" and becomes "A=A".
        let url = try file(content)
        assertError(iTermSignatureVerifier.validateFileURL(url,
                                                           withEncodedSignature: String(signature.dropLast()) + "A",
                                                           publicKey: publicKey),
                    code: 1,
                    description: "Could not base-64 decode signature")
    }

    func testAPaddingCharacterAfterTheKeysFullFinalGroupIsAnInvalidFormat() throws {
        // The key's base64 body is 392 characters, a whole number of groups
        // with no padding, so a padding character after it is malformed.
        let url = try file(content)
        let key = publicKey.replacingOccurrences(of: "iQIDAQAB\n", with: "iQIDAQAB=\n")
        XCTAssertNotEqual(key, publicKey)
        assertError(iTermSignatureVerifier.validateFileURL(url, withEncodedSignature: signature, publicKey: key),
                    code: 0,
                    description: "Invalid public key format")
    }

    func testAKeyOfOnlyUnknownCharactersCannotMakeAVerifier() throws {
        let url = try file(content)
        assertError(iTermSignatureVerifier.validateFileURL(url, withEncodedSignature: signature, publicKey: "***"),
                    code: 0,
                    description: "Could not initialize verifier. Bad public key?")
        let pem = "-----BEGIN PUBLIC KEY-----\n***\n-----END PUBLIC KEY-----\n"
        assertError(iTermSignatureVerifier.validateFileURL(url, withEncodedSignature: signature, publicKey: pem),
                    code: 0,
                    description: "Could not initialize verifier. Bad public key?")
    }
}
