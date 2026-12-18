//
//  CompanionMessages.swift
//  iTerm2
//
//  NOTE: This file is also compiled into the iTerm2 Companion iOS app. Keep it
//  platform-neutral (Foundation only); Mac-only code goes in sibling files.
//
//  The application-level protocol spoken over the (Noise-encrypted) channel.
//  It deliberately mirrors the macOS ChatClient <-> ChatBroker surface, and it
//  carries the real model types (Chat, Message) rather than parallel DTOs so
//  the phone renders exactly what the Mac renders. Types the Mac model embeds
//  that cannot cross (today: iTermCodableLocatedString) have same-named,
//  wire-compatible stand-ins on the phone.
//

import Foundation
import CompanionProtocol
import CryptoKit

/// The opaque, per-chat APNs collapse id for the relay-push feature:
/// HMAC-SHA256(roomSecret, chatID), hex, truncated to 128 bits. Computed
/// identically on the Mac (push sender + host token resolver) and the phone
/// (per-chat watermark key + NSE), so the chatID never leaves the device in the
/// clear while same-chat pushes still coalesce and different chats stay
/// distinct. 32 hex chars, well under the APNs 64-byte collapse-id limit.
public enum CompanionCollapseToken {
    public static func make(roomSecret: Data, chatID: String) -> String {
        let code = HMAC<SHA256>.authenticationCode(for: Data(chatID.utf8),
                                                   using: SymmetricKey(data: roomSecret))
        return Data(Data(code).prefix(16)).hexEncodedString()
    }
}

/// What a session looks like on the wire. PTYSession itself cannot cross, so
/// this is the protocol's projection of one (used by the phone's session
/// picker).
public struct CompanionSessionSummary: Codable, Equatable, Hashable {
    public var guid: String
    public var name: String
    public var subtitle: String
    /// Whether this is a web browser session rather than a terminal. Older Macs
    /// omit it and decode as false; older phones ignore it.
    public var isBrowser: Bool

    public init(guid: String, name: String, subtitle: String, isBrowser: Bool = false) {
        self.guid = guid
        self.name = name
        self.subtitle = subtitle
        self.isBrowser = isBrowser
    }

    // Custom decode so a summary from a Mac that predates isBrowser still decodes.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guid = try c.decode(String.self, forKey: .guid)
        name = try c.decode(String.self, forKey: .name)
        subtitle = try c.decode(String.self, forKey: .subtitle)
        isBrowser = try c.decodeIfPresent(Bool.self, forKey: .isBrowser) ?? false
    }
}

/// A chat-list row: the chat plus its snippet (which the Mac computes from the
/// last visible message; the phone has no messages until it subscribes).
struct CompanionChatListEntry: Codable {
    var chat: Chat
    var snippet: String?
    /// Whether the chat is muted (no pushes; see `.setChatMuted`). The mac owns
    /// this state. Optional for cross-version compatibility: a mac older than
    /// chatMuteRevision omits it, decoding as nil.
    var muted: Bool?
}

/// How one @-mention identifier resolved on the Mac. The phone renders the
/// display name as a tappable link that opens the session view (or, for a
/// workgroup, the member-list view).
struct CompanionMentionResolution: Codable, Equatable {
    /// The identifier as written after the "@": a bare session guid,
    /// "session:<uuid>", or "wg-<uuid>".
    var identifier: String
    /// The entity's live name, or nil when the identifier no longer resolves
    /// (the phone then shows the same "[defunct session]" text the Mac does).
    var displayName: String?
    /// The session to open when the mention is tapped. For a workgroup this is
    /// its leader session, mirroring the Mac's click behavior.
    var sessionGuid: String?
    /// Set when the mention names a real workgroup; tapping it opens the
    /// member list instead of a single session.
    var workgroupID: String?
}

/// The Mac's sessions organized the way the user sees them: window, tab,
/// pane, with one more level under panes that host a peer group.
struct CompanionSessionTree: Codable, Equatable {
    struct Window: Codable, Equatable {
        var title: String
        var tabs: [Tab]
    }
    struct Tab: Codable, Equatable {
        var title: String
        var panes: [Pane]
    }
    struct Pane: Codable, Equatable {
        /// The session currently occupying the pane.
        var session: CompanionSessionSummary
        /// All members of the pane's peer group when it hosts more than one
        /// session (e.g. a workgroup's Code Review peer); empty otherwise.
        var peers: [Peer]
    }
    struct Peer: Codable, Equatable {
        /// The peer's role name, e.g. “Code Review”.
        var roleName: String
        var session: CompanionSessionSummary
    }
    var windows: [Window]
}

/// One member of a workgroup, as shown in the phone's workgroup view.
struct CompanionWorkgroupMember: Codable, Equatable {
    var roleName: String
    /// nil when the member's session has not launched yet (or has exited).
    var sessionGuid: String?
    var sessionName: String?
    /// The session's machine-readable status (OSC 21337 / cc-status), when it
    /// reports one.
    var statusText: String?
    /// The status detail line, when present.
    var detailText: String?
    var state: SessionState
}

/// Reply payload describing a workgroup and its members.
struct CompanionWorkgroupInfo: Codable, Equatable {
    var workgroupID: String
    var name: String
    var members: [CompanionWorkgroupMember]
}

/// Geometry of a session's content, fetched before any pixels so the phone can
/// size its scrollable canvas and decide how many lines to request per tile.
struct CompanionSessionScreenInfo: Codable, Equatable {
    var guid: String
    var name: String
    /// Total renderable lines (scrollback plus screen).
    var lineCount: Int
    var columns: Int
    /// Width in Mac points of a rendered line image (includes side margins).
    var width: Double
    /// Height in Mac points of one line (the cell height).
    var lineHeight: Double
    /// The backing scale content is rendered at (Mac pixels per Mac point),
    /// so the phone can stop zooming at the bitmaps' native resolution.
    var scale: Double
}

/// One rendered slice of a session's content, as a bitmap.
struct CompanionSessionContent: Codable {
    var guid: String
    /// First line actually rendered (requests are clamped to valid lines).
    var firstLine: Int
    /// Number of lines actually rendered.
    var lineCount: Int
    var pngData: Data
}

/// A rendered scrollback tile addressed by absolute (overflow-adjusted) line,
/// plus the current availability window so the phone can size its history canvas
/// and resolve eviction races deterministically.
struct CompanionHistoryTile: Codable, Equatable {
    var streamID: UInt32
    var generationId: UInt32
    /// First absolute line actually rendered (clamped to what is available).
    var firstAbsLine: Int64
    /// Lines actually rendered (0 if the request was entirely evicted).
    var lineCount: Int
    /// Oldest available absolute line right now (== totalScrollbackOverflow).
    var windowFirstAbsLine: Int64
    /// Total available lines right now (scrollback + screen).
    var windowLineCount: Int
    var pngData: Data
    /// The rendered lines whose columns are not one cell each (revision 17+). Nil from an older
    /// mac, which never draws such rows. When present, it lists every such line in the tile, so
    /// the tile's other lines are one cell per column.
    var rowLayouts: [CompanionRowLayout]? = nil
}

/// Where one row puts its columns, when they are not one cell each. With the mac's
/// naturalWidthComplexScripts setting, a word in a script like Devanagari is drawn as the font
/// lays it out, so its columns can be narrower or wider than a cell. Column c spans
/// [edges[c], edges[c + 1]), measured in cells from the grid's left edge (multiply by the cell
/// width for pixels), so edges has one more entry than the row has columns. A row with no layout
/// puts column c at c.
struct CompanionRowLayout: Codable, Equatable {
    var absLine: Int64
    var edges: [Double]
}

