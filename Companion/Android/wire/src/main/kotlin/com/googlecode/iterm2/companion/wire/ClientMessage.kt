@file:UseSerializers(UuidSerializer::class, Base64ByteArraySerializer::class)

package com.googlecode.iterm2.companion.wire

import com.googlecode.iterm2.companion.core.wire.Base64ByteArraySerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers
import java.util.UUID

/**
 * Sent by the phone (client) to the mac (host). Port of Swift's
 * CompanionClientMessage; each case's @SerialName is the Swift case name and
 * its properties are the Swift labels. See CompanionMessages.swift for what
 * each message means and which revision introduced it.
 */
@Serializable(with = ClientMessage.Serializer::class)
sealed interface ClientMessage {
    /** A message type this build does not recognize. */
    @Serializable @SerialName("unsupported")
    data object Unsupported : ClientMessage

    /** The version handshake. The phone's first message. */
    @Serializable @SerialName("hello")
    data class Hello(val revision: Int, val minimumPeer: Int) : ClientMessage {
        companion object {
            /** This build's revision and the oldest peer it accepts. */
            fun current() = Hello(CompanionProtocolVersion.CURRENT, CompanionProtocolVersion.MINIMUM_PEER)
        }
    }

    @Serializable @SerialName("listChatsAndSessions")
    data object ListChatsAndSessions : ClientMessage

    @Serializable @SerialName("createChat")
    data class CreateChat(val title: String, val mode: CompanionNewChatMode) : ClientMessage

    @Serializable @SerialName("deleteChat")
    data class DeleteChat(val chatID: String) : ClientMessage

    @Serializable @SerialName("deleteMessages")
    data class DeleteMessages(val chatID: String, val messageIDs: List<UUID>) : ClientMessage

    @Serializable @SerialName("setChatMuted")
    data class SetChatMuted(val chatID: String, val muted: Boolean) : ClientMessage

    @Serializable @SerialName("subscribe")
    data class Subscribe(val chatID: String) : ClientMessage

    @Serializable @SerialName("unsubscribe")
    data class Unsubscribe(val chatID: String) : ClientMessage

    @Serializable @SerialName("publish")
    data class Publish(val message: Message, val toChatID: String, val partial: Boolean) : ClientMessage

    @Serializable @SerialName("selectSessionResponse")
    data class SelectSessionResponse(
        val chatID: String,
        val originalMessage: Message,
        val sessionGuid: String? = null,
        val terminal: Boolean,
    ) : ClientMessage

    @Serializable @SerialName("remoteCommandDecision")
    data class RemoteCommandDecision(
        val chatID: String,
        val messageUniqueID: UUID,
        val decision: CompanionRemoteCommandDecision,
    ) : ClientMessage

    @Serializable @SerialName("linkSession")
    data class LinkSession(val chatID: String, val sessionGuid: String, val terminal: Boolean) : ClientMessage

    @Serializable @SerialName("resolveMentions")
    data class ResolveMentions(val identifiers: List<String>) : ClientMessage

    @Serializable @SerialName("fetchSessionScreenInfo")
    data class FetchSessionScreenInfo(val sessionGuid: String) : ClientMessage

    @Serializable @SerialName("fetchSessionContent")
    data class FetchSessionContent(val sessionGuid: String, val firstLine: Int, val lineCount: Int) : ClientMessage

    @Serializable @SerialName("fetchHistoryTile")
    data class FetchHistoryTile(
        val streamID: UInt,
        val firstAbsLine: Long,
        val lineCount: Int,
        val generationId: UInt,
    ) : ClientMessage

    @Serializable @SerialName("fetchWorkgroupInfo")
    data class FetchWorkgroupInfo(val workgroupID: String) : ClientMessage

    @Serializable @SerialName("fetchSessionTree")
    data object FetchSessionTree : ClientMessage

    /** The phone's push capability. `sandbox` is an APNs notion; see the port notes for FCM. */
    @Serializable @SerialName("pushStatus")
    class PushStatus(
        val authorization: CompanionPushAuthorization,
        val token: ByteArray? = null,
        val relaySecret: ByteArray? = null,
        val sandbox: Boolean,
    ) : ClientMessage

    @Serializable @SerialName("notificationPermissionResponse")
    data class NotificationPermissionResponse(
        val requestID: ULong,
        val authorization: CompanionPushAuthorization,
    ) : ClientMessage

    @Serializable @SerialName("ping")
    data object Ping : ClientMessage

    @Serializable @SerialName("relayRoomSecret")
    class RelayRoomSecret(@SerialName("_0") val secret: ByteArray) : ClientMessage

    @Serializable @SerialName("messagesSince")
    data class MessagesSince(
        val collapseToken: String,
        val seq: Long,
        val limit: Int,
        val nonce: String? = null,
    ) : ClientMessage

    @Serializable @SerialName("syncSince")
    data class SyncSince(
        val messageSeq: Long,
        val alertSeq: Long,
        val limit: Int,
        val nonce: String? = null,
    ) : ClientMessage

    @Serializable @SerialName("unpairing")
    data object Unpairing : ClientMessage

    @Serializable @SerialName("startSessionStream")
    data class StartSessionStream(val sessionGuid: String, val params: CompanionStreamParams) : ClientMessage

