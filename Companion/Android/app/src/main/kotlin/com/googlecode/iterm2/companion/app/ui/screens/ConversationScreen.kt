package com.googlecode.iterm2.companion.app.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.googlecode.iterm2.companion.app.R
import com.googlecode.iterm2.companion.app.model.AppModel
import com.googlecode.iterm2.companion.app.model.detail
import com.googlecode.iterm2.companion.app.model.permissionCategory
import com.googlecode.iterm2.companion.wire.ClientLocal
import com.googlecode.iterm2.companion.wire.CompanionRemoteCommandDecision
import com.googlecode.iterm2.companion.wire.LlmAttachment
import com.googlecode.iterm2.companion.wire.Message
import com.googlecode.iterm2.companion.wire.Participant
import com.googlecode.iterm2.companion.wire.RemoteCommandPayload

/** One chat: its transcript and a composer. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ConversationScreen(model: AppModel, chatID: String, onBack: () -> Unit) {
    var draft by rememberSaveable(chatID) { mutableStateOf("") }
    val listState = rememberLazyListState()
    val messages = model.messages
    LaunchedEffect(messages.size, model.isAgentTyping) {
        val count = messages.size + if (model.isAgentTyping) 1 else 0
        if (count > 0) listState.animateScrollToItem(count - 1)
    }
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(model.chatTitle(chatID).ifEmpty { stringResource(R.string.chat_default_title) }, maxLines = 1) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back))
                    }
                },
            )
        },
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).imePadding()) {
            ConnectionBanner(model)
            model.conversationError?.let {
                Text(
                    it,
                    color = MaterialTheme.colorScheme.onErrorContainer,
                    modifier = Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.errorContainer).padding(12.dp),
                )
            }
            Box(Modifier.weight(1f).fillMaxWidth()) {
                if (model.isLoadingConversation && messages.isEmpty()) {
                    CircularProgressIndicator(Modifier.align(Alignment.Center))
                }
                LazyColumn(
                    state = listState,
                    modifier = Modifier.fillMaxSize(),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                    contentPadding = androidx.compose.foundation.layout.PaddingValues(12.dp),
                ) {
                    items(messages, key = { it.uniqueID }) { message ->
                        MessageRow(model, message)
                    }
                    if (model.isAgentTyping) {
                        item {
                            Text(
                                stringResource(R.string.agent_typing),
                                fontStyle = FontStyle.Italic,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }
            }
            Row(Modifier.fillMaxWidth().padding(8.dp), verticalAlignment = Alignment.CenterVertically) {
                OutlinedTextField(
                    value = draft,
                    onValueChange = { draft = it },
                    placeholder = { Text(stringResource(R.string.message_placeholder)) },
                    modifier = Modifier.weight(1f),
                    maxLines = 6,
                )
                IconButton(
                    onClick = {
                        model.send(draft)
                        draft = ""
                    },
                    enabled = draft.isNotBlank(),
                ) {
                    Icon(Icons.AutoMirrored.Filled.Send, contentDescription = stringResource(R.string.send))
                }
            }
        }
    }
}

@Composable
private fun MessageRow(model: AppModel, message: Message) {
    val content = message.content
    if (content is Message.Content.ClientLocal || content is Message.Content.WatcherEvent) {
        val text = systemNoticeText(content) ?: return
        Text(
            text,
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.fillMaxWidth().padding(horizontal = 24.dp),
        )
        return
    }
    val isUser = message.author == Participant.USER
    Column(Modifier.fillMaxWidth(), horizontalAlignment = if (isUser) Alignment.End else Alignment.Start) {
        Column(
            Modifier.widthIn(max = 520.dp)
                .background(
                    if (isUser) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceVariant,
                    RoundedCornerShape(16.dp),
                )
                .padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            SelectionContainer { MessageBody(content) }
            if (content is Message.Content.RemoteCommandRequest) {
                CommandRequest(model, message, content)
            }
        }
        if (message.uniqueID in model.failedMessageIDs) {
            Text(
                stringResource(R.string.message_not_sent),
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.error,
                modifier = Modifier.padding(top = 4.dp).clickable { model.resend(message) },
            )
        }
    }
}

@Composable
private fun MessageBody(content: Message.Content) {
    when (content) {
        is Message.Content.PlainText -> Text(content.text)
        is Message.Content.Markdown -> Text(content.text)
        is Message.Content.Multipart -> Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            content.subparts.forEach { part ->
                when (part) {
                    is Message.Subpart.PlainText -> Text(part.text)
                    is Message.Subpart.Markdown -> Text(part.text)
                    is Message.Subpart.Attachment -> AttachmentView(part.attachment)
                    is Message.Subpart.Context -> Unit
                }
            }
        }
        is Message.Content.ExplanationResponse -> Text(content.markdown.ifEmpty { content.response.mainResponse.orEmpty() })
        is Message.Content.ExplanationRequest -> Text(content.request.question)
        is Message.Content.TerminalCommand -> Column {
            Text(stringResource(R.string.message_terminal_command, content.command.command), fontFamily = FontFamily.Monospace)
            if (content.command.output.isNotEmpty()) {
                Text(content.command.output, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall)
            }
        }
        is Message.Content.SelectSessionRequest -> Text(stringResource(R.string.message_select_session))
        is Message.Content.RemoteCommandRequest -> when (val payload = content.payload) {
            is RemoteCommandPayload.External -> Text(payload.command.markdownDescription)
            is RemoteCommandPayload.Classic -> Column {
                if (content.safe == false) {
                    Text(stringResource(R.string.command_flagged), fontWeight = FontWeight.SemiBold, color = Color(0xFFE65100))
                }
                Text(stringResource(R.string.message_command_request, payload.command.content.permissionCategory.rawValue))
                payload.command.detail?.let { Text(it, fontFamily = FontFamily.Monospace) }
            }
        }
        Message.Content.Unsupported -> Text(stringResource(R.string.unsupported_message), fontStyle = FontStyle.Italic)
        else -> Unit
    }
}

@Composable
private fun AttachmentView(attachment: LlmAttachment) {
    when (val type = attachment.type) {
        is LlmAttachment.Type.Code -> Text(type.text, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall)
        is LlmAttachment.Type.FileAttachment -> Text(stringResource(R.string.message_attachment, type.file.name))
        is LlmAttachment.Type.FileID -> Text(stringResource(R.string.message_attachment, type.name))
        is LlmAttachment.Type.StatusUpdate -> Unit
    }
}

@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
private fun CommandRequest(model: AppModel, message: Message, content: Message.Content.RemoteCommandRequest) {
    val payload = content.payload as? RemoteCommandPayload.Classic ?: return
    if (message.uniqueID in model.respondedMessageIDs) return
    Text(
        stringResource(R.string.command_permission_question, payload.command.content.permissionCategory.rawValue),
        style = MaterialTheme.typography.bodyMedium,
    )
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        FilledTonalButton(onClick = { model.respondRemoteCommand(message, CompanionRemoteCommandDecision.ALLOW_ONCE) }) {
            Text(stringResource(R.string.command_allow_once))
        }
        FilledTonalButton(onClick = { model.respondRemoteCommand(message, CompanionRemoteCommandDecision.ALLOW_ALWAYS) }) {
            Text(stringResource(R.string.command_allow_always))
        }
        OutlinedButton(onClick = { model.respondRemoteCommand(message, CompanionRemoteCommandDecision.DENY_ONCE) }) {
            Text(stringResource(R.string.command_deny_once))
        }
        OutlinedButton(onClick = { model.respondRemoteCommand(message, CompanionRemoteCommandDecision.DENY_ALWAYS) }) {
            Text(stringResource(R.string.command_deny_always))
        }
    }
}

private fun systemNoticeText(content: Message.Content): String? =
    when (content) {
        is Message.Content.WatcherEvent -> content.update.detail
        is Message.Content.ClientLocal -> (content.clientLocal.action as? ClientLocal.Action.Notice)?.text
        else -> null
    }