/// A change to the row layouts of a stream's live lines (revision 17+). The mac sends only what
/// changed, so scrolling costs only the lines that came into view.
struct CompanionRowLayoutUpdate: Codable, Equatable {
    /// The live lines when this was sent: [firstAbsLine, firstAbsLine + lineCount).
    var firstAbsLine: Int64
    var lineCount: Int
    /// Forget every layout learned from earlier updates before applying this one, which then
    /// lists every live line that has a layout. Sent after a config, or when clearing scrollback
    /// renumbered the lines. Layouts that came with history tiles are not affected.
    var reset: Bool
    /// Lines whose layout is new or changed.
    var rows: [CompanionRowLayout]
    /// Lines that had a layout and no longer do.
    var cleared: [Int64]
}

/// A codec for a live session stream.
enum CompanionStreamCodec: String, Codable, Equatable {
    case hevc
    case h264
}

/// Phone-supplied parameters for a live session stream.
struct CompanionStreamParams: Codable, Equatable {
    /// Codecs the phone can decode, best first; the host picks the first it can
    /// produce.
    var supportedCodecs: [CompanionStreamCodec]
    /// Upper bound on frames per second the phone wants delivered.
    var maxFrameRate: Double
    /// Phone-permitted sustained bandwidth ceiling in bits per second (e.g.
    /// tighter on cellular); the host streams at the min of this and its own
    /// budget. nil means the phone imposes no limit.
    var maxBitrate: Int?
    /// Highest media-frame wire version the phone can decode. nil/absent means the
    /// phone predates versioned frames, so the host must emit version 1. The host
    /// emits min(this, its own current version), so an old phone keeps working
    /// (without per-frame geometry) and a new phone gets generationId/liveTop.
    var maxMediaFrameVersion: Int? = nil

    init(supportedCodecs: [CompanionStreamCodec],
         maxFrameRate: Double,
         maxBitrate: Int?,
         maxMediaFrameVersion: Int? = nil) {
        self.supportedCodecs = supportedCodecs
        self.maxFrameRate = maxFrameRate
        self.maxBitrate = maxBitrate
        self.maxMediaFrameVersion = maxMediaFrameVersion
    }
}

/// Reply to `.startSessionStream`: the stream is live with the negotiated codec.
struct CompanionStreamStarted: Codable, Equatable {
    var streamID: UInt32
    var codec: CompanionStreamCodec
}

/// The fixed (per-generation) screen geometry needed to map a touch on the
/// encoded image to a terminal cell, all in ENCODED PIXELS (the units of
/// pixelWidth/pixelHeight), so the phone works entirely in image space:
///   column = floor((imageX - leftMargin) / cellWidth)
///   row    = floor((imageY - topMargin)  / cellHeight)
/// Margins are 0 today (the stream renders without margins) but are carried so
/// the transform stays correct if that changes. This changes only on a
/// resize/font/scale change, so it rides streamConfig with the generationId; the
/// per-frame top line (liveTop) rides the media-frame header instead.
struct CompanionCellGeometry: Codable, Equatable {
    var cellWidth: Double
    var cellHeight: Double
    var leftMargin: Double
    var topMargin: Double
}

/// A point in absolute terminal coordinates, computed by the phone from a touch
/// using the stream geometry: column is a 0-based cell, absLine is the
/// overflow-adjusted absolute line (so it stays valid as scrollback grows). The
/// host maps it to a VT100GridAbsCoord to drive the real selection.
struct CompanionSelectionPoint: Codable, Equatable {
    var absLine: Int64
    var column: Int
}

/// The current selection's span in absolute terminal coordinates, reported by the
/// host so the phone can draw draggable handles at the endpoints. start is the
/// earlier coordinate, end the later one.
struct CompanionSelectionRange: Codable, Equatable {
    var start: CompanionSelectionPoint
    var end: CompanionSelectionPoint
}

/// Phase of a phone-driven selection drag.
enum CompanionSelectionPhase: String, Codable, Equatable {
    case begin
    case move
    case end
}

/// How a selection snaps. character = exact cells; word/line/smart match the
/// Mac's double/triple/smart selection. Only meaningful on `.begin`.
enum CompanionSelectionMode: String, Codable, Equatable {
    case character
    case word
    case line
    case smart
}

/// Modifiers held while a companion key event is delivered. leftOption and
/// rightOption are kept distinct (rather than a single "option" flag) so the mac
/// can apply the profile's per-side Option behavior (Normal / Meta / Esc+);
/// control and shift map to the usual terminal encodings. Modeled as explicit
/// booleans so the wire form is self-describing and Codable is trivial.
struct CompanionKeyModifiers: Codable, Equatable {
    var control = false
    var shift = false
    var leftOption = false
    var rightOption = false

    static let none = CompanionKeyModifiers()

    var isEmpty: Bool { !control && !shift && !leftOption && !rightOption }
}

/// A non-text key the phone can inject: keys that have no literal character (or
/// whose bytes depend on terminal mode) and so cannot ride the `.text` path. The
/// mac maps each to the same bytes a hardware press would produce, honoring the
/// session's cursor/keypad/key-reporting modes.
///
/// FORWARD-COMPAT: this is a string-raw-value enum nested inside a `sendKey`. The
/// envelope's unknown-message fallback (`decodeForwardCompatible` -> `.unsupported`)
/// only covers unknown TOP-LEVEL discriminators, so a NEW special key sent from a
/// future phone to a current mac fails to decode the whole `sendKey` and the host
/// drops it (no per-key gating below `keyInputRevision`). Before adding any case here,
/// bump `keyInputRevision` (or add a decode fallback) so the new phone can gate on it.
enum CompanionSpecialKey: String, Codable, Equatable {
    case escape
    case tab
    case backspace        // ^? / ^H per profile (the keyboard's delete-left)
    case forwardDelete    // the "del" / forward-delete key
    case up, down, left, right
    case home, end, pageUp, pageDown, insert
    case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12
}

/// One key press to inject into a session, either a run of literal characters
/// (ordinary typing, sent as real keystrokes rather than a bracketed paste) or a
/// single named special key. `modifiers` applies to the whole event; for a `.text`
/// run it is normally empty (the soft keyboard already delivers shifted/composed
/// characters) and carries a modifier only for an armed dead-key.
struct CompanionKeyEvent: Codable, Equatable {
    enum Key: Codable, Equatable {
        case text(String)
        case special(CompanionSpecialKey)
    }
    var key: Key
    var modifiers: CompanionKeyModifiers

    init(key: Key, modifiers: CompanionKeyModifiers = .none) {
        self.key = key
        self.modifiers = modifiers
    }
}

/// Decoder configuration for a live stream: the codec parameter sets plus the
/// pixel geometry of the encoded frames. Re-sent with a fresh generationId
/// whenever the geometry changes.
struct CompanionStreamConfig: Codable, Equatable {
    var streamID: UInt32
    /// Bumped on every geometry change; media frames carry the generation they
    /// were rendered at so the phone applies the matching configuration.
    var generationId: UInt32
    /// Codec parameter sets (hvcC for HEVC, avcC for H.264) for decoder setup.
    var codecExtradata: Data
    var pixelWidth: Int
    var pixelHeight: Int
    /// Render scale (encoded pixels per Mac point).
    var scale: Double
    var columns: Int
    var rows: Int
    /// Cell/margin geometry for touch-to-cell mapping. Optional: a host too old
    /// to send it (pre-geometry build) decodes as nil, and the phone keeps the
    /// video working but cannot offer selection.
    var cellGeometry: CompanionCellGeometry? = nil
    /// Oldest available absolute line (== totalScrollbackOverflow) at config time,
    /// so the phone can lay out the history canvas. Older hosts decode as 0.
    var firstAbsLine: Int64 = 0
    /// Total available lines (scrollback + screen) at config time.
    var totalLines: Int = 0
    /// Whether the session's window can currently be resized to an arbitrary grid,
    /// so the phone can disable its resize control when a resize would be ignored
    /// (full screen, maximized, edge-attached, or width-locked). Optional: a host
    /// predating the resize feature omits it and decodes as nil (the phone gates the
    /// control on the mac's protocol revision anyway).
    var canResize: Bool? = nil
    /// Whether the session is currently on its alternate screen buffer (a full-screen
    /// app like vim/less/htop is up). The phone hides the primary buffer's scrollback
    /// while this is true, showing only the mutable section (the alt grid == the live
    /// viewport). Rides the config so a change propagates even on an idle screen; older
    /// hosts omit it and decode as false (scrollback shown as before).
    var altScreen: Bool = false
    /// Whether the session currently reports mouse-wheel events to the program
    /// (mirrors -[PTYSession scrollWheelReportingEnabled]). Combined with altScreen,
    /// the phone translates a scroll gesture into a `reportScrollWheel` message instead
    /// of browsing scrollback. Older hosts omit it and decode as false.
    var scrollWheelReporting: Bool = false
    /// Whether the stream shows a web browser session rather than a terminal
    /// (revision 15+). The phone sends taps and scrolls for a browser stream as
    /// `browserTap` / `browserScroll`. Older hosts omit it and decode as false.
    var isBrowser: Bool = false

