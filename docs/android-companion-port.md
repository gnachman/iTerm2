# Porting iTerm2 Buddy to Android

Research notes, December 2026. Nothing has been built yet. Line numbers refer to the tree at the time of writing and will drift.

## Summary

An Android client is feasible, and attestation is not a blocker. Attestation is only an abuse gate on the hosted relay. It is not part of the security model: confidentiality and authenticity come from Noise XK plus the pairing SAS. Android Key Attestation can be verified in the existing Cloudflare Worker without any Google server, in roughly 1 to 2 weeks.

The real cost is volume:

- A Jetpack Compose rewrite of about 16,000 lines of SwiftUI and app logic.
- A faithful Kotlin reimplementation of a wire protocol that is defined only by Swift's synthesized `Codable` output and that changes often.

Rough estimate for one experienced Android engineer: an MVP (pairing, chat, live session view, basic push) in 2.5 to 3 months, and feature parity in 4 to 7 months. After that, every protocol change has to be made in two clients.

## How the system works today

### Pairing

- The Mac shows a QR code: `iterm2://pair?v=1&proto=Noise_XK_25519_ChaChaPoly_BLAKE2s&rs=<mac static pubkey>&pid=…&relay=…` (docs/iterm2-companion-relay-design.md §3). It is parsed in `Companion/CompanionCore/Sources/CompanionProtocol/Pairing/PairingCode.swift`.
- The room name is `SHA256(canonical("iterm2-room",[rs,pid]))` (`Pairing/RelayRoom.swift:25`).
- After the Noise handshake, the user confirms a 6-digit SAS derived from the handshake hash (`Pairing/PairingSAS.swift`).
- The phone mints a `roomSecret` and sends it inside Noise (`case relayRoomSecret(Data)`, `sources/Companion/Shared/CompanionMessages.swift:914`). Both sides derive an Ed25519 join key from it with HKDF label `relay-auth-ed25519` (`Pairing/RelayJoin.swift`). The phone registers only the public verifier with the relay.

### Transport

- Noise_XK_25519_ChaChaPoly_BLAKE2s using vendored noise-c, compiled to a reference-backend subset (`Companion/CompanionCore/Package.swift`, `Sources/CNoise`). The Swift driver is `Sources/CompanionNoise/NoiseHandshake.swift` and `NoiseChannel.swift`, about 500 lines.
- Frames are length-prefixed (`CompanionProtocol/Transport/LengthPrefixedFramer.swift`).
- Application messages are JSON from `JSONEncoder` with millisecond dates (`CompanionProtocol/Wire/WireCoding.swift`).

### Relay

- A Cloudflare Worker with one Durable Object per room: `submodules/iterm2-companion-relay/src/room.js` (896 lines) and `index.js`, configured in `wrangler.jsonc`.
- Both peers connect out over wss.
- Admission is Hello, Challenge, Proof. While pairing, the proof is a ticket. Once the room is established, it is an Ed25519 signature over `(ver, role, nonce, room, origin)` (`room.js:377-412`).
- Shard resolution: `CompanionTransport/ShardHostResolver.swift` and `CompanionProtocol/Sharding/*`.
- Phone-side client: `CompanionTransport/RelayTransport.swift` (707 lines), `RelayWebSocket.swift`, `RelayKeepalive.swift`.

### Push

- A separate push relay, `Companion/PushRelay/src/worker.js`, also hostable under Node (`host/server.js`, `host/apns.js`).
- The phone registers `{token, secretHash, sandbox}` (`worker.js:103`; phone side at `Companion/iTerm2Companion/App/AppModel.swift:4081`).
- The Mac calls `/push` or `/push/mutable` with the secret. The relay checks the hash and forwards to APNs (`deliverToAPNs`, `worker.js:249-269`).
- `/push/mutable` carries no content. It wakes the Notification Service Extension (`Companion/PushService/NotificationService.swift`, `NSEFetcher.swift`), which reconnects to the Mac over relay plus Noise and fetches `messagesSince`.
- The nonce in the payload is sealed under a key derived from `roomSecret` (`CompanionProtocol/CompanionPushNonceCrypto.swift`).
- The Mac stores the phone's token as lowercase hex (`sources/Companion/CompanionPushRegistry.swift:38`).

