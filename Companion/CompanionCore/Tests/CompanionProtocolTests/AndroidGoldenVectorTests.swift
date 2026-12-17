//
//  AndroidGoldenVectorTests.swift
//  CompanionCore
//
//  Golden vectors that pin the Android client (Companion/Android) to this
//  package's Swift implementation. The Kotlin tests read the same JSON file, so
//  a change on either side that alters an output fails one of the two suites.
//
//  To regenerate after an intentional change:
//      REGENERATE_ANDROID_GOLDENS=1 swift test --filter AndroidGoldenVectorTests
//  then run the Kotlin tests: (cd Companion/Android && ./gradlew :core:test)
//

import CryptoKit
import Foundation
import XCTest
@testable import CompanionProtocol

final class AndroidGoldenVectorTests: XCTestCase {
    private static var goldenURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // CompanionProtocolTests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // CompanionCore
            .deletingLastPathComponent()  // Companion
            .appendingPathComponent("Android/core/src/test/resources/golden/protocol-vectors.json")
    }

    private func hex(_ data: Data) -> String { data.hexEncodedString() }

    private func bytes(_ count: Int, seed: UInt8) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: Int(seed) &+ $0 &* 7) })
    }

    private func encodeSorted<T: Encodable>(_ value: T) throws -> String {
        let encoder = WireCoding.makeEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    private func makeVectors() throws -> [String: Any] {
        var canonical = [[String: Any]]()
        for (domain, fields) in [("test", [Data([1, 2]), Data("hi".utf8)]),
                                 ("iterm2-room", [bytes(32, seed: 3), Data("pid".utf8)]),
                                 ("empty", [Data(), Data()])] {
            canonical.append(["domain": domain,
                              "fields": fields.map(hex),
                              "encoded": hex(CanonicalEncoding.encode(domain: domain, fields))])
        }

        var sas = [[String: Any]]()
        for seed in [0, 1, 77, 200, 255] as [UInt8] {
            let h = bytes(32, seed: seed)
            sas.append(["handshakeHash": hex(h), "code": PairingSAS.code(handshakeHash: h)])
        }

        var rooms = [[String: Any]]()
        for (seed, pid) in [(UInt8(9), "f7c2a1b9"), (UInt8(100), "companion"), (UInt8(42), "ünïcode-pid")] {
            let rs = bytes(32, seed: seed)
            rooms.append(["rs": hex(rs), "pid": pid,
                          "roomName": RelayRoom.name(responderStaticPublicKey: rs, pairingID: pid),
                          "bucket": RelayRoom.bucket(responderStaticPublicKey: rs, pairingID: pid)])
        }

        var joins = [[String: Any]]()
        for seed in [5, 150] as [UInt8] {
            let secret = bytes(32, seed: seed)
            let nonce = bytes(16, seed: seed &+ 1)
            let room = RelayRoom.name(responderStaticPublicKey: bytes(32, seed: seed &+ 2), pairingID: "pid")
            let origin = "https://relay.example.com"
            let transcript = RelayJoin.transcript(role: .phone, nonce: nonce, roomName: room, origin: origin)
            let signature = try RelayJoin.signingKey(roomSecret: secret).signature(for: transcript)
            joins.append(["roomSecret": hex(secret),
                          "verifier": hex(RelayJoin.verifier(roomSecret: secret)),
                          "nonce": hex(nonce),
                          "roomName": room,
                          "origin": origin,
                          "phoneTranscript": hex(transcript),
                          "macTranscript": hex(RelayJoin.transcript(role: .mac, nonce: nonce,
                                                                    roomName: room, origin: origin)),
                          "deleteTranscript": hex(RelayJoin.deleteTranscript(challenge: nonce,
                                                                             roomName: room, origin: origin)),
                          "phoneSignature": hex(signature)])
        }

        let key = bytes(32, seed: 11).base64URLEncodedString()
        let prefix = "iterm2://pair?proto=\(PairingCode.supportedProtocol)&rs=\(key)&pid=f7c2a1b9"
        let pairingInputs = [
            "\(prefix)&v=1&relay=https://relay.example.com",
            "\(prefix)&v=1&relay=https://Relay.Example.com:8443/",
            "\(prefix)&v=1",
            "\(prefix)&v=2&resolver=https://resolver.example.com/shardmap.json",
            "\(prefix)&v=2&resolver=https://resolver.example.com:444/a/b/",
            "\(prefix)&v=2&relay=https://relay.example.com&resolver=https://r.example.com",
            "\(prefix)&v=1&relay=https%3A%2F%2Frelay.example.com",
            // A registry-style host (an underscore), which java.net.URI won't call a host.
            "\(prefix)&v=1&relay=https://relay_1.example.com",
            "\(prefix)&v=2&resolver=https://shard_map.example.com:8443/map.json",
            "\(prefix)&v=3",
            "iterm2://pair?v=1&proto=Noise_NN&rs=\(key)&pid=x",
            "iterm2://pair?v=1&proto=\(PairingCode.supportedProtocol)&rs=AAAA&pid=x",
            "iterm2://pair?v=1&proto=\(PairingCode.supportedProtocol)&rs=\(key)",
            "iterm2://pair?v=1&proto=\(PairingCode.supportedProtocol)&rs=\(key)&pid=",
            "\(prefix)&v=1&relay=http://relay.example.com",
            "\(prefix)&v=1&relay=https://relay.example.com/path",
            "\(prefix)&v=1&relay=https://user@relay.example.com",
            "\(prefix)&v=2",
            "\(prefix)&v=2&resolver=http://resolver.example.com/",
            "\(prefix)&v=2&resolver=https://resolver.example.com/x?q=1",
            "https://example.com",
            "iterm2://other?v=1",
        ]
        var pairing = [[String: Any]]()
        for input in pairingInputs {
            do {
                let code = try PairingCode.parse(input)
                var entry: [String: Any] = ["input": input,
                                            "rs": hex(code.responderStaticPublicKey),
                                            "pid": code.pairingID,
                                            "version": code.version,
                                            "prologue": hex(code.handshakePrologue())]
                entry["relayOrigin"] = code.relayOrigin ?? NSNull()
                entry["resolverURL"] = code.resolverURL ?? NSNull()
                pairing.append(entry)
            } catch let error as PairingCode.ParseError {
                let name: String
                switch error {
                case .unsupportedVersion: name = "unsupportedVersion"
                case .unsupportedProtocol: name = "unsupportedProtocol"
                case .invalidResponderKey: name = "invalidResponderKey"
                case .malformedURL: name = "malformedURL"
                case .missingPairingID: name = "missingPairingID"
                case .invalidRelay: name = "invalidRelay"
                case .invalidResolver: name = "invalidResolver"
                }
                pairing.append(["input": input, "error": name])
            }
        }

        let admission: [String: Any] = [
            "helloPhone": try encodeSorted(RelayAdmission.Hello(v: 1, role: .phone)),
            "helloPhoneNonDisplacing": try encodeSorted(RelayAdmission.Hello(v: 1, role: .phone, nonDisplacing: true)),
            "proofEmpty": try encodeSorted(RelayAdmission.Proof(ticket: nil, signature: nil)),
            "proofSignature": try encodeSorted(RelayAdmission.Proof(ticket: nil, signature: Data([1, 2, 3, 250]))),
            "proofTicket": try encodeSorted(RelayAdmission.Proof(ticket: "t1", signature: nil)),
            "challenge": try encodeSorted(RelayAdmission.Challenge(nonce: Data([9, 8, 7]))),
            "resultAccepted": try encodeSorted(RelayAdmission.Result.accepted(registrationToken: "tok")),
            "resultRejected": try encodeSorted(RelayAdmission.Result.rejected(error: "signature required")),
        ]

        return ["comment": "Generated by AndroidGoldenVectorTests.swift. Do not edit by hand.",
                "canonical": canonical,
                "sas": sas,
                "rooms": rooms,
                "joins": joins,
                "pairing": pairing,
                "admission": admission,
                "pairingConfirmation": ["accepted": String(decoding: PairingConfirmation.accepted.encoded(), as: UTF8.self),
                                        "rejected": String(decoding: PairingConfirmation.rejected.encoded(), as: UTF8.self)]]
    }

    func testGoldenVectorsMatchSwift() throws {
        let data = try JSONSerialization.data(withJSONObject: try makeVectors(),
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        if ProcessInfo.processInfo.environment["REGENERATE_ANDROID_GOLDENS"] != nil {
            try FileManager.default.createDirectory(at: Self.goldenURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try (data + Data("\n".utf8)).write(to: Self.goldenURL)
            return
        }
        let existing = try Data(contentsOf: Self.goldenURL)
        // Signatures from CryptoKit are randomized, so compare everything else.
        func stripSignatures(_ data: Data) throws -> NSDictionary {
            let object = try JSONSerialization.jsonObject(with: data) as! NSDictionary
            let copy = object.mutableCopy() as! NSMutableDictionary
            copy["joins"] = (object["joins"] as! [NSDictionary]).map { join -> NSDictionary in
                let m = join.mutableCopy() as! NSMutableDictionary
                m.removeObject(forKey: "phoneSignature")
                return m
            }
            return copy
        }
        XCTAssertEqual(try stripSignatures(existing), try stripSignatures(data),
                       "Android golden vectors are stale. Regenerate with REGENERATE_ANDROID_GOLDENS=1.")
    }
}