    init(streamID: UInt32, generationId: UInt32, codecExtradata: Data,
         pixelWidth: Int, pixelHeight: Int, scale: Double, columns: Int, rows: Int,
         cellGeometry: CompanionCellGeometry? = nil, firstAbsLine: Int64 = 0, totalLines: Int = 0,
         canResize: Bool? = nil, altScreen: Bool = false, scrollWheelReporting: Bool = false,
         isBrowser: Bool = false) {
        self.streamID = streamID
        self.generationId = generationId
        self.codecExtradata = codecExtradata
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.scale = scale
        self.columns = columns
        self.rows = rows
        self.cellGeometry = cellGeometry
        self.firstAbsLine = firstAbsLine
        self.totalLines = totalLines
        self.canResize = canResize
        self.altScreen = altScreen
        self.scrollWheelReporting = scrollWheelReporting
        self.isBrowser = isBrowser
    }

    // Custom decode: synthesized Decodable ignores the property defaults and throws
    // keyNotFound for an absent key, so a host predating firstAbsLine/totalLines
    // (added without a revision bump) would make the whole config undecodable and
    // leave the decoder unconfigured (permanent black view + keyframe-request loop).
    // decodeIfPresent restores the "older hosts decode as 0" contract.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        streamID = try c.decode(UInt32.self, forKey: .streamID)
        generationId = try c.decode(UInt32.self, forKey: .generationId)
        codecExtradata = try c.decode(Data.self, forKey: .codecExtradata)
        pixelWidth = try c.decode(Int.self, forKey: .pixelWidth)
        pixelHeight = try c.decode(Int.self, forKey: .pixelHeight)
        scale = try c.decode(Double.self, forKey: .scale)
        columns = try c.decode(Int.self, forKey: .columns)
        rows = try c.decode(Int.self, forKey: .rows)
        cellGeometry = try c.decodeIfPresent(CompanionCellGeometry.self, forKey: .cellGeometry)
        firstAbsLine = try c.decodeIfPresent(Int64.self, forKey: .firstAbsLine) ?? 0
        totalLines = try c.decodeIfPresent(Int.self, forKey: .totalLines) ?? 0
        canResize = try c.decodeIfPresent(Bool.self, forKey: .canResize)
        altScreen = try c.decodeIfPresent(Bool.self, forKey: .altScreen) ?? false
        scrollWheelReporting = try c.decodeIfPresent(Bool.self, forKey: .scrollWheelReporting) ?? false
        isBrowser = try c.decodeIfPresent(Bool.self, forKey: .isBrowser) ?? false
    }
}

/// One modal alert showing on the mac that the phone may answer (revision 14+).
/// The mac's own strings, already localized: show them verbatim.
struct CompanionModalAlert: Codable, Equatable, Sendable {
    struct Button: Codable, Equatable, Sendable {
        var title: String
        /// The alert's Cancel/dismiss action.
        var isCancel: Bool
        var isDestructive: Bool
        /// Whether this button's choice may be remembered. The "don't ask again"
        /// option applies only to such buttons.
        var rememberable: Bool
        /// False for a button that only makes sense at the mac. It is listed so
        /// that indexes match the mac's, but the phone does not show it and the
        /// mac refuses an answer that names it.
        var offered: Bool

        init(title: String, isCancel: Bool, isDestructive: Bool, rememberable: Bool, offered: Bool = true) {
            self.offered = offered
            self.title = title
            self.isCancel = isCancel
            self.isDestructive = isDestructive
            self.rememberable = rememberable
        }

        // Custom decode so a flag added or dropped by another revision cannot
        // make the whole status undecodable. Synthesized Decodable throws
        // keyNotFound for an absent key.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = try c.decode(String.self, forKey: .title)
            isCancel = try c.decodeIfPresent(Bool.self, forKey: .isCancel) ?? false
            isDestructive = try c.decodeIfPresent(Bool.self, forKey: .isDestructive) ?? false
            rememberable = try c.decodeIfPresent(Bool.self, forKey: .rememberable) ?? false
            offered = try c.decodeIfPresent(Bool.self, forKey: .offered) ?? true
        }
    }

    /// A value the alert asks for, which on the mac is a control in the alert's
    /// accessory view. The phone shows an editable field and sends what the user
    /// entered back with the answer.
    struct Input: Codable, Equatable, Sendable {
        /// `kind` values. A string, not an enum, so a kind added by a later mac
        /// does not make the whole status undecodable. Treat an unknown kind as
        /// text.
        static let textKind = "text"
        static let integerKind = "integer"
        /// A password or other secret. `value` is always empty, and the phone
        /// shows an obscured field.
        static let secretKind = "secret"

        /// Echoed as the key in `.answerModalAlert`'s `inputs`.
        var id: String
        /// The mac's label for the control, or nil if it has none (the alert's
        /// text says what is being asked).
        var label: String?
        var kind: String
        /// What the control holds on the mac right now, as text.
        var value: String
        /// The range an integer must fall in. nil for text.
        var minimum: Int?
        var maximum: Int?

        init(id: String, label: String?, kind: String, value: String, minimum: Int? = nil, maximum: Int? = nil) {
            self.id = id
            self.label = label
            self.kind = kind
            self.value = value
            self.minimum = minimum
            self.maximum = maximum
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            label = try c.decodeIfPresent(String.self, forKey: .label)
            kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? Self.textKind
            value = try c.decodeIfPresent(String.self, forKey: .value) ?? ""
            minimum = try c.decodeIfPresent(Int.self, forKey: .minimum)
            maximum = try c.decodeIfPresent(Int.self, forKey: .maximum)
        }
    }

    /// Identifies this showing of the alert. Echoed in `.answerModalAlert`.
    var id: String
    var heading: String
    var body: String
    /// In the mac's order. Index 0 is the default button.
    var buttons: [Button]
    /// The label of the alert's "don't ask again" checkbox, or nil if it has none.
    var suppressionLabel: String?
    /// The values this alert asks for, in the mac's order. Usually empty.
    var inputs: [Input]
    /// The mac shows an extra view (details, a control) with this alert that is
    /// not carried here. False when `inputs` covers everything in it.
    var hasAccessory: Bool
    /// False for a sheet that does not block the mac: the mac keeps serving
    /// requests while it is up, so the phone need not interrupt for it.
    var isAppModal: Bool
    /// The terminal sessions (by guid) this alert is about, or empty if it is
    /// not about a session. The phone interrupts with the alert only while the
    /// user is looking at one of them, or when the mac reports itself blocked;
    /// otherwise it shows a reminder.
    var sessionGuids: [String]
    /// Whether the checkbox named by `suppressionLabel` starts out checked.
    var suppressionDefault: Bool

    init(id: String,
         heading: String,
         body: String,
         buttons: [Button],
         suppressionLabel: String?,
         inputs: [Input] = [],
         hasAccessory: Bool,
         isAppModal: Bool,
         sessionGuids: [String] = [],
         suppressionDefault: Bool = false) {
        self.sessionGuids = sessionGuids
        self.suppressionDefault = suppressionDefault
        self.id = id
        self.heading = heading
        self.body = body
        self.buttons = buttons
        self.suppressionLabel = suppressionLabel
        self.inputs = inputs
        self.hasAccessory = hasAccessory
        self.isAppModal = isAppModal
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        heading = try c.decodeIfPresent(String.self, forKey: .heading) ?? ""
        body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        buttons = try c.decodeIfPresent([Button].self, forKey: .buttons) ?? []
        suppressionLabel = try c.decodeIfPresent(String.self, forKey: .suppressionLabel)
        inputs = try c.decodeIfPresent([Input].self, forKey: .inputs) ?? []
        hasAccessory = try c.decodeIfPresent(Bool.self, forKey: .hasAccessory) ?? false
        isAppModal = try c.decodeIfPresent(Bool.self, forKey: .isAppModal) ?? true
        sessionGuids = try c.decodeIfPresent([String].self, forKey: .sessionGuids) ?? []
        suppressionDefault = try c.decodeIfPresent(Bool.self, forKey: .suppressionDefault) ?? false
    }
}