### Session display

The phone does not run a terminal emulator. The Mac streams HEVC or H.264 video of the session (`CompanionStreamCodec`, `CompanionMessages.swift:214`; `sources/Companion/Shared/CompanionHEVCFraming.swift`), plus PNG history tiles.

### Attestation

- **What is attested:** iOS App Attest (`DCAppAttestService`), wrapped in `CompanionTransport/AppAttest.swift`. There is one fresh Secure Enclave key per pairing, so pairings can't be linked.
- **Phone flow** (`CompanionTransport/RelayAttestationClient.swift`, driven from `AppModel.swift:1969-2018` and `2088-2099`):
  1. `POST /attest/challenge`.
  2. `attestKey(keyId, SHA256(canonical("iterm2-relay-attest",[challenge, relayOrigin])))`.
  3. `POST /attest {challenge, attestationObject}` returns a single-use ticket, which is presented on the WebSocket join.
  4. The later `/register` of the verifier carries an App Attest assertion from the same key.
- **Who verifies it:** only the room relay. `submodules/iterm2-companion-relay/src/appattest.js` checks:
  - the CBOR `fmt == "apple-appattest"`;
  - the chain to Apple's App Attest root (`appleRoot.js`);
  - the nonce extension (OID 1.2.840.113635.100.8.2);
  - the rpIdHash against `H7V7XYVQ7D.com.googlecode.iterm2.companion`;
  - the AAGUID environment.

  Assertions are verified against the pinned P-256 key with a strictly increasing counter (`room.js:523-582`, `611-652`).
- **The Mac never verifies attestation**, and neither does the push relay.
- **What it protects:** abuse only. docs/companion-relay-design.md ("Credentials and gatekeeping") says a relay with attestation disabled is still safe for its users; it is only cheaper to abuse. Every protection must hold with `ATTEST_REQUIRED=false`.
- **Effect on Android today:**
  - The hosted relay sets `ATTEST_REQUIRED: "true"` and fails closed (`wrangler.jsonc`, `room.js:102`). `/attest` accepts only `apple-appattest`, so an Android phone can't make a new pairing on the hosted relay.
  - Established rooms admit by signature and never need attestation again.
  - A self-hosted relay with `ATTEST_REQUIRED=false` would work today; the phone already handles `400 attestation disabled`.
  - The Mac role is admitted unattested (`room.js:395-401`), so an unattested role is an existing pattern.

## What an Android client needs

### Noise XK (easy)

Either build noise-c with the NDK using the same file subset as `Package.swift` and a small JNI wrapper, or use a JVM Noise library checked against cross-implementation test vectors. The supporting crypto (SHA-256, HKDF, HMAC, ChaChaPoly, Ed25519) is available from Tink or BouncyCastle.

### Wire protocol (the main hidden cost)

- There is no schema. The protocol is the synthesized `Codable` output for `CompanionClientMessage` and `CompanionHostMessage`: about 117 cases in `sources/Companion/Shared/CompanionMessages.swift` (1385 lines).
- It also embeds Mac model types from `sources/AITerm/*` (`Message`, `Chat`, `RemoteCommand`, `LLM`; about 2,100 lines, several with custom `init(from:)`). The full list of shared files is in `Companion/tools/generate_companion_project.rb:45-71`.
- Kotlin needs hand-written kotlinx.serialization serializers that match how Swift encodes:
  - enums with associated values: `{"case":{"label":…}}`, with `_0` for unlabeled values;
  - `Data` as base64;
  - `Date` in milliseconds.
- Kotlin Multiplatform can't reuse the Swift code; it would mean a Kotlin reimplementation.
- **Alternative: the official Swift SDK for Android (Swift 6.3, March 2026).**
  - It could compile CompanionCore and the shared `Codable` types unchanged, which removes the risk of the two formats drifting apart.
  - Costs: CryptoKit would become swift-crypto, a Kotlin UI would need JNI bridging, and the toolchain is young.
