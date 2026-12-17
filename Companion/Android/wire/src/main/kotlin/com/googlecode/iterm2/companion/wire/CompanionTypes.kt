@file:UseSerializers(UuidSerializer::class, Base64ByteArraySerializer::class)

package com.googlecode.iterm2.companion.wire

import com.googlecode.iterm2.companion.core.wire.Base64ByteArraySerializer
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonObject
import java.util.UUID

// Port of the structs and enums in sources/Companion/Shared/CompanionMessages.swift
// and CompanionCore's CompanionError and CompanionSyncItem. A Kotlin property with
// a default value mirrors a Swift `decodeIfPresent(...) ?? default`; one without
// is required, as Swift's synthesized decode requires it.

/** A session as the phone's session picker sees it. */
@Serializable
data class CompanionSessionSummary(
    val guid: String,
    val name: String,
    val subtitle: String,
    val isBrowser: Boolean = false,
)

/** A chat-list row. */
@Serializable
data class CompanionChatListEntry(
    val chat: Chat,
    val snippet: String? = null,
    /** Null from a mac older than chatMuteRevision. */
    val muted: Boolean? = null,
)

/** How one @-mention identifier resolved on the Mac. */
@Serializable
data class CompanionMentionResolution(
    val identifier: String,
    val displayName: String? = null,
    val sessionGuid: String? = null,
    val workgroupID: String? = null,
)

/** The Mac's windows, tabs, panes, and peer groups. */
@Serializable
data class CompanionSessionTree(val windows: List<Window>) {
    @Serializable
    data class Window(val title: String, val tabs: List<Tab>)

    @Serializable
    data class Tab(val title: String, val panes: List<Pane>)

    @Serializable
    data class Pane(val session: CompanionSessionSummary, val peers: List<Peer>)

    @Serializable
    data class Peer(val roleName: String, val session: CompanionSessionSummary)
}

@Serializable
data class CompanionWorkgroupMember(
    val roleName: String,
    val sessionGuid: String? = null,
    val sessionName: String? = null,
    val statusText: String? = null,
    val detailText: String? = null,
    val state: SessionState,
)

@Serializable
data class CompanionWorkgroupInfo(
    val workgroupID: String,
    val name: String,
    val members: List<CompanionWorkgroupMember>,
)

@Serializable
data class CompanionSessionScreenInfo(
    val guid: String,
    val name: String,
    val lineCount: Int,
    val columns: Int,
    val width: Double,
    val lineHeight: Double,
    val scale: Double,
)

@Serializable
class CompanionSessionContent(
    val guid: String,
    val firstLine: Int,
    val lineCount: Int,
    val pngData: ByteArray,
)

@Serializable
class CompanionHistoryTile(
    val streamID: UInt,
    val generationId: UInt,
    val firstAbsLine: Long,
    val lineCount: Int,
    val windowFirstAbsLine: Long,
    val windowLineCount: Int,
    val pngData: ByteArray,
    /** Revision 17+. Null from an older mac. */
    val rowLayouts: List<CompanionRowLayout>? = null,
)

@Serializable
data class CompanionRowLayout(val absLine: Long, val edges: List<Double>)

@Serializable
data class CompanionRowLayoutUpdate(
    val firstAbsLine: Long,
    val lineCount: Int,
    val reset: Boolean,
    val rows: List<CompanionRowLayout>,
    val cleared: List<Long>,
)

@Serializable
enum class CompanionStreamCodec {
    @SerialName("hevc") HEVC,
    @SerialName("h264") H264,
}

@Serializable
data class CompanionStreamParams(
    val supportedCodecs: List<CompanionStreamCodec>,
    val maxFrameRate: Double,
    val maxBitrate: Int? = null,
    val maxMediaFrameVersion: Int? = null,
)

@Serializable
data class CompanionStreamStarted(val streamID: UInt, val codec: CompanionStreamCodec)

@Serializable
data class CompanionCellGeometry(
    val cellWidth: Double,
    val cellHeight: Double,
    val leftMargin: Double,
    val topMargin: Double,
)

@Serializable
data class CompanionSelectionPoint(val absLine: Long, val column: Int)

@Serializable
data class CompanionSelectionRange(val start: CompanionSelectionPoint, val end: CompanionSelectionPoint)

@Serializable
enum class CompanionSelectionPhase {
    @SerialName("begin") BEGIN,
    @SerialName("move") MOVE,
    @SerialName("end") END,
}

@Serializable
enum class CompanionSelectionMode {
    @SerialName("character") CHARACTER,
    @SerialName("word") WORD,
    @SerialName("line") LINE,
    @SerialName("smart") SMART,
}

