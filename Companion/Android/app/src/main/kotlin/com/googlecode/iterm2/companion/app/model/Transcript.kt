package com.googlecode.iterm2.companion.app.model

import com.googlecode.iterm2.companion.wire.LlmAttachment
import com.googlecode.iterm2.companion.wire.Message
import com.googlecode.iterm2.companion.wire.Participant
import java.util.UUID

/** Messages the Mac sends for bookkeeping, never shown. Mirrors Message.hiddenFromClient in Swift. */
val Message.hiddenFromClient: Boolean
    get() = when (content) {
        is Message.Content.RemoteCommandResponse, is Message.Content.RenameChat, is Message.Content.Commit,
        is Message.Content.SetPermissions, is Message.Content.VectorStoreCreated, is Message.Content.UserCommand,
        -> true
        else -> false
    }

/**
 * Applies host deliveries to a chat transcript, as AppModel.apply does on iOS:
 * a streaming delta extends the bubble its uuid names (starting one if needed),
 * a commit is ignored, and any other message replaces the one with its id or is
 * appended.
 */
object Transcript {
    fun apply(message: Message, transcript: List<Message>, chatID: String): List<Message> {
        if (message.hiddenFromClient) return transcript
        return when (val content = message.content) {
            is Message.Content.Append ->
                applyDelta(content.uuid, transcript) { appendText(it, content.string) }
                    ?: (transcript + agentMessage(chatID, content.uuid, message, Message.Content.Markdown(content.string)))
            is Message.Content.AppendAttachment ->
                applyDelta(content.uuid, transcript) { appendAttachment(it, content.attachment) }
                    ?: (
                        transcript + agentMessage(
                            chatID, content.uuid, message,
                            Message.Content.Multipart(listOf(Message.Subpart.Attachment(content.attachment))),
                        )
                        )
            else -> {
                val index = transcript.indexOfFirst { it.uniqueID == message.uniqueID }
                if (index >= 0) transcript.toMutableList().also { it[index] = message } else transcript + message
            }
        }
    }

    /** Returns the updated transcript, or null when no message has [id]. */
    private fun applyDelta(
        id: UUID,
        transcript: List<Message>,
        mutate: (Message.Content) -> Message.Content?,
    ): List<Message>? {
        val index = transcript.indexOfFirst { it.uniqueID == id }
        if (index < 0) return null
        val target = transcript[index]
        val updated = mutate(target.content) ?: return transcript
        return transcript.toMutableList().also { it[index] = target.copy(content = updated) }
    }

    private fun agentMessage(chatID: String, id: UUID, delta: Message, content: Message.Content) =
        Message(chatID = chatID, author = Participant.AGENT, content = content, sentDate = delta.sentDate, uniqueID = id)

    /** Message.append(_:useMarkdownIfAmbiguous: true) in Swift; null for content that can't take text. */
    private fun appendText(content: Message.Content, chunk: String): Message.Content? =
        when (content) {
            is Message.Content.PlainText -> Message.Content.PlainText(content.text + chunk)
            is Message.Content.Markdown -> Message.Content.Markdown(content.text + chunk)
            is Message.Content.Multipart -> {
                val parts = content.subparts
                val replaced = when (val last = parts.lastOrNull()) {
                    is Message.Subpart.Markdown -> parts.dropLast(1) + Message.Subpart.Markdown(last.text + chunk)
                    is Message.Subpart.PlainText -> parts.dropLast(1) + Message.Subpart.PlainText(last.text + chunk)
                    else -> parts + Message.Subpart.Markdown(chunk)
                }
                content.copy(subparts = replaced)
            }
            else -> null
        }

    private fun appendAttachment(content: Message.Content, attachment: LlmAttachment): Message.Content? =
        when (content) {
            is Message.Content.PlainText ->
                Message.Content.Multipart(listOf(Message.Subpart.PlainText(content.text), Message.Subpart.Attachment(attachment)))
            is Message.Content.Markdown ->
                Message.Content.Multipart(listOf(Message.Subpart.Markdown(content.text), Message.Subpart.Attachment(attachment)))
            is Message.Content.Multipart -> {
                val last = (content.subparts.lastOrNull() as? Message.Subpart.Attachment)?.attachment
                val merged = last?.let { mergeCode(it, attachment) }
                if (merged != null) {
                    content.copy(subparts = content.subparts.dropLast(1) + Message.Subpart.Attachment(merged))
                } else {
                    content.copy(subparts = content.subparts + Message.Subpart.Attachment(attachment))
                }
            }
            else -> null
        }

    /**
     * Streamed code with the same id merges into one block, as Attachment.appending
     * does in Swift. (Swift also merges files and status updates; the MVP shows
     * those as separate parts.)
     */
    private fun mergeCode(lhs: LlmAttachment, rhs: LlmAttachment): LlmAttachment? {
        val l = lhs.type as? LlmAttachment.Type.Code ?: return null
        val r = rhs.type as? LlmAttachment.Type.Code ?: return null
        if (lhs.id != rhs.id) return null
        return lhs.copy(type = LlmAttachment.Type.Code(l.text + r.text))
    }
}
