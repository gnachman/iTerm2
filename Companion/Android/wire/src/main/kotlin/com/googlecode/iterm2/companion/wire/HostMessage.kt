@file:UseSerializers(UuidSerializer::class, Base64ByteArraySerializer::class)

package com.googlecode.iterm2.companion.wire

import com.googlecode.iterm2.companion.core.wire.Base64ByteArraySerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers
import java.util.UUID

/**
 * Sent by the mac (host) to the phone (client): a reply correlated by the
 * envelope's requestID, or an unsolicited event. Port of Swift's
 * CompanionHostMessage; each case's @SerialName is the Swift case name and its
 * properties are the Swift labels. See CompanionMessages.swift for what each
 * message means and which revision introduced it.
 */
@Serializable(with = HostMessage.Serializer::class)
sealed interface HostMessage {
    /** A message type this build does not recognize (a newer mac sent it). */
    @Serializable @SerialName("unsupported")
    data object Unsupported : HostMessage

    /**
     * Reply to the phone's hello. A null aiAvailable means a pre-13 mac, which
     * the phone reads as available. A null macStatus means not blocked, no alerts.
     */
    @Serializable @SerialName("hello")
    data class Hello(
        val revision: Int,
        val minimumPeer: Int,
        val wantsNotificationPermission: Boolean? = null,
        val aiAvailable: Boolean? = null,
        val macStatus: CompanionMacStatus? = null,
    ) : HostMessage

    @Serializable @SerialName("chatsAndSessions")
    data class ChatsAndSessions(
        val chats: List<CompanionChatListEntry>,
        val sessions: List<CompanionSessionSummary>,
    ) : HostMessage

    @Serializable @SerialName("chatCreated")
    data class ChatCreated(val entry: CompanionChatListEntry) : HostMessage

    @Serializable @SerialName("history")
    data class History(val chatID: String, val messages: List<Message>, val maxSeq: Long) : HostMessage

    @Serializable @SerialName("delivery")
    data class Delivery(val message: Message, val chatID: String, val partial: Boolean) : HostMessage

    @Serializable @SerialName("messagesRemoved")
    data class MessagesRemoved(val chatID: String, val messageIDs: List<UUID>) : HostMessage

    @Serializable @SerialName("typingStatus")
    data class TypingStatus(val isTyping: Boolean, val participant: Participant, val chatID: String) : HostMessage

    @Serializable @SerialName("turnLifecycle")
    data class TurnLifecycle(val event: TurnEvent, val chatID: String) : HostMessage

    @Serializable @SerialName("mentionsResolved")
    data class MentionsResolved(@SerialName("_0") val resolutions: List<CompanionMentionResolution>) : HostMessage

    @Serializable @SerialName("sessionScreenInfo")
    data class SessionScreenInfo(@SerialName("_0") val info: CompanionSessionScreenInfo) : HostMessage

    @Serializable @SerialName("sessionContent")
    data class SessionContent(@SerialName("_0") val content: CompanionSessionContent) : HostMessage

    @Serializable @SerialName("historyTile")
    data class HistoryTile(@SerialName("_0") val tile: CompanionHistoryTile) : HostMessage

    @Serializable @SerialName("workgroupInfo")
    data class WorkgroupInfo(@SerialName("_0") val info: CompanionWorkgroupInfo) : HostMessage

    @Serializable @SerialName("sessionTree")
    data class SessionTree(@SerialName("_0") val tree: CompanionSessionTree) : HostMessage

    @Serializable @SerialName("pong")
    data object Pong : HostMessage

    @Serializable @SerialName("relayRoomSecretStored")
    data object RelayRoomSecretStored : HostMessage

    @Serializable @SerialName("chatListChanged")
    data class ChatListChanged(val chats: List<CompanionChatListEntry>) : HostMessage

    @Serializable @SerialName("requestNotificationPermission")
    data class RequestNotificationPermission(val requestID: ULong) : HostMessage

    @Serializable @SerialName("unpaired")
    data object Unpaired : HostMessage