/// Whether the mac can serve requests right now, and why not (revision 14+).
/// Always the complete current state, never a delta.
struct CompanionMacStatus: Codable, Equatable, Sendable {
    /// The alerts showing on the mac that the phone may answer, bottom to top.
    /// Only the last one can be answered: it is in front of the others.
    var modalAlerts: [CompanionModalAlert]
    /// The mac's main thread has not responded for a couple of seconds, so
    /// requests that need app state (chat and session lists, sending keys,
    /// video) will not be answered until it does. With `modalAlerts` non-empty
    /// the cause is an alert the phone can answer; with it empty, it is
    /// something the phone cannot answer (another kind of dialog, or the mac is
    /// busy). The phone should hold its request timeouts while this is true.
    var mainBlocked: Bool

    init(modalAlerts: [CompanionModalAlert], mainBlocked: Bool) {
        self.modalAlerts = modalAlerts
        self.mainBlocked = mainBlocked
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        modalAlerts = try c.decodeIfPresent([CompanionModalAlert].self, forKey: .modalAlerts) ?? []
        mainBlocked = try c.decodeIfPresent(Bool.self, forKey: .mainBlocked) ?? false
    }
}

/// What the phone shows in its browser controls for a browser stream.
struct CompanionBrowserNavigationState: Codable, Equatable {
    /// The page's address, or empty before anything has loaded.
    var url: String
    /// The page's title, or empty if it has none.
    var title: String
    var canGoBack: Bool
    var canGoForward: Bool
    var isLoading: Bool

    init(url: String, title: String, canGoBack: Bool, canGoForward: Bool, isLoading: Bool) {
        self.url = url
        self.title = title
        self.canGoBack = canGoBack
        self.canGoForward = canGoForward
        self.isLoading = isLoading
    }

    // Lenient decode so a field can be added later without breaking older peers.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        canGoBack = try c.decodeIfPresent(Bool.self, forKey: .canGoBack) ?? false
        canGoForward = try c.decodeIfPresent(Bool.self, forKey: .canGoForward) ?? false
        isLoading = try c.decodeIfPresent(Bool.self, forKey: .isLoading) ?? false
    }
}

/// A streamed session that is waiting for the user to start its program
/// (revision 16+): a workgroup's Diff member waiting for changes, or its Code
/// Review member waiting for a prompt. On the mac this is a panel over the
/// session; the phone shows it as a card with the same controls. The mac's own
/// strings, already localized: show them verbatim.
struct CompanionLaunchPrompt: Codable, Equatable {
    struct Button: Codable, Equatable {
        /// Echoed as `buttonID` in `.answerLaunchPrompt`.
        var id: String
        var title: String
        /// The panel's default action.
        var isDefault: Bool
        /// Backs out without starting anything.
        var isCancel: Bool

        init(id: String, title: String, isDefault: Bool, isCancel: Bool) {
            self.id = id
            self.title = title
            self.isDefault = isDefault
            self.isCancel = isCancel
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
            isDefault = try c.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
            isCancel = try c.decodeIfPresent(Bool.self, forKey: .isCancel) ?? false
        }
    }

    /// A saved text the user can fill the text field with.
    struct SavedText: Codable, Equatable {
        var name: String
        var text: String

        init(name: String, text: String) {
            self.name = name
            self.text = text
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
            text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        }
    }

    /// Identifies this showing of the panel. Echoed in `.answerLaunchPrompt`, so
    /// an answer meant for a panel that has since been replaced is refused.
    var id: String
    /// May be empty.
    var title: String
    /// May be empty.
    var body: String
    /// The label of the panel's text field, or nil if it has none.
    var textLabel: String?
    /// What the panel's text field holds on the mac right now.
    var text: String
    /// Saved texts for the text field, in the mac's order. Usually empty.
    var savedTexts: [SavedText]
    /// In the mac's order.
    var buttons: [Button]

    init(id: String,
         title: String,
         body: String,
         textLabel: String?,
         text: String,
         savedTexts: [SavedText],
         buttons: [Button]) {
        self.id = id
        self.title = title
        self.body = body
        self.textLabel = textLabel
        self.text = text
        self.savedTexts = savedTexts
        self.buttons = buttons
    }

    // Lenient decode so a field can be added later without breaking older peers.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        textLabel = try c.decodeIfPresent(String.self, forKey: .textLabel)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        savedTexts = try c.decodeIfPresent([SavedText].self, forKey: .savedTexts) ?? []
        buttons = try c.decodeIfPresent([Button].self, forKey: .buttons) ?? []
    }
}

/// Why a live stream ended.
enum CompanionStreamEndReason: String, Codable, Equatable {
    case stoppedByClient
    case sessionClosed
    case superseded
    case error
    /// The host paused the stream to stay within the relay's data budget.
    case dataLimitReached
}

/// The phone's notification-permission state, as iOS reports it.
enum CompanionPushAuthorization: String, Codable {
    /// The user has never been asked; the prompt can be shown.
    case notDetermined
    /// The user declined (or revoked in Settings); the prompt cannot be
    /// shown again, only Settings can change it.
    case denied
    case authorized
}

/// The user's verdict on a classic remoteCommandRequest bubble (the four
/// buttons the Mac shows: Allow Once / Always Allow / Deny this Time /
/// Always Deny).
enum CompanionRemoteCommandDecision: String, Codable {
    case allowOnce
    case allowAlways
    case denyOnce
    case denyAlways
}

/// How a new chat should be created (the phone's Create screen).
enum CompanionNewChatMode: Codable, Equatable {
    /// Orchestrator chat that can see all sessions.
    case orchestrator
    /// Chat bound to a single terminal session.
    case session(guid: String)
}

/// One display-ready message in a `.messagesSince` reply: a short body (built
/// Mac-side via Content.snippetText, so attachments are byte-free placeholders
/// and long turns are truncated) plus the bits the NSE needs to render and
/// de-duplicate one notification. Carries no attachment bytes and no full
/// Message, by design (docs/push.txt section 2).
struct CompanionMessagePreview: Codable, Equatable {
    var uniqueID: UUID
    var author: Participant
    var body: String

    init(uniqueID: UUID, author: Participant, body: String) {
        self.uniqueID = uniqueID
        self.author = author
        self.body = body
    }
}

