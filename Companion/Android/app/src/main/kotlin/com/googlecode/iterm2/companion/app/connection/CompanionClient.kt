package com.googlecode.iterm2.companion.app.connection

import com.googlecode.iterm2.companion.media.CompanionMediaFrame
import com.googlecode.iterm2.companion.wire.ClientMessage
import com.googlecode.iterm2.companion.wire.CompanionChatListEntry
import com.googlecode.iterm2.companion.wire.CompanionError
import com.googlecode.iterm2.companion.wire.CompanionHistoryTile
import com.googlecode.iterm2.companion.wire.CompanionKeyEvent
import com.googlecode.iterm2.companion.wire.CompanionMacStatus
import com.googlecode.iterm2.companion.wire.CompanionNewChatMode
import com.googlecode.iterm2.companion.wire.CompanionMentionResolution
import com.googlecode.iterm2.companion.wire.CompanionSessionScreenInfo
import com.googlecode.iterm2.companion.wire.CompanionWorkgroupInfo
import com.googlecode.iterm2.companion.wire.CompanionSessionTree
import com.googlecode.iterm2.companion.wire.CompanionProtocolVersion
import com.googlecode.iterm2.companion.wire.CompanionPushAuthorization
import com.googlecode.iterm2.companion.wire.CompanionRemoteCommandDecision
import com.googlecode.iterm2.companion.wire.CompanionSelectionMode
import com.googlecode.iterm2.companion.wire.CompanionSelectionPhase
import com.googlecode.iterm2.companion.wire.CompanionSelectionPoint
import com.googlecode.iterm2.companion.wire.CompanionStreamParams
import com.googlecode.iterm2.companion.wire.CompanionStreamStarted
import com.googlecode.iterm2.companion.wire.HostMessage
import com.googlecode.iterm2.companion.wire.Message
import kotlinx.coroutines.CoroutineScope
import java.util.UUID

/** The mac answered a request with a CompanionError. */
class CompanionErrorException(val error: CompanionError) : Exception(error.message)

/**
 * A typed facade over [CompanionSession], port of CompanionClient.swift: each
 * request becomes a suspend function returning the reply's payload.
 */
class CompanionClient(private val session: CompanionSession) {
    data class HandshakeResult(
        val compatibility: CompanionProtocolVersion.Compatibility,
        val wantsNotificationPermission: Boolean,
        val peerRevision: Int,
        /** A pre-13 mac omits the field; it only paired with AI on, so unknown means available. */
        val aiAvailable: Boolean,
        val macStatus: CompanionMacStatus?,
    ) {
        val supportsStreaming: Boolean get() = peerRevision >= CompanionProtocolVersion.STREAMING_REVISION
        val supportsKeyInput: Boolean get() = peerRevision >= CompanionProtocolVersion.KEY_INPUT_REVISION
    }

    fun start(
        scope: CoroutineScope,
        onEvent: (HostMessage) -> Unit,
        onClose: (Throwable) -> Unit,
        onMedia: ((CompanionMediaFrame) -> Unit)? = null,
    ) = session.start(scope, onEvent, onClose, onMedia)

    /** Sends [message] and returns its reply as [T], throwing the mac's error or on a mismatched reply. */
    private suspend inline fun <reified T : HostMessage> call(message: ClientMessage): T =
        when (val reply = session.request(message)) {
            is T -> reply
            is HostMessage.Error -> throw CompanionErrorException(reply.error)
            else -> throw CompanionErrorException(
                CompanionError(CompanionError.Code.BAD_REQUEST, "Unexpected reply to ${message::class.simpleName}"),
            )
        }

    suspend fun ping() {
        call<HostMessage.Pong>(ClientMessage.Ping)
    }

    /** Version handshake. Call first, before any other request. */
    suspend fun handshakeVersion(): HandshakeResult {
        val reply = call<HostMessage.Hello>(ClientMessage.Hello(REVISION, CompanionProtocolVersion.MINIMUM_PEER))
        return HandshakeResult(
            compatibility = CompanionProtocolVersion.evaluate(reply.revision, reply.minimumPeer, localRevision = REVISION),
            wantsNotificationPermission = reply.wantsNotificationPermission ?: false,
            peerRevision = reply.revision,
            aiAvailable = reply.aiAvailable ?: true,
            macStatus = reply.macStatus,
        )
    }