- Either way, add golden JSON fixtures generated on the Swift side as conformance tests. Protocol versioning already exists (`CompanionProtocolVersion.swift`, `hello(revision:minimumPeer:)`).

### Relay client (medium)

Port `RelayTransport`, the admission handshake, keepalive and backoff, shard-map resolution, and the 421 re-resolve handling (about 2,100 lines in `CompanionTransport`) on top of OkHttp WebSocket. OkHttp sends no `Origin` header by default, and the relay requires one.

### Push (medium; relay changes required)

- Use FCM high-priority data messages instead of APNs. A `FirebaseMessagingService` gets a short execution window to reconnect and fetch, so the Notification Service Extension pattern carries over.
- Push relay changes:
  - add a platform field to `/register`;
  - relax the token check at `worker.js:89-93` (`isHex(token, 32, 256)`), because FCM tokens aren't hex and run past 256 characters once the Mac hex-encodes them;
  - add an FCM HTTP v1 sender beside `deliverToAPNs` in both the Worker and `host/apns.js`.
- FCM requires a Firebase/Google Cloud project and service-account OAuth on the relay.
- On the Mac, check the hex handling in `CompanionPushRegistry` and the `sandbox` semantics.
- Devices without Play services have no FCM. They would need UnifiedPush, or no push.

### Video and session view (moderate)

Decode with MediaCodec. The custom length-prefixed parameter-set blob and the AVCC access units must be converted to csd-0 and Annex-B. HEVC decoding is nearly universal on current phones, and H.264 is the fallback. The touch mapper and key-event code is plain shared logic and can be ported.

### UI and platform features (largest piece)

About 16,000 lines of SwiftUI and app code would be rewritten in Jetpack Compose. The largest files are `AppModel.swift` (5,544 lines) and `Screens/SessionView.swift` (3,037 lines).

| iOS | Android replacement |
|---|---|
| Keychain + App Group | Android Keystore-wrapped storage |
| QR scanning | CameraX with ZXing or ML Kit |
| WhisperKit / CoreML dictation | whisper.cpp or the platform `SpeechRecognizer` |
| MessageUI log email | Share intents |
| Mac alert overlays, keyboard accessory | Rebuilt in Compose |

## Attestation on Android

### Android Key Attestation (recommended)

**Phone side:** generate a P-256 key in AndroidKeyStore with `setAttestationChallenge(clientDataHash)`. Prefer StrongBox and fall back to the TEE. Send the chain from `getCertificateChain()`.

**Verifier, in the Worker:**

- Check the chain up to a Google attestation root. Google publishes the roots at android.googleapis.com/attestation/root:
  - the RSA root;
  - an ECDSA P-384 root issued in 2025;
  - an ML-DSA-87 root, used only for post-quantum keys.

  Google announced a root rotation for February 2026, so pin every current root and keep the list updatable.
- Check each certificate against the revocation list at android.googleapis.com/attestation/status. It can be cached according to `Cache-Control`.
- Parse the KeyDescription extension (OID 1.3.6.1.4.1.11129.2.1.17), using only its first occurrence counting from the root side. Then require:
  - `attestationSecurityLevel` of TrustedEnvironment or StrongBox;
  - `attestationChallenge == clientDataHash`;
  - RootOfTrust with `deviceLocked = true` and `verifiedBootState = Verified`;
  - `attestationApplicationId` matching the package name and the SHA-256 of the release signing certificate.
- No Google Cloud project and no Google server round trip are needed. `@peculiar/x509` is already used in `appattest.js`, and `@peculiar/asn1-android` provides the KeyDescription schema. Google's Kotlin verifier (github.com/android/keyattestation) is a useful reference and a source of test vectors.

**Certificate expiry:**
- Chains from older factory-provisioned keys (devices launched before 2021) contain expired certificates that Google says to keep trusting.
- Certificates from remote key provisioning (RKP) must have their validity checked.
- Devices launching with Android 16 are RKP-only.

**Assertions:** sign the relay's challenge hash with the same keystore key and verify plain ECDSA against the pinned key. Android has no counter, but the relay's single-use challenges already prevent replay. The counter check at `room.js:646-651` needs an Android branch.

