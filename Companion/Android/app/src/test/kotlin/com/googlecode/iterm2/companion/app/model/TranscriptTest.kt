package com.googlecode.iterm2.companion.app.model

import com.googlecode.iterm2.companion.wire.LlmAttachment
import com.googlecode.iterm2.companion.wire.Message
import com.googlecode.iterm2.companion.wire.Participant
import com.googlecode.iterm2.companion.wire.WireDate
import org.junit.Assert.assertEquals
import org.junit.Test
import java.util.UUID

class TranscriptTest {
    private val chat = "chat-1"

    private fun message(content: Message.Content, id: UUID = UUID.randomUUID(), author: Participant = Participant.AGENT) =
        Message(chatID = chat, author = author, content = content, sentDate = WireDate.ofEpochMillis(0), uniqueID = id)

    private fun apply(vararg messages: Message): List<Message> =
        messages.fold(emptyList()) { acc, m -> Transcript.apply(m, acc, chat) }

    @Test
    fun streamedDeltasBuildOneMarkdownBubble() {
        val bubble = UUID.randomUUID()
        val transcript = apply(
            message(Message.Content.Append("Hel", bubble)),
            message(Message.Content.Append("lo", bubble)),
            message(Message.Content.Commit(bubble)),
        )
        assertEquals(1, transcript.size)
        assertEquals(bubble, transcript[0].uniqueID)
        assertEquals(Participant.AGENT, transcript[0].author)
        assertEquals(Message.Content.Markdown("Hello"), transcript[0].content)
    }

    @Test
    fun aDeltaExtendsTheLastTextSubpart() {
        val bubble = UUID.randomUUID()
        val code = LlmAttachment(inline = true, id = "ci_1", type = LlmAttachment.Type.Code("x"))
        val transcript = apply(
            message(Message.Content.Multipart(listOf(Message.Subpart.PlainText("a"))), id = bubble),
            message(Message.Content.Append("b", bubble)),
            message(Message.Content.AppendAttachment(code, bubble)),
            message(Message.Content.AppendAttachment(code.copy(type = LlmAttachment.Type.Code("y")), bubble)),
            message(Message.Content.Append("c", bubble)),
        )
        assertEquals(
            Message.Content.Multipart(
                listOf(
                    Message.Subpart.PlainText("ab"),
                    Message.Subpart.Attachment(code.copy(type = LlmAttachment.Type.Code("xy"))),
                    Message.Subpart.Markdown("c"),
                ),
            ),
            transcript.single().content,
        )
    }

    @Test
    fun aMessageWithAKnownIDReplacesIt() {
        val id = UUID.randomUUID()
        val transcript = apply(
            message(Message.Content.PlainText("draft"), id = id),
            message(Message.Content.PlainText("other")),
            message(Message.Content.PlainText("final"), id = id),
        )
        assertEquals(listOf("final", "other"), transcript.map { (it.content as Message.Content.PlainText).text })
    }

    @Test
    fun hiddenMessagesAreDropped() {
        val transcript = apply(
            message(Message.Content.RenameChat("New title")),
            message(Message.Content.VectorStoreCreated("vs")),
        )
        assertEquals(0, transcript.size)
    }
}