/** Required on decode, as in Swift; use [NONE] for no modifiers. */
@Serializable
data class CompanionKeyModifiers(
    val control: Boolean,
    val shift: Boolean,
    val leftOption: Boolean,
    val rightOption: Boolean,
) {
    companion object {
        val NONE = CompanionKeyModifiers(control = false, shift = false, leftOption = false, rightOption = false)
    }
}

@Serializable
enum class CompanionSpecialKey {
    @SerialName("escape") ESCAPE,
    @SerialName("tab") TAB,
    @SerialName("backspace") BACKSPACE,
    @SerialName("forwardDelete") FORWARD_DELETE,
    @SerialName("up") UP,
    @SerialName("down") DOWN,
    @SerialName("left") LEFT,
    @SerialName("right") RIGHT,
    @SerialName("home") HOME,
    @SerialName("end") END,
    @SerialName("pageUp") PAGE_UP,
    @SerialName("pageDown") PAGE_DOWN,
    @SerialName("insert") INSERT,
    @SerialName("f1") F1,
    @SerialName("f2") F2,
    @SerialName("f3") F3,
    @SerialName("f4") F4,
    @SerialName("f5") F5,
    @SerialName("f6") F6,
    @SerialName("f7") F7,
    @SerialName("f8") F8,
    @SerialName("f9") F9,
    @SerialName("f10") F10,
    @SerialName("f11") F11,
    @SerialName("f12") F12,
}

@Serializable
data class CompanionKeyEvent(
    val key: Key,
    val modifiers: CompanionKeyModifiers,
) {
    /** A key with no modifiers. (Swift's decode requires the modifiers key, so the primary constructor has no default.) */
    constructor(key: Key) : this(key, CompanionKeyModifiers.NONE)

    @Serializable(with = Key.Serializer::class)
    sealed interface Key {
        @Serializable @SerialName("text")
        data class Text(@SerialName("_0") val text: String) : Key

        @Serializable @SerialName("special")
        data class Special(@SerialName("_0") val key: CompanionSpecialKey) : Key

        object Serializer : SwiftEnumSerializer<Key>("CompanionKeyEvent.Key", {
            case<Text>()
            case<Special>()
        })
    }
}

@Serializable
class CompanionStreamConfig(
    val streamID: UInt,
    val generationId: UInt,
    val codecExtradata: ByteArray,
    val pixelWidth: Int,
    val pixelHeight: Int,
    val scale: Double,
    val columns: Int,
    val rows: Int,
    val cellGeometry: CompanionCellGeometry? = null,
    val firstAbsLine: Long = 0,
    val totalLines: Int = 0,
    val canResize: Boolean? = null,
    val altScreen: Boolean = false,
    val scrollWheelReporting: Boolean = false,
    val isBrowser: Boolean = false,
)

/** One modal alert showing on the mac that the phone may answer (revision 14+). */
@Serializable
data class CompanionModalAlert(
    val id: String,
    val heading: String = "",
    val body: String = "",
    /** Index 0 is the default button. */
    val buttons: List<Button> = emptyList(),
    val suppressionLabel: String? = null,
    val inputs: List<Input> = emptyList(),
    val hasAccessory: Boolean = false,
    val isAppModal: Boolean = true,
    val sessionGuids: List<String> = emptyList(),
    val suppressionDefault: Boolean = false,
) {
    @Serializable
    data class Button(
        val title: String,
        val isCancel: Boolean = false,
        val isDestructive: Boolean = false,
        val rememberable: Boolean = false,
        val offered: Boolean = true,
    )

    @Serializable
    data class Input(
        val id: String,
        val label: String? = null,
        /** [TEXT_KIND], [INTEGER_KIND], [SECRET_KIND], or a later kind (treat as text). */
        val kind: String = TEXT_KIND,
        val value: String = "",
        val minimum: Int? = null,
        val maximum: Int? = null,
    ) {
        companion object {
            const val TEXT_KIND = "text"
            const val INTEGER_KIND = "integer"
            const val SECRET_KIND = "secret"
        }
    }
}

@Serializable
data class CompanionMacStatus(
    val modalAlerts: List<CompanionModalAlert> = emptyList(),
    val mainBlocked: Boolean = false,
)

@Serializable
data class CompanionBrowserNavigationState(
    val url: String = "",
    val title: String = "",
    val canGoBack: Boolean = false,
    val canGoForward: Boolean = false,
    val isLoading: Boolean = false,
)

/** A streamed session waiting for the user to start its program (revision 16+). */
@Serializable
data class CompanionLaunchPrompt(
    val id: String,
    val title: String = "",
    val body: String = "",
    val textLabel: String? = null,
    val text: String = "",
    val savedTexts: List<SavedText> = emptyList(),
    val buttons: List<Button> = emptyList(),
) {
    @Serializable
    data class Button(
        val id: String,
        val title: String = "",
        val isDefault: Boolean = false,
        val isCancel: Boolean = false,
    )

    @Serializable
    data class SavedText(val name: String = "", val text: String = "")
}