// CompanionSyncItem / CompanionSyncMessageItem / CompanionSyncAlertItem (the
// leaf wire structs of a `.syncSince` reply) live in the CompanionProtocol
// package so the NSE and this production enum share one definition. See
// CompanionSyncItem.swift.

/// Sent by the phone (client) to the mac (host).
enum CompanionClientMessage: Codable, CompanionMessagePayload {
    /// A message type this build does not recognize (a newer phone sent it). The
    /// envelope decodes an unknown payload into this so the frame is not dropped;
    /// the host replies with a correlated error.
    case unsupported

    /// Version handshake, sent by the phone as its FIRST message after the Noise
    /// channel is up (before any other request). Carries this build's
    /// companion-protocol revision and the oldest peer revision it accepts. The
    /// mac replies with its own `.hello`; each side then decides whether an app
    /// upgrade is required. See CompanionProtocolVersion.
    case hello(revision: Int, minimumPeer: Int)

    /// Home screen: ask for the chat list and the session list in one round
    /// trip. Replied to with `.chatsAndSessions`.
    case listChatsAndSessions

    /// Create screen: create a chat. Replied to with `.chatCreated`.
    case createChat(title: String, mode: CompanionNewChatMode)

    /// Delete a chat. No reply beyond an optional `.error`.
    case deleteChat(chatID: String)

    /// Delete messages from a chat (the phone's Edit/Delete, mirroring the Mac's:
    /// deletion truncates the log from a chosen message onward, so `messageIDs`
    /// is a suffix). The mac routes it through the same broker path its own UI
    /// uses, so every subscriber - the Mac window, the agent, and this phone -
    /// converges. No reply beyond an optional `.error`. Requires a mac at
    /// `messageDeletionRevision` or newer; an older mac decodes this as
    /// `.unsupported` and ignores it, so the phone offers Delete only when the
    /// mac advertises support.
    case deleteMessages(chatID: String, messageIDs: [UUID])

    /// Mute or unmute a chat. The mac persists the muted set (it is the side
    /// that decides whether to push, possibly while the phone is unreachable)
    /// and stops sending push notifications for muted chats; chat-list entries
    /// carry the flag back so the phone UI stays authoritative. No reply beyond
    /// an optional `.error`. Requires a mac at chatMuteRevision or newer.
    case setChatMuted(chatID: String, muted: Bool)

    /// Begin receiving `.delivery` / `.typingStatus` events for a chat and
    /// replay its history. Replied to with `.history`, then a live stream.
    case subscribe(chatID: String)

    /// Stop receiving events for a chat.
    case unsubscribe(chatID: String)

    /// Publish a user message to a chat (the phone only ever sends user-author
    /// messages). `partial` matches ChatBroker.publish(partial:).
    case publish(message: Message, toChatID: String, partial: Bool)

    /// Resolve a selectSessionRequest: link the chosen session and republish
    /// the carried original message (sessionGuid != nil), or decline
    /// (sessionGuid == nil). Mirrors the Mac UI's Select a Session / Cancel.
    case selectSessionResponse(chatID: String, originalMessage: Message, sessionGuid: String?, terminal: Bool)

    /// The user's verdict on a remoteCommandRequest. The mac looks the message
    /// up by id and performs or declines it exactly as its own buttons would.
    case remoteCommandDecision(chatID: String, messageUniqueID: UUID, decision: CompanionRemoteCommandDecision)

    /// Link a session to the chat (the offerLink bubble's Link button).
    case linkSession(chatID: String, sessionGuid: String, terminal: Bool)

    /// Resolve @-mention identifiers (text after the "@") to live names and
    /// reveal targets. Replied to with `.mentionsResolved`.
    case resolveMentions(identifiers: [String])

    /// Session view: ask for a session's content geometry. Replied to with
    /// `.sessionScreenInfo`.
    case fetchSessionScreenInfo(sessionGuid: String)

    /// Session view: render a range of lines as a bitmap. Replied to with
    /// `.sessionContent`.
    case fetchSessionContent(sessionGuid: String, firstLine: Int, lineCount: Int)

    /// Render a scrollback tile by absolute (overflow-adjusted) line for the live
    /// canvas's history. Replied to with `.historyTile`.
    case fetchHistoryTile(streamID: UInt32, firstAbsLine: Int64, lineCount: Int, generationId: UInt32)

    /// Workgroup view: list a workgroup's members with their status. Replied
    /// to with `.workgroupInfo`.
    case fetchWorkgroupInfo(workgroupID: String)

    /// Sessions tab: the window/tab/pane/peer hierarchy. Replied to with
    /// `.sessionTree`.
    case fetchSessionTree

    /// The phone's push capability, sent after each connection and again
    /// whenever it changes (permission granted, APNs token refreshed). When
    /// authorized and registered, carries the APNs token plus the
    /// phone-minted secret the Mac must present to the push relay; the Mac
    /// replaces any previously stored values. `sandbox` is true for
    /// development builds, whose tokens only work against APNs' sandbox
    /// environment.
    case pushStatus(authorization: CompanionPushAuthorization, token: Data?, relaySecret: Data?, sandbox: Bool)

    /// Reply to the host's `.requestNotificationPermission`, correlated by
    /// its requestID. A grant is followed by a `.pushStatus` carrying the
    /// token once APNs issues it.
    case notificationPermissionResponse(requestID: UInt64, authorization: CompanionPushAuthorization)

    /// Liveness check. Replied to with `.pong`.
    case ping

    /// Couriers the phone-minted relay room secret to the mac (re-sent every
    /// connect, idempotent). The mac persists it, derives the same relay-join
    /// signing key, and replies `.relayRoomSecretStored` (correlated by
    /// requestID). The phone waits for that ack before registering its verifier
    /// with the relay, so the room is never established while the mac lacks the
    /// key to park. See docs/companion-relay-design.md.
    case relayRoomSecret(Data)

    /// Relay-push: the NSE asks for new messages in the chat identified by the
    /// opaque per-chat collapse token (HMAC(roomSecret, chatID)), with seq
    /// greater than the phone's per-chat watermark. Replied to with
    /// `.messagesSince`. The token (not a chatID) is sent so the chatID never
    /// appears in the APNs payload; the mac resolves it back to a chat.
    ///
    /// `nonce` is the one-time value the mac placed in the triggering push and
    /// the NSE echoes back, so the mac can recognize its OWN solicited fetch and
    /// skip the presence warning. Optional for cross-version compatibility: an
    /// older NSE (or a push that carried none) omits it, decoding as nil.
    case messagesSince(collapseToken: String, seq: Int64, limit: Int, nonce: String?)

    /// Relay push (revision >= 2): woken by a contentless wakeup (the fixed
    /// `CompanionPushWakeup.collapseSentinel` collapse id), the NSE asks for
    /// everything new across ALL chats and alerts in one round trip. `messageSeq`
    /// is the phone's global message floor, `alertSeq` its global alert floor;
    /// the mac returns chat messages with seq > messageSeq and alerts with
    /// seq > alertSeq. Replied to with `.syncSince`. `nonce` works exactly as in
    /// `.messagesSince` (echoed back so the mac recognizes its own solicited
    /// fetch). Supersedes the per-chat `.messagesSince` push for new peers.
    case syncSince(messageSeq: Int64, alertSeq: Int64, limit: Int, nonce: String?)

    /// The phone is unpairing: the mac should forget the pairing and destroy
    /// its key material. No reply; the phone closes after sending.
    case unpairing

    /// Live view: begin streaming a session's visible screen as encoded video on
    /// the media channel. Replied to with `.streamStarted`, then a
    /// `.streamConfig`, then a push stream of media frames.
    case startSessionStream(sessionGuid: String, params: CompanionStreamParams)