    /** Couriers the relay room secret to the mac and waits for its ack. */
    suspend fun registerRoomSecret(secret: ByteArray) {
        call<HostMessage.RelayRoomSecretStored>(ClientMessage.RelayRoomSecret(secret))
    }

    suspend fun listChatsAndSessions(): HostMessage.ChatsAndSessions =
        call(ClientMessage.ListChatsAndSessions)

    suspend fun createChat(title: String, mode: CompanionNewChatMode): CompanionChatListEntry =
        call<HostMessage.ChatCreated>(ClientMessage.CreateChat(title, mode)).entry

    suspend fun deleteChat(chatID: String) = session.send(ClientMessage.DeleteChat(chatID))

    /** Deletes these messages; the Mac echoes messagesRemoved to every client. Revision 12+. */
    suspend fun deleteMessages(chatID: String, messageIDs: List<UUID>) =
        session.send(ClientMessage.DeleteMessages(chatID, messageIDs))

    /** Revision 5+. */
    suspend fun setChatMuted(chatID: String, muted: Boolean) = session.send(ClientMessage.SetChatMuted(chatID, muted))

    suspend fun sessionTree(): CompanionSessionTree = call<HostMessage.SessionTree>(ClientMessage.FetchSessionTree).tree

    suspend fun workgroupInfo(id: String): CompanionWorkgroupInfo = call<HostMessage.WorkgroupInfo>(ClientMessage.FetchWorkgroupInfo(id)).info

    suspend fun sessionScreenInfo(guid: String): CompanionSessionScreenInfo =
        call<HostMessage.SessionScreenInfo>(ClientMessage.FetchSessionScreenInfo(guid)).info

    suspend fun resolveMentions(identifiers: List<String>): List<CompanionMentionResolution> =
        call<HostMessage.MentionsResolved>(ClientMessage.ResolveMentions(identifiers)).resolutions

    /** Answers a selectSessionRequest; a null guid declines. */
    suspend fun sendSelectSessionResponse(chatID: String, originalMessage: Message, sessionGuid: String?, terminal: Boolean) =
        session.send(ClientMessage.SelectSessionResponse(chatID, originalMessage, sessionGuid, terminal))

    /** The phone's push capability, sent after every connection. Sandbox is an APNs notion: always false here. */
    suspend fun sendPushStatus(authorization: CompanionPushAuthorization, token: ByteArray?, relaySecret: ByteArray?) =
        session.send(ClientMessage.PushStatus(authorization, token, relaySecret, sandbox = false))

    suspend fun sendNotificationPermissionResponse(requestID: ULong, authorization: CompanionPushAuthorization) =
        session.send(ClientMessage.NotificationPermissionResponse(requestID, authorization))

    /** What's new since the floors, for a wakeup push; [nonce] tells the Mac its own push is being answered. */
    suspend fun syncSince(messageSeq: Long, alertSeq: Long, limit: Int, nonce: String?): HostMessage.SyncSince =
        call(ClientMessage.SyncSince(messageSeq, alertSeq, limit, nonce))

    suspend fun sendLinkSession(chatID: String, sessionGuid: String, terminal: Boolean) =
        session.send(ClientMessage.LinkSession(chatID, sessionGuid, terminal))

    /** Subscribes to a chat and returns its history, with the newest sequence number in it. */
    suspend fun subscribe(chatID: String): HostMessage.History = call(ClientMessage.Subscribe(chatID))

    suspend fun unsubscribe(chatID: String) = session.send(ClientMessage.Unsubscribe(chatID))

    suspend fun publish(message: Message, toChatID: String) =
        session.send(ClientMessage.Publish(message, toChatID, partial = false))

    suspend fun sendRemoteCommandDecision(chatID: String, messageUniqueID: UUID, decision: CompanionRemoteCommandDecision) =
        session.send(ClientMessage.RemoteCommandDecision(chatID, messageUniqueID, decision))

    suspend fun startSessionStream(guid: String, params: CompanionStreamParams): CompanionStreamStarted =
        call<HostMessage.StreamStarted>(ClientMessage.StartSessionStream(guid, params)).started