**Guarantees compared with App Attest:** comparable. It establishes the genuine app, signed by us, on a locked, verified-boot device, with the key in secure hardware. It is weaker in two ways:

- `attestationApplicationId` comes from the OS rather than the TEE, so it is trustworthy only because boot state is attested.
- Leaked factory keyboxes have been used to spoof attestation until Google revokes them, which is why the revocation check is mandatory. RKP reduces this risk.

**Who fails:** devices with an unlocked bootloader or a custom ROM (GrapheneOS, LineageOS, rooted phones) fail the boot-state checks or chain to a non-Google root. Certified hardware without Play services usually still has a Google-rooted chain; uncertified or AOSP-only devices do not.

### Play Integrity API (not recommended)

- It requires the Play Store and Play services on the device, plus a Cloud project number.
- Standard requests must be decrypted by calling Google's `decodeIntegrityToken` with a service account, which would put Google credentials in the relay.
- Classic requests can be decrypted locally, but they are throttled to 5 per minute per app instance. Both kinds default to 10,000 requests per app per day.
- It excludes sideloaded, F-Droid and de-Googled users, and gives the relay nothing it needs beyond what Key Attestation already provides.

### Work and policy

- **Work** (about 1 to 2 weeks):
  - a new `android-key` format for `/attest`;
  - an `androidattest.js` verify path wired into `room.js`;
  - root and revocation-list handling;
  - Android-specific config (package name, signing-certificate digest);
  - tests.
- **Policy for devices that fail:**
  - **Rate-limit option:** let unattested Android phones pair under tighter per-IP and per-room rate limits.
  - **Redirect option:** accept Key Attestation, and send failing devices to a self-hosted relay or open mode.

  Neither choice changes any user-facing security property, because security comes from Noise XK plus the SAS. Whether the hosted relay's free-tier costs can tolerate an unattested lane is an operator decision.

## Effort

| Piece | Estimate |
|---|---|
| Protocol, Noise and relay client | 4 to 6 weeks |
| Video decode and session view | 3 to 4 weeks |
| Chat, composer, mentions and the rest of the UI | 6 to 10 weeks |
| FCM push, relay changes and background fetch | 2 to 3 weeks |
| Attestation (client and relay) | 1 to 2 weeks |
| Dictation | 1 to 3 weeks |

## Risks

1. **Protocol drift.** There is no schema, and the companion protocol changes often (it is allowed to break freely until release). Every change becomes a two-language change. Golden-fixture conformance tests or the Swift SDK for Android route reduce this.
2. **Maintenance** of a second, parallel client.
3. **Push reliability** under OEM battery management, and no push at all without Play services.
4. **MediaCodec differences** in HEVC handling across devices.
5. **Attestation exclusions.** Custom-ROM and unlocked-bootloader users fail Key Attestation, so the policy has to be decided up front.
6. **Google account and project requirements** for FCM.

## Sources

- Key Attestation (roots, revocation list, RKP, Kotlin verifier): https://developer.android.com/privacy-and-security/security-key-attestation
- Attestation schema: https://source.android.com/docs/security/features/keystore/attestation
- Play Integrity verdicts: https://developer.android.com/google/play/integrity/verdicts
- Play Integrity standard requests: https://developer.android.com/google/play/integrity/standard
- Play Integrity classic requests: https://developer.android.com/google/play/integrity/classic
- Android Developers Blog, Oct 2025 (root rotation, new verdicts): https://android-developers.googleblog.com/2025/10/stronger-threat-detection-simpler.html
- Hardware-backed Play Integrity and keybox spoofing: https://www.androidauthority.com/google-play-integrity-hardware-attestation-3561592/
- @peculiar/asn1-android: https://www.npmjs.com/package/@peculiar/asn1-android
- Swift SDK for Android: https://swift.org/blog/nightly-swift-sdk-for-android/
- Swift 6.3 official Android support: https://9to5google.com/2026/03/28/swift-a-coding-language-developed-by-apple-now-offers-official-android-support/