    /// Stop a live stream started with `.startSessionStream`. No reply beyond an
    /// eventual `.streamEnded`.
    case stopSessionStream(streamID: UInt32)

    /// Ask the host to emit a keyframe now (on (re)subscribe, after a decode
    /// error, or when resuming from background). No direct reply; a keyframe
    /// arrives on the media channel.
    case requestKeyframe(streamID: UInt32)

    /// Update a running stream's parameters. Only the frame-rate cap is adapted on
    /// a live stream: per-frame quality (bits per pixel) is held fixed so terminal
    /// text stays legible, making frame rate the sole flexible dimension. The
    /// maxBitrate field is ignored here (it is an upper bound applied only at start).
    case updateStreamParams(streamID: UInt32, params: CompanionStreamParams)

    /// Periodic flow-control feedback: the newest media PTS the phone has
    /// received/displayed and its current decode-queue depth, so the host can
    /// pace end-to-end (the relay hides TCP-level signals). No reply.
    case streamAck(streamID: UInt32, lastPTSMilliseconds: UInt64, queueDepth: Int)

    /// Translate a scroll gesture on the live view into terminal mouse-wheel
    /// reports. Sent only when the stream config advertised both altScreen and
    /// scrollWheelReporting (a full-screen app with mouse reporting on), so the
    /// phone's scroll pages the app's own viewport instead of browsing scrollback.
    /// `up` means reveal older content (scroll back); `lines` is the notch count.
    /// The mac drives -[PTYSession reportScrollWheelForOrchestratorUp:lines:], which
    /// re-checks reporting is enabled and caps the count. No reply.
    case reportScrollWheel(streamID: UInt32, up: Bool, lines: Int)

    /// Live-view text selection driven from the phone. `.begin` starts a live
    /// selection at `point` (snapped per `mode`), `.move` extends its end, `.end`
    /// finalizes it; the resulting highlight is rendered into the streamed frames.
    /// No reply. `mode` is only consulted on `.begin`.
    case selectionGesture(streamID: UInt32, phase: CompanionSelectionPhase,
                          mode: CompanionSelectionMode, point: CompanionSelectionPoint)

    /// Clear any live-view selection on the session. No reply.
    case clearSelection(streamID: UInt32)

    /// Copy the session's current selection to a string. Replied to with
    /// `.selectionText`.
    case copySelection(sessionGuid: String)

    /// Select the entire terminal content (edit-menu Select All). No reply; a
    /// `.selectionRange` follows.
    case selectAllInStream(streamID: UInt32)

    /// Paste text into the session as input (edit-menu Paste of the phone's
    /// clipboard). No reply.
    case pasteText(sessionGuid: String, text: String)

    /// Inject one key press into the session as if typed at the keyboard. The mac
    /// builds the equivalent key event and runs it through the session's own key
    /// mapper, so control/option encodings honor the profile (per-side Option
    /// behavior) and special keys honor the terminal's cursor/keypad/key-reporting
    /// modes. No reply. Requires a mac at `keyInputRevision` or newer; an older mac
    /// decodes this as `.unsupported` and ignores it, so the phone offers the
    /// on-screen keyboard only when the mac advertises support.
    case sendKey(sessionGuid: String, event: CompanionKeyEvent)

    /// Resize the session's terminal grid to `columns` x `rows`, computed by the
    /// phone for legibility on its screen (drives `-[PTYSession reallySetCellSize:]`,
    /// so it honors the same window-fitting logic as a terminal-initiated resize).
    /// No reply.
    case resizeSession(sessionGuid: String, columns: Int, rows: Int)

    /// Ask whether auto-providing this session's terminal state and visible screen to
    /// the AI is already consented for the chat the phone would send to (a per-chat
    /// "provided automatically", or the global default). Lets the phone decide whether
    /// to prompt before sending. Replied to with `.autoProvideConsent`.
    case fetchAutoProvideConsent(sessionGuid: String)

    /// Grant "provided automatically" for both Check Terminal State and View Contents
    /// on the given (already-resolved) session-bound chat, so its turns carry the
    /// terminal state and visible screen. Sent after the user approves the phone's
    /// consent modal, before the message that should include them. No reply.
    case grantAutoProvideConsent(chatID: String)

    /// Press a button on a modal alert showing on the mac (revision 14+).
    /// `alertID` is the `id` from the `CompanionModalAlert` being answered and
    /// `buttonIndex` indexes its `buttons`. `suppress` asks the mac to also check
    /// the alert's "don't ask again" box; the mac ignores it when the alert has
    /// no such box or that button's choice may not be remembered. `inputs` maps
    /// the `id` of each of the alert's `inputs` to the value the user entered;
    /// the mac puts each into its control before pressing the button, and leaves
    /// a control alone if its id is absent. No reply. On success the alert goes
    /// away and the mac sends `.macStatusChanged`. If the mac could not press
    /// the button (the alert is already gone, something the phone cannot see is
    /// in front of it, or a value is not acceptable) it sends
    /// `.modalAlertAnswerRejected` and then its current status.
    case answerModalAlert(alertID: String, buttonIndex: Int, suppress: Bool, inputs: [String: String]? = nil)

    /// Click the web page of a browser stream (revision 15+) at (`x`, `y`), in
    /// encoded-image pixels with the origin at the top left. The mac delivers it
    /// to the page as a mouse click. No reply.
    case browserTap(streamID: UInt32, x: Double, y: Double)

    /// Scroll the web page of a browser stream (revision 15+). (`x`, `y`) is where
    /// the gesture is, in encoded-image pixels from the top left, so the mac
    /// scrolls whatever is under it (a scrollable element or the page). `deltaX` /
    /// `deltaY` are how far the content should move, in encoded-image pixels;
    /// positive moves it right / down, the way it follows a dragging finger.
    /// No reply.
    case browserScroll(streamID: UInt32, x: Double, y: Double, deltaX: Double, deltaY: Double)

    /// Go back in the history of a browser stream's page (revision 15+). No reply;
    /// the result arrives as `.browserNavigationChanged`.
    case browserGoBack(streamID: UInt32)

    /// Go forward in the history of a browser stream's page (revision 15+). No reply.
    case browserGoForward(streamID: UInt32)

    /// Reload a browser stream's page (revision 15+). No reply.
    case browserReload(streamID: UInt32)

    /// Stop loading a browser stream's page (revision 15+). No reply.
    case browserStopLoading(streamID: UInt32)

    /// Load what the user typed in the phone's address field into a browser
    /// stream (revision 15+). The mac treats `text` the way its own URL bar does:
    /// something that looks like a URL is opened, and anything else is searched
    /// for with the configured search engine. No reply.
    case browserLoad(streamID: UInt32, text: String)

    /// Press a button on the launch prompt of a streamed session (revision 16+).
    /// `promptID` is the `id` of the `CompanionLaunchPrompt` being answered and
    /// `buttonID` the `id` of one of its buttons. `text` is what the user entered
    /// in its text field, or nil if it has none. No reply. On success the prompt
    /// goes away and the mac sends `.launchPromptChanged` with nil. If that
    /// prompt is no longer showing, the mac ignores the answer and sends
    /// `.launchPromptChanged` with whatever is showing now.
    case answerLaunchPrompt(streamID: UInt32, promptID: String, buttonID: String, text: String?)