    @Serializable @SerialName("stopSessionStream")
    data class StopSessionStream(val streamID: UInt) : ClientMessage

    @Serializable @SerialName("requestKeyframe")
    data class RequestKeyframe(val streamID: UInt) : ClientMessage

    @Serializable @SerialName("updateStreamParams")
    data class UpdateStreamParams(val streamID: UInt, val params: CompanionStreamParams) : ClientMessage

    @Serializable @SerialName("streamAck")
    data class StreamAck(val streamID: UInt, val lastPTSMilliseconds: ULong, val queueDepth: Int) : ClientMessage

    @Serializable @SerialName("reportScrollWheel")
    data class ReportScrollWheel(val streamID: UInt, val up: Boolean, val lines: Int) : ClientMessage

    @Serializable @SerialName("selectionGesture")
    data class SelectionGesture(
        val streamID: UInt,
        val phase: CompanionSelectionPhase,
        val mode: CompanionSelectionMode,
        val point: CompanionSelectionPoint,
    ) : ClientMessage

    @Serializable @SerialName("clearSelection")
    data class ClearSelection(val streamID: UInt) : ClientMessage

    @Serializable @SerialName("copySelection")
    data class CopySelection(val sessionGuid: String) : ClientMessage

    @Serializable @SerialName("selectAllInStream")
    data class SelectAllInStream(val streamID: UInt) : ClientMessage

    @Serializable @SerialName("pasteText")
    data class PasteText(val sessionGuid: String, val text: String) : ClientMessage

    @Serializable @SerialName("sendKey")
    data class SendKey(val sessionGuid: String, val event: CompanionKeyEvent) : ClientMessage

    @Serializable @SerialName("resizeSession")
    data class ResizeSession(val sessionGuid: String, val columns: Int, val rows: Int) : ClientMessage

    @Serializable @SerialName("fetchAutoProvideConsent")
    data class FetchAutoProvideConsent(val sessionGuid: String) : ClientMessage

    @Serializable @SerialName("grantAutoProvideConsent")
    data class GrantAutoProvideConsent(val chatID: String) : ClientMessage

    @Serializable @SerialName("answerModalAlert")
    data class AnswerModalAlert(
        val alertID: String,
        val buttonIndex: Int,
        val suppress: Boolean,
        val inputs: Map<String, String>? = null,
    ) : ClientMessage

    @Serializable @SerialName("browserTap")
    data class BrowserTap(val streamID: UInt, val x: Double, val y: Double) : ClientMessage

    @Serializable @SerialName("browserScroll")
    data class BrowserScroll(
        val streamID: UInt,
        val x: Double,
        val y: Double,
        val deltaX: Double,
        val deltaY: Double,
    ) : ClientMessage

    @Serializable @SerialName("browserGoBack")
    data class BrowserGoBack(val streamID: UInt) : ClientMessage

    @Serializable @SerialName("browserGoForward")
    data class BrowserGoForward(val streamID: UInt) : ClientMessage

    @Serializable @SerialName("browserReload")
    data class BrowserReload(val streamID: UInt) : ClientMessage

    @Serializable @SerialName("browserStopLoading")
    data class BrowserStopLoading(val streamID: UInt) : ClientMessage

    @Serializable @SerialName("browserLoad")
    data class BrowserLoad(val streamID: UInt, val text: String) : ClientMessage

    @Serializable @SerialName("answerLaunchPrompt")
    data class AnswerLaunchPrompt(
        val streamID: UInt,
        val promptID: String,
        val buttonID: String,
        val text: String? = null,
    ) : ClientMessage

    object Serializer : SwiftEnumSerializer<ClientMessage>("CompanionClientMessage", {
        case<Unsupported>()
        case<Hello>()
        case<ListChatsAndSessions>()
        case<CreateChat>()
        case<DeleteChat>()
        case<DeleteMessages>()
        case<SetChatMuted>()
        case<Subscribe>()
        case<Unsubscribe>()
        case<Publish>()
        case<SelectSessionResponse>()
        case<RemoteCommandDecision>()
        case<LinkSession>()
        case<ResolveMentions>()
        case<FetchSessionScreenInfo>()
        case<FetchSessionContent>()
        case<FetchHistoryTile>()
        case<FetchWorkgroupInfo>()
        case<FetchSessionTree>()
        case<PushStatus>()
        case<NotificationPermissionResponse>()
        case<Ping>()
        case<RelayRoomSecret>()
        case<MessagesSince>()
        case<SyncSince>()
        case<Unpairing>()
        case<StartSessionStream>()
        case<StopSessionStream>()
        case<RequestKeyframe>()
        case<UpdateStreamParams>()
        case<StreamAck>()
        case<ReportScrollWheel>()
        case<SelectionGesture>()
        case<ClearSelection>()
        case<CopySelection>()
        case<SelectAllInStream>()
        case<PasteText>()
        case<SendKey>()
        case<ResizeSession>()
        case<FetchAutoProvideConsent>()
        case<GrantAutoProvideConsent>()
        case<AnswerModalAlert>()
        case<BrowserTap>()
        case<BrowserScroll>()
        case<BrowserGoBack>()
        case<BrowserGoForward>()
        case<BrowserReload>()
        case<BrowserStopLoading>()
        case<BrowserLoad>()
        case<AnswerLaunchPrompt>()
    })
}