    @Serializable @SerialName("messagesSince")
    data class MessagesSince(
        val chatName: String,
        val previews: List<CompanionMessagePreview>,
        val maxSeq: Long,
        val truncated: Boolean,
        val reset: Boolean,
    ) : HostMessage

    @Serializable @SerialName("syncSince")
    data class SyncSince(
        val items: List<CompanionSyncItem>,
        val maxMessageSeq: Long,
        val maxAlertSeq: Long,
        val messageReset: Boolean,
        val alertReset: Boolean,
        val truncated: Boolean,
    ) : HostMessage

    @Serializable @SerialName("error")
    data class Error(@SerialName("_0") val error: CompanionError) : HostMessage

    @Serializable @SerialName("streamStarted")
    data class StreamStarted(@SerialName("_0") val started: CompanionStreamStarted) : HostMessage

    @Serializable @SerialName("streamConfig")
    data class StreamConfig(@SerialName("_0") val config: CompanionStreamConfig) : HostMessage

    @Serializable @SerialName("streamEnded")
    data class StreamEnded(val streamID: UInt, val reason: CompanionStreamEndReason) : HostMessage

    @Serializable @SerialName("streamExtent")
    data class StreamExtent(val streamID: UInt, val firstAbsLine: Long, val totalLines: Int) : HostMessage

    @Serializable @SerialName("selectionText")
    data class SelectionText(val text: String) : HostMessage

    @Serializable @SerialName("selectionRange")
    data class SelectionRange(val streamID: UInt, val range: CompanionSelectionRange? = null) : HostMessage

    @Serializable @SerialName("autoProvideConsent")
    data class AutoProvideConsent(val satisfied: Boolean) : HostMessage

    @Serializable @SerialName("aiAvailabilityChanged")
    data class AiAvailabilityChanged(val available: Boolean) : HostMessage

    @Serializable @SerialName("macStatusChanged")
    data class MacStatusChanged(val status: CompanionMacStatus) : HostMessage

    @Serializable @SerialName("modalAlertAnswerRejected")
    data class ModalAlertAnswerRejected(val alertID: String) : HostMessage

    @Serializable @SerialName("browserEditingChanged")
    data class BrowserEditingChanged(val streamID: UInt, val editing: Boolean) : HostMessage

    @Serializable @SerialName("browserNavigationChanged")
    data class BrowserNavigationChanged(val streamID: UInt, val state: CompanionBrowserNavigationState) : HostMessage

    @Serializable @SerialName("launchPromptChanged")
    data class LaunchPromptChanged(val streamID: UInt, val prompt: CompanionLaunchPrompt? = null) : HostMessage

    @Serializable @SerialName("streamRowLayouts")
    data class StreamRowLayouts(val streamID: UInt, val update: CompanionRowLayoutUpdate) : HostMessage

    object Serializer : SwiftEnumSerializer<HostMessage>("CompanionHostMessage", {
        case<Unsupported>()
        case<Hello>()
        case<ChatsAndSessions>()
        case<ChatCreated>()
        case<History>()
        case<Delivery>()
        case<MessagesRemoved>()
        case<TypingStatus>()
        case<TurnLifecycle>()
        case<MentionsResolved>()
        case<SessionScreenInfo>()
        case<SessionContent>()
        case<HistoryTile>()
        case<WorkgroupInfo>()
        case<SessionTree>()
        case<Pong>()
        case<RelayRoomSecretStored>()
        case<ChatListChanged>()
        case<RequestNotificationPermission>()
        case<Unpaired>()
        case<MessagesSince>()
        case<SyncSince>()
        case<Error>()
        case<StreamStarted>()
        case<StreamConfig>()
        case<StreamEnded>()
        case<StreamExtent>()
        case<SelectionText>()
        case<SelectionRange>()
        case<AutoProvideConsent>()
        case<AiAvailabilityChanged>()
        case<MacStatusChanged>()
        case<ModalAlertAnswerRejected>()
        case<BrowserEditingChanged>()
        case<BrowserNavigationChanged>()
        case<LaunchPromptChanged>()
        case<StreamRowLayouts>()
    })
}