    /// Discriminators this build knows. MUST list every case above (except
    /// `.unsupported` is included so a peer that literally sends it round-trips).
    /// Add a line here whenever a case is added.
    static let knownPayloadKeys: Set<String> = [
        "unsupported", "hello", "listChatsAndSessions", "createChat", "deleteChat",
        "deleteMessages", "setChatMuted",
        "subscribe", "unsubscribe", "publish", "selectSessionResponse",
        "remoteCommandDecision", "linkSession", "resolveMentions",
        "fetchSessionScreenInfo", "fetchSessionContent", "fetchHistoryTile", "fetchWorkgroupInfo",
        "fetchSessionTree", "pushStatus", "notificationPermissionResponse", "ping",
        "relayRoomSecret", "messagesSince", "syncSince", "unpairing",
        "startSessionStream", "stopSessionStream", "requestKeyframe",
        "updateStreamParams", "streamAck", "reportScrollWheel",
        "selectionGesture", "clearSelection", "copySelection",
        "selectAllInStream", "pasteText", "sendKey", "resizeSession",
        "fetchAutoProvideConsent", "grantAutoProvideConsent", "answerModalAlert",
        "browserTap", "browserScroll", "browserGoBack", "browserGoForward",
        "browserReload", "browserStopLoading", "browserLoad", "answerLaunchPrompt",
    ]
}

/// Sent by the mac (host) to the phone (client). Either a reply correlated to a
/// client requestID (carried by the envelope) or an unsolicited event with no
/// requestID (a subscription delivery).
enum CompanionHostMessage: Codable, CompanionMessagePayload {
    /// A message type this build does not recognize (a newer mac sent it). The
    /// envelope decodes an unknown payload into this so the frame is not dropped;
    /// the phone ignores it (an unsolicited event) or treats it as an unexpected
    /// reply.
    case unsupported

    /// Reply to the phone's `.hello`: the mac's companion-protocol revision and
    /// the oldest peer revision it accepts, so the phone can decide whether an
    /// app upgrade is required. `wantsNotificationPermission` is true when the user
    /// has opted into phone alerts: the phone, knowing its own permission state and
    /// foreground status, asks iOS for notification permission if it hasn't yet.
    /// Sent on every connect so it never depends on timing. Optional for
    /// cross-version compatibility: an older mac omits it (decodes as nil -> false).
    ///
    /// `aiAvailable` (revision 13+) is whether the mac has AI available right now
    /// (admin-allowed + AI plugin installed + AI consent). The phone disables its
    /// chat surfaces with an explanation when this is false. Optional for
    /// cross-version compatibility: a pre-13 mac omits it, decoding as nil, which
    /// the phone reads as `true` - such a mac only ever paired with AI on, so
    /// "unknown" means "available" and existing users see no change.
    ///
    /// `macStatus` (revision 14+, sent only to a phone at revision 14+) is whether
    /// the mac can serve requests right now and which alerts the phone may answer.
    /// It rides the hello reply, rather than a following event, so the phone knows
    /// it BEFORE it issues the requests that would otherwise time out against a
    /// blocked mac. Optional for cross-version compatibility: an older mac omits
    /// it, which the phone reads as "not blocked, no alerts".
    case hello(revision: Int, minimumPeer: Int, wantsNotificationPermission: Bool?, aiAvailable: Bool?,
               macStatus: CompanionMacStatus?)

    /// Reply to `.listChatsAndSessions`.
    case chatsAndSessions(chats: [CompanionChatListEntry], sessions: [CompanionSessionSummary])

    /// Reply to `.createChat`.
    case chatCreated(entry: CompanionChatListEntry)

    /// Reply to `.subscribe`: the existing visible messages, oldest first, plus
    /// the chat's current max seq so the phone can advance its per-chat push
    /// watermark (subscribing == viewing the chat == read up to maxSeq), keeping
    /// the NSE from re-notifying already-read turns. See docs/push.txt section 8.
    case history(chatID: String, messages: [Message], maxSeq: Int64)

    /// Unsolicited: a message was delivered to a subscribed chat. Mirrors
    /// ChatBroker.Update.delivery(Message, chatID). `partial` is true for
    /// streaming deltas (append/appendAttachment/commit).
    case delivery(message: Message, chatID: String, partial: Bool)

    /// Unsolicited: a suffix of a subscribed chat's messages was removed (an
    /// edit/delete truncation on the Mac or another client). Mirrors
    /// ChatBroker.Update.messagesRemoved([UUID], chatID). The phone drops the
    /// carried IDs from the chat's transcript. The mac emits this only to a peer
    /// at `messageDeletionRevision` or newer; an older phone reconciles on its
    /// next reconnect via the messagesSince seq-reset path instead.
    case messagesRemoved(chatID: String, messageIDs: [UUID])

    /// Unsolicited: typing-status change. Mirrors
    /// ChatBroker.Update.typingStatus(Bool, Participant).
    case typingStatus(isTyping: Bool, participant: Participant, chatID: String)

    /// Unsolicited: an agent turn-lifecycle boundary (started / ended). Mirrors
    /// ChatBroker.Update.turnLifecycle(TurnEvent). Distinct from typingStatus (a
    /// pure spinner hint): a phone at turnLifecycleRevision or newer drives its
    /// reply notification off these explicit boundaries instead of inferring them
    /// from typing edges, which a mid-turn park corrupts. The mac emits this only to
    /// a peer that advertises turnLifecycleRevision.
    case turnLifecycle(event: TurnEvent, chatID: String)

    /// Reply to `.resolveMentions`, one entry per requested identifier.
    case mentionsResolved([CompanionMentionResolution])

    /// Reply to `.fetchSessionScreenInfo`.
    case sessionScreenInfo(CompanionSessionScreenInfo)

    /// Reply to `.fetchSessionContent`.
    case sessionContent(CompanionSessionContent)

    /// Reply to `.fetchHistoryTile`.
    case historyTile(CompanionHistoryTile)

    /// Reply to `.fetchWorkgroupInfo`.
    case workgroupInfo(CompanionWorkgroupInfo)

    /// Reply to `.fetchSessionTree`.
    case sessionTree(CompanionSessionTree)

    /// Reply to `.ping`.
    case pong

    /// Ack of `.relayRoomSecret` (correlated by requestID): the mac persisted
    /// the room secret and can now sign its relay parks. The phone proceeds to
    /// register its verifier only after this.
    case relayRoomSecretStored

    /// Unsolicited: the Mac's chat list changed (a chat was renamed, its
    /// icon was generated, or a chat was created/deleted/reordered).
    /// Carries the fresh list; the phone replaces its copy. Session-list
    /// changes will get a sibling message when the need arises.
    case chatListChanged(chats: [CompanionChatListEntry])

    /// Unsolicited: ask the phone to prompt the user for notification
    /// permission (driven by the orchestrator's request_notification_
    /// permission tool). The phone replies with
    /// `.notificationPermissionResponse` carrying the same requestID.
    case requestNotificationPermission(requestID: UInt64)

    /// Unsolicited farewell: the mac unpaired this device. The phone should
    /// forget its stored pairing and return to the scan screen. Sent (and
    /// flushed) just before the mac closes the connection.
    case unpaired

    /// Reply to `.messagesSince`: short, display-ready previews (one
    /// notification each on the phone) in CHRONOLOGICAL order (oldest first - the
    /// previews carry no seq, so the NSE delivers them in this order verbatim),
    /// the chat's display title, the chat's current max seq (the per-chat
    /// watermark advances to this), and whether more visible messages existed than
    /// the limit. Empty previews mean nothing new, or the token matched no chat;
    /// either way the NSE shows the generic fallback.
    case messagesSince(chatName: String, previews: [CompanionMessagePreview], maxSeq: Int64, truncated: Bool, reset: Bool)

    /// Reply to `.syncSince`: every new chat message and alert, oldest first
    /// (items carry their own `seq` so the NSE both orders and filters them).
    /// `maxMessageSeq` / `maxAlertSeq` are the global tips the phone advances its
    /// floors to. `messageReset` / `alertReset` mean the corresponding floor was
    /// beyond the host's tip (the store rewound) and must be set DOWN rather than
    /// max-merged. `truncated` means more items existed than the limit. Empty
    /// items mean nothing new; the NSE shows the generic fallback.
    case syncSince(items: [CompanionSyncItem], maxMessageSeq: Int64, maxAlertSeq: Int64, messageReset: Bool, alertReset: Bool, truncated: Bool)