@Serializable
enum class CompanionStreamEndReason {
    @SerialName("stoppedByClient") STOPPED_BY_CLIENT,
    @SerialName("sessionClosed") SESSION_CLOSED,
    @SerialName("superseded") SUPERSEDED,
    @SerialName("error") ERROR,
    @SerialName("dataLimitReached") DATA_LIMIT_REACHED,
}

@Serializable
enum class CompanionPushAuthorization {
    @SerialName("notDetermined") NOT_DETERMINED,
    @SerialName("denied") DENIED,
    @SerialName("authorized") AUTHORIZED,
}

@Serializable
enum class CompanionRemoteCommandDecision {
    @SerialName("allowOnce") ALLOW_ONCE,
    @SerialName("allowAlways") ALLOW_ALWAYS,
    @SerialName("denyOnce") DENY_ONCE,
    @SerialName("denyAlways") DENY_ALWAYS,
}

@Serializable(with = CompanionNewChatMode.Serializer::class)
sealed interface CompanionNewChatMode {
    /** An orchestrator chat that can see all sessions. */
    @Serializable @SerialName("orchestrator")
    data object Orchestrator : CompanionNewChatMode

    /** A chat bound to one terminal session. */
    @Serializable @SerialName("session")
    data class Session(val guid: String) : CompanionNewChatMode

    object Serializer : SwiftEnumSerializer<CompanionNewChatMode>("CompanionNewChatMode", {
        case<Orchestrator>()
        case<Session>()
    })
}

@Serializable
data class CompanionMessagePreview(
    val uniqueID: UUID,
    val author: Participant,
    val body: String,
)

/** CompanionCore's CompanionError. */
@Serializable
data class CompanionError(val code: Code, val message: String) {
    @Serializable
    enum class Code {
        @SerialName("unknownChat") UNKNOWN_CHAT,
        @SerialName("unknownSession") UNKNOWN_SESSION,
        @SerialName("badRequest") BAD_REQUEST,
        @SerialName("notPaired") NOT_PAIRED,
        @SerialName("internalError") INTERNAL_ERROR,
        @SerialName("unsupported") UNSUPPORTED,
        @SerialName("aiUnavailable") AI_UNAVAILABLE,
    }
}

@Serializable
data class CompanionSyncMessageItem(
    val chatID: String,
    val chatName: String,
    val uniqueID: UUID,
    /** A Participant raw value. */
    val author: String,
    val body: String,
    val seq: Long,
)

@Serializable
data class CompanionSyncAlertItem(
    val alertID: UUID,
    val threadKey: String,
    val title: String,
    val body: String,
    val seq: Long,
)

/**
 * One item in a syncSince reply. Encodes flat as {"message":{...}} or
 * {"alert":{...}}. Decoding never fails: anything unrecognized is [Unsupported].
 */
@Serializable(with = CompanionSyncItem.Serializer::class)
sealed interface CompanionSyncItem {
    data class Message(val item: CompanionSyncMessageItem) : CompanionSyncItem
    data class Alert(val item: CompanionSyncAlertItem) : CompanionSyncItem
    data object Unsupported : CompanionSyncItem

    object Serializer : KSerializer<CompanionSyncItem> {
        override val descriptor: SerialDescriptor = buildClassSerialDescriptor("CompanionSyncItem")

        override fun serialize(encoder: Encoder, value: CompanionSyncItem) {
            val enc = encoder.asJson()
            val json = enc.json
            enc.encodeJsonElement(
                when (value) {
                    is Message -> JsonObject(mapOf("message" to json.encodeToJsonElement(CompanionSyncMessageItem.serializer(), value.item)))
                    is Alert -> JsonObject(mapOf("alert" to json.encodeToJsonElement(CompanionSyncAlertItem.serializer(), value.item)))
                    Unsupported -> JsonObject(emptyMap())
                },
            )
        }

        override fun deserialize(decoder: Decoder): CompanionSyncItem {
            val dec = decoder.asJson()
            val obj = dec.decodeJsonElement() as? JsonObject ?: return Unsupported
            obj["message"]?.let { element ->
                runCatching { dec.json.decodeFromJsonElement(CompanionSyncMessageItem.serializer(), element) }
                    .getOrNull()?.let { return Message(it) }
            }
            obj["alert"]?.let { element ->
                runCatching { dec.json.decodeFromJsonElement(CompanionSyncAlertItem.serializer(), element) }
                    .getOrNull()?.let { return Alert(it) }
            }
            return Unsupported
        }
    }
}