    suspend fun stopSessionStream(streamID: UInt) = session.send(ClientMessage.StopSessionStream(streamID))

    suspend fun requestKeyframe(streamID: UInt) = session.send(ClientMessage.RequestKeyframe(streamID))

    suspend fun sendStreamAck(streamID: UInt, lastPTSMilliseconds: ULong, queueDepth: Int) =
        session.send(ClientMessage.StreamAck(streamID, lastPTSMilliseconds, queueDepth))

    suspend fun reportScrollWheel(streamID: UInt, up: Boolean, lines: Int) =
        session.send(ClientMessage.ReportScrollWheel(streamID, up, lines))

    suspend fun historyTile(streamID: UInt, firstAbsLine: Long, lineCount: Int, generation: UInt): CompanionHistoryTile =
        call<HostMessage.HistoryTile>(ClientMessage.FetchHistoryTile(streamID, firstAbsLine, lineCount, generation)).tile

    suspend fun selectionGesture(streamID: UInt, phase: CompanionSelectionPhase, mode: CompanionSelectionMode, point: CompanionSelectionPoint) =
        session.send(ClientMessage.SelectionGesture(streamID, phase, mode, point))

    suspend fun clearSelection(streamID: UInt) = session.send(ClientMessage.ClearSelection(streamID))

    suspend fun selectAll(streamID: UInt) = session.send(ClientMessage.SelectAllInStream(streamID))

    /** The session's selected text, or "" when nothing is selected. */
    suspend fun copySelection(sessionGuid: String): String =
        call<HostMessage.SelectionText>(ClientMessage.CopySelection(sessionGuid)).text

    suspend fun browserTap(streamID: UInt, x: Double, y: Double) = session.send(ClientMessage.BrowserTap(streamID, x, y))

    suspend fun browserScroll(streamID: UInt, x: Double, y: Double, deltaX: Double, deltaY: Double) =
        session.send(ClientMessage.BrowserScroll(streamID, x, y, deltaX, deltaY))

    suspend fun browserGoBack(streamID: UInt) = session.send(ClientMessage.BrowserGoBack(streamID))

    suspend fun browserGoForward(streamID: UInt) = session.send(ClientMessage.BrowserGoForward(streamID))

    suspend fun browserReload(streamID: UInt) = session.send(ClientMessage.BrowserReload(streamID))

    suspend fun browserStopLoading(streamID: UInt) = session.send(ClientMessage.BrowserStopLoading(streamID))

    /** Opens [text] if it looks like an address, and searches for it otherwise. */
    suspend fun browserLoad(streamID: UInt, text: String) = session.send(ClientMessage.BrowserLoad(streamID, text))

    suspend fun answerLaunchPrompt(streamID: UInt, promptID: String, buttonID: String, text: String?) =
        session.send(ClientMessage.AnswerLaunchPrompt(streamID, promptID, buttonID, text))

    suspend fun sendKey(sessionGuid: String, event: CompanionKeyEvent) =
        session.send(ClientMessage.SendKey(sessionGuid, event))

    suspend fun pasteText(sessionGuid: String, text: String) =
        session.send(ClientMessage.PasteText(sessionGuid, text))

    suspend fun resizeSession(sessionGuid: String, columns: Int, rows: Int) =
        session.send(ClientMessage.ResizeSession(sessionGuid, columns, rows))

    suspend fun answerModalAlert(alertID: String, buttonIndex: Int, suppress: Boolean, inputs: Map<String, String>) =
        session.send(ClientMessage.AnswerModalAlert(alertID, buttonIndex, suppress, inputs.ifEmpty { null }))

    /** Tells the mac this device is unpairing; send before [close]. */
    suspend fun sendUnpairing() = session.send(ClientMessage.Unpairing)

    suspend fun close() = session.close()

    val isOpen: Boolean get() = session.isOpen

    companion object {
        /**
         * The revision this app implements, which may trail the wire module's
         * CURRENT. The Mac sends a phone only what its revision understands, so
         * claiming more would have it compute and send things this app throws away.
         */
        const val REVISION = CompanionProtocolVersion.ROW_LAYOUT_REVISION
    }
}