    /// An error, optionally correlated to a request via the envelope.
    case error(CompanionError)

    /// Reply to `.startSessionStream`: the stream is live with a negotiated codec.
    case streamStarted(CompanionStreamStarted)

    /// Stream (re)configuration: codec parameter sets and pixel geometry. Sent
    /// right after `.streamStarted`, and again with a fresh generationId whenever
    /// the geometry changes; the next media frame after a change sets its
    /// configChanged flag.
    case streamConfig(CompanionStreamConfig)

    /// Unsolicited: the stream ended (client stopped it, the session closed, it
    /// was superseded, or an error occurred).
    case streamEnded(streamID: UInt32, reason: CompanionStreamEndReason)

    /// Unsolicited: the history window changed in a way the live top alone cannot
    /// convey -- scrollback trimmed (firstAbsLine advanced) or cleared (totalLines
    /// dropped). Carries the current oldest available absolute line and total line
    /// count so the phone can drop evicted tiles and reanchor its canvas.
    case streamExtent(streamID: UInt32, firstAbsLine: Int64, totalLines: Int)

    /// Reply to `.copySelection`: the selected text (empty if nothing is
    /// selected). The phone places it on the clipboard.
    case selectionText(text: String)

    /// Unsolicited: the session's selection changed (after a phone gesture or any
    /// other cause). Carries the span so the phone can draw/move handles; nil when
    /// there is no selection.
    case selectionRange(streamID: UInt32, range: CompanionSelectionRange?)

    /// Reply to `.fetchAutoProvideConsent`: whether auto-providing terminal state and
    /// the visible screen is already consented for the session's chat, so the phone
    /// can skip its consent modal.
    case autoProvideConsent(satisfied: Bool)

    /// Unsolicited (revision 13+): the mac's AI availability changed while the phone
    /// was connected (the user toggled AI, an admin policy changed, or the plugin
    /// came or went). Carries the new value; the phone enables or disables its chat
    /// surfaces live without reconnecting. A pre-13 phone forward-compat-decodes the
    /// unknown discriminator to `.unsupported` and ignores it, so this is additive.
    case aiAvailabilityChanged(available: Bool)

    /// Unsolicited (revision 14+): the mac's status changed while the phone was
    /// connected: an alert the phone may answer appeared or went away, or the
    /// mac's main thread stopped or resumed responding. Carries the complete
    /// current status. Sent only to a phone at revision 14+; an older phone would
    /// decode the unknown discriminator as `.unsupported` and ignore it.
    case macStatusChanged(status: CompanionMacStatus)

    /// Unsolicited (revision 14+): the mac could not press the button a
    /// `.answerModalAlert` asked for. The alert may already be gone, or something
    /// the phone cannot see (another kind of dialog) may be in front of it. A
    /// `.macStatusChanged` with the current status follows. If the alert is still
    /// listed there, the user has to answer it at the mac.
    case modalAlertAnswerRejected(alertID: String)

    /// Unsolicited (revision 15+): whether a text field on the web page of a
    /// browser stream has keyboard focus changed. The phone shows its keyboard
    /// while `editing` is true. Sent when a stream starts and on every change,
    /// and only to a phone at revision 15+.
    case browserEditingChanged(streamID: UInt32, editing: Bool)

    /// Unsolicited (revision 15+): the address, title, history, or loading state
    /// of a browser stream's page changed. Sent when a stream starts and on every
    /// change, and only to a phone at revision 15+.
    case browserNavigationChanged(streamID: UInt32, state: CompanionBrowserNavigationState)

    /// Unsolicited (revision 16+): the launch prompt of a streamed session
    /// appeared, changed, or went away (nil). Sent when a stream starts if one is
    /// showing, then on every change, and only to a phone at revision 16+.
    case launchPromptChanged(streamID: UInt32, prompt: CompanionLaunchPrompt?)
    /// Unsolicited (revision 17+): the row layouts of a stream's live lines changed. Sent after the
    /// stream config it belongs with and before the frame it describes, and only to a phone at
    /// revision 17+.
    case streamRowLayouts(streamID: UInt32, update: CompanionRowLayoutUpdate)

    /// Discriminators this build knows. Add a line here whenever a case is added.
    static let knownPayloadKeys: Set<String> = [
        "unsupported", "hello", "chatsAndSessions", "chatCreated", "history",
        "delivery", "messagesRemoved", "typingStatus", "mentionsResolved", "sessionScreenInfo",
        "sessionContent", "workgroupInfo", "sessionTree", "pong",
        "relayRoomSecretStored", "chatListChanged", "requestNotificationPermission",
        "unpaired", "messagesSince", "syncSince", "error",
        "streamStarted", "streamConfig", "streamEnded", "selectionText",
        "selectionRange", "historyTile", "streamExtent", "autoProvideConsent",
        "turnLifecycle", "aiAvailabilityChanged", "macStatusChanged",
        "modalAlertAnswerRejected", "browserEditingChanged", "browserNavigationChanged",
        "launchPromptChanged",
        "streamRowLayouts",
    ]
}

/// The framed envelope every application message travels in. `requestID`
/// correlates a host reply with the client message that triggered it; it is nil
/// for unsolicited host events (deliveries, typing status).
/// A companion message that can represent "a message type this build does not
/// recognize." Lets CompanionEnvelope decode a newer peer's unknown message type
/// into a sentinel (preserving requestID) instead of failing the whole decode -
/// Swift's synthesized enum Codable throws on an unknown case, which would
/// otherwise make one new message type break an older peer entirely.
protocol CompanionMessagePayload: Codable {
    static var unsupported: Self { get }
    /// The discriminator keys (case names) this build recognizes. Synthesized
    /// enum Codable encodes a case as {"<caseName>": ...}; the envelope decoder
    /// maps an UNKNOWN discriminator to `.unsupported` (forward compatibility) but
    /// lets a decode failure of a KNOWN case propagate (a corrupt or newer-content
    /// body must not be masked as "unsupported"). Keep in sync with the cases.
    static var knownPayloadKeys: Set<String> { get }
}

struct CompanionEnvelope<Payload: CompanionMessagePayload>: Codable {
    var requestID: UInt64?
    var payload: Payload

    init(requestID: UInt64?, payload: Payload) {
        self.requestID = requestID
        self.payload = payload
    }

    private enum CodingKeys: String, CodingKey { case requestID, payload }

    // Custom decode for forward compatibility - but ONLY for a genuinely unknown
    // message TYPE. decodeForwardCompatible peeks the payload's discriminator: an
    // unknown case (a newer peer's new message type) throws
    // ForwardCompatibilityError.unknownCase, which we turn into `.unsupported`
    // with the requestID intact instead of failing the frame. A KNOWN case whose
    // body fails to decode (malformed, or a newer-content body) throws a
    // DecodingError that propagates to the read loop's drop-and-log path - a
    // blanket `try?` here would instead mask it as "unsupported", turning one bad
    // message into a failed reply (or a spurious "upgrade required"). Encoding
    // stays synthesized. (Shared with Message/ClientLocal; see
    // KeyedDecodingContainer.decodeForwardCompatible.)
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        requestID = try container.decodeIfPresent(UInt64.self, forKey: .requestID)
        do {
            payload = try container.decodeForwardCompatible(Payload.self, forKey: .payload,
                                                            knownDiscriminators: Payload.knownPayloadKeys)
        } catch ForwardCompatibilityError.unknownCase {
            payload = .unsupported
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(requestID, forKey: .requestID)
        try container.encode(payload, forKey: .payload)
    }
}

typealias ClientEnvelope = CompanionEnvelope<CompanionClientMessage>
typealias HostEnvelope = CompanionEnvelope<CompanionHostMessage>
