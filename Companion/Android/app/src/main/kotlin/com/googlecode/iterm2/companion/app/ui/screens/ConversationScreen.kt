package com.googlecode.iterm2.companion.app.ui.screens

import android.util.LruCache
import com.googlecode.iterm2.companion.app.model.decodeDownsampled
import kotlinx.coroutines.withContext
import kotlinx.coroutines.Dispatchers
import androidx.compose.runtime.produceState
import android.graphics.Bitmap
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.AttachFile
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.NotificationsOff
import androidx.compose.material.icons.filled.PlayCircle
import androidx.compose.material.icons.filled.Terminal
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.googlecode.iterm2.companion.app.R
import com.googlecode.iterm2.companion.app.model.AppModel
import com.googlecode.iterm2.companion.app.model.detail
import com.googlecode.iterm2.companion.app.model.permissionCategory
import com.googlecode.iterm2.companion.app.ui.MentionTarget
import com.googlecode.iterm2.companion.app.ui.RichMessageText
import com.googlecode.iterm2.companion.wire.ClientLocal
import com.googlecode.iterm2.companion.wire.CompanionRemoteCommandDecision
import com.googlecode.iterm2.companion.wire.LlmAttachment
import com.googlecode.iterm2.companion.wire.LlmStatusUpdate
import com.googlecode.iterm2.companion.wire.Message
import com.googlecode.iterm2.companion.wire.Participant
import com.googlecode.iterm2.companion.wire.RemoteCommand
import com.googlecode.iterm2.companion.wire.RemoteCommandPayload
import com.googlecode.iterm2.companion.wire.UserCommand

/** One chat: its transcript, a composer that can @-mention sessions, and the chat's own actions. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ConversationScreen(model: AppModel, chatID: String, onBack: () -> Unit) {
    val draft = remember(chatID) { model.draft(chatID) }
    val listState = rememberLazyListState()
    val messages = model.messages
    LaunchedEffect(messages.size, model.isAgentTyping) {
        val count = messages.size + if (model.isAgentTyping) 1 else 0
        if (count > 0) listState.animateScrollToItem(count - 1)
    }
    // Offer to go to the bound session only once the Mac confirms it still exists.
    LaunchedEffect(chatID) { model.probeBoundSessionLiveness(chatID) }
    val title = model.chatTitle(chatID).ifEmpty { stringResource(R.string.chat_default_title) }
    val boundGuid = model.chats.firstOrNull { it.chat.id == chatID }?.chat?.terminalSessionGuid
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(title, maxLines = 1) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back))
                    }
                },
                actions = {
                    if (boundGuid != null && model.boundSessionLive[chatID] == true) {
                        IconButton(onClick = {
                            model.openSession(boundGuid, model.sessions.firstOrNull { it.guid == boundGuid }?.name ?: title)
                        }) {
                            Icon(Icons.Filled.Terminal, contentDescription = stringResource(R.string.go_to_session))
                        }
                    }
                    // An older Mac doesn't keep the muted set; a toggle there would do nothing.
                    if (model.macSupportsChatMuting) {
                        val muted = model.isChatMuted(chatID)
                        IconButton(onClick = { model.setChatMuted(chatID, !muted) }) {
                            Icon(
                                if (muted) Icons.Filled.NotificationsOff else Icons.Filled.Notifications,
                                contentDescription = stringResource(if (muted) R.string.chat_unmute else R.string.chat_mute),
                            )
                        }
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
                    contentPadding = PaddingValues(12.dp),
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
            ChatComposerBar(
                draft = draft,
                placeholder = stringResource(R.string.message_placeholder),
                // Composing asks the AI, so it waits while AI is off on the Mac.
                enabled = model.aiAvailable,
                tree = model.sessionTree,
                treeError = model.sessionTreeError,
                onRefreshTree = model::refreshSessionTree,
                onPreview = model::openSession,
                dictation = model.dictation,
                onSend = model::send,
            )
        }
    }
    model.sessionPicker?.let { request -> SessionPicker(model, request) }
}

/** Lists the Mac's sessions so a selectSessionRequest can be answered from the phone. */
@Composable
private fun SessionPicker(model: AppModel, request: AppModel.SessionPickerRequest) {
    AlertDialog(
        onDismissRequest = model::dismissSessionPicker,
        title = { Text(stringResource(R.string.select_a_session)) },
        text = {
            if (model.sessions.isEmpty()) {
                Text(stringResource(R.string.no_sessions_available), color = MaterialTheme.colorScheme.onSurfaceVariant)
            } else {
                LazyColumn(Modifier.heightIn(max = 420.dp)) {
                    items(model.sessions, key = { it.guid }) { session ->
                        Column(
                            Modifier.fillMaxWidth()
                                .clickable { model.respondSelectSession(request.requestMessageID, request.original, request.terminal, session.guid) }
                                .padding(vertical = 10.dp),
                        ) {
                            Text(session.name)
                            if (session.subtitle.isNotEmpty()) {
                                Text(session.subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                    }
                }
            }
        },
        confirmButton = {},
        dismissButton = { TextButton(onClick = model::dismissSessionPicker) { Text(stringResource(R.string.cancel)) } },
    )
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun MessageRow(model: AppModel, message: Message) {
    val content = message.content
    if (content is Message.Content.ClientLocal || content is Message.Content.WatcherEvent) {
        SystemNotice { MessageBody(model, message) }
        return
    }
    val isUser = message.author == Participant.USER
    // Only your own messages, and only on a Mac that applies deletion: an older one would ignore it.
    val canDelete = isUser && model.macSupportsMessageDeletion
    var menu by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth(), horizontalAlignment = if (isUser) Alignment.End else Alignment.Start) {
        Box {
            Column(
                Modifier.widthIn(max = 520.dp)
                    .clip(RoundedCornerShape(16.dp))
                    .background(if (isUser) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceVariant)
                    .then(if (canDelete) Modifier.combinedClickable(onLongClick = { menu = true }, onClick = {}) else Modifier)
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (canDelete) MessageBody(model, message) else SelectionContainer { MessageBody(model, message) }
            }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.delete_from_here)) },
                    leadingIcon = { Icon(Icons.Filled.Delete, contentDescription = null) },
                    onClick = {
                        menu = false
                        model.deleteMessagesFrom(message)
                    },
                )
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
private fun SystemNotice(content: @Composable () -> Unit) {
    Box(Modifier.fillMaxWidth().padding(horizontal = 24.dp), contentAlignment = Alignment.Center) {
        Box(
            Modifier.clip(RoundedCornerShape(10.dp))
                .background(MaterialTheme.colorScheme.surfaceContainerHigh)
                .border(0.5.dp, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(10.dp))
                .padding(horizontal = 12.dp, vertical = 6.dp),
        ) {
            MaterialTheme(typography = MaterialTheme.typography.copy(bodyLarge = MaterialTheme.typography.bodySmall)) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) { content() }
            }
        }
    }
}

/** Text with @-mentions linked; tapping one opens its session or workgroup. */
@Composable
private fun Rich(model: AppModel, text: String, markdown: Boolean) {
    RichMessageText(
        text = text,
        markdown = markdown,
        resolutions = model.mentionResolutions,
        defunctText = stringResource(R.string.mention_defunct),
        linkColor = MaterialTheme.colorScheme.primary,
        onMention = { target ->
            when (target) {
                is MentionTarget.Session -> model.openSession(target.guid, target.name)
                is MentionTarget.Workgroup -> model.openWorkgroup(target.id, target.name)
            }
        },
    )
}

@Composable
private fun MessageBody(model: AppModel, message: Message) {
    when (val content = message.content) {
        is Message.Content.PlainText -> Rich(model, content.text, markdown = false)
        is Message.Content.Markdown -> Rich(model, content.text, markdown = true)
        is Message.Content.Multipart -> Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            content.subparts.forEach { part ->
                when (part) {
                    is Message.Subpart.PlainText -> Rich(model, part.text, markdown = false)
                    is Message.Subpart.Markdown -> Rich(model, part.text, markdown = true)
                    is Message.Subpart.Attachment -> AttachmentView(part.attachment)
                    // Context rides along for the model, not for display.
                    is Message.Subpart.Context -> Unit
                }
            }
        }
        is Message.Content.ExplanationResponse -> Rich(model, content.markdown.ifEmpty { content.response.mainResponse.orEmpty() }, markdown = true)
        is Message.Content.ExplanationRequest -> Text(content.request.question)
        is Message.Content.TerminalCommand -> Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(content.command.command, fontFamily = FontFamily.Monospace)
            if (content.command.output.isNotEmpty()) {
                Text(
                    content.command.output,
                    fontFamily = FontFamily.Monospace,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
        is Message.Content.SelectSessionRequest -> Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(stringResource(if (content.terminal) R.string.select_session_terminal else R.string.select_session_browser))
            ActionButtons(
                model,
                message,
                ActionButton(stringResource(R.string.select_a_session)) { model.beginSelectSession(message, content.message, content.terminal) },
                ActionButton(stringResource(R.string.cancel), destructive = true) {
                    model.respondSelectSession(message.uniqueID, content.message, content.terminal, null)
                },
            )
        }
        is Message.Content.RemoteCommandRequest -> when (val payload = content.payload) {
            is RemoteCommandPayload.External -> Row(verticalAlignment = Alignment.Top) {
                Icon(Icons.Filled.PlayCircle, contentDescription = null, modifier = Modifier.padding(top = 2.dp).size(18.dp))
                Spacer(Modifier.width(6.dp))
                Rich(model, payload.command.markdownDescription, markdown = true)
            }
            is RemoteCommandPayload.Classic -> ClassicCommandRequest(model, message, payload.command, content.safe)
        }
        is Message.Content.WatcherEvent -> Text(content.update.detail, textAlign = TextAlign.Center)
        is Message.Content.ClientLocal -> ClientLocalView(model, message, content.clientLocal.action)
        Message.Content.Unsupported -> Text(stringResource(R.string.unsupported_message), fontStyle = FontStyle.Italic)
        // Deltas are folded into their bubble by the model; the rest is bookkeeping the Mac filters before sending.
        else -> Unit
    }
}

@Composable
private fun ClassicCommandRequest(model: AppModel, message: Message, command: RemoteCommand, safe: Boolean?) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        if (safe == false) {
            Row(verticalAlignment = Alignment.Top) {
                Icon(Icons.Filled.Warning, contentDescription = null, tint = WARNING, modifier = Modifier.padding(top = 2.dp).size(18.dp))
                Spacer(Modifier.width(6.dp))
                Text(stringResource(R.string.command_flagged), fontWeight = FontWeight.SemiBold, color = WARNING)
            }
        }
        CommandDescription(command)
        Text(
            stringResource(R.string.command_permission_question, command.content.permissionCategory.rawValue),
            style = MaterialTheme.typography.bodyMedium,
        )
        ActionButtons(
            model,
            message,
            ActionButton(stringResource(R.string.command_allow_once)) { model.respondRemoteCommand(message, CompanionRemoteCommandDecision.ALLOW_ONCE) },
            ActionButton(stringResource(R.string.command_allow_always)) { model.respondRemoteCommand(message, CompanionRemoteCommandDecision.ALLOW_ALWAYS) },
            ActionButton(stringResource(R.string.command_deny_once), destructive = true) {
                model.respondRemoteCommand(message, CompanionRemoteCommandDecision.DENY_ONCE)
            },
            ActionButton(stringResource(R.string.command_deny_always), destructive = true) {
                model.respondRemoteCommand(message, CompanionRemoteCommandDecision.DENY_ALWAYS)
            },
        )
    }
}

@Composable
private fun CommandDescription(command: RemoteCommand) {
    Column {
        Text(stringResource(R.string.message_command_request, command.content.permissionCategory.rawValue))
        command.detail?.let { Text(it, fontFamily = FontFamily.Monospace) }
    }
}

@Composable
private fun ClientLocalView(model: AppModel, message: Message, action: ClientLocal.Action) {
    val emphasis = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold)
    when (action) {
        is ClientLocal.Action.Notice -> Text(action.text, textAlign = TextAlign.Center)
        ClientLocal.Action.PickingSession -> Text(stringResource(R.string.selecting_session))
        is ClientLocal.Action.ExecutingCommand -> Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Filled.PlayCircle, contentDescription = null, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(6.dp))
            CommandDescription(action.command)
        }
        is ClientLocal.Action.StreamingChanged -> Text(
            stringResource(if (action.state == ClientLocal.Action.StreamingState.ACTIVE) R.string.streaming_active else R.string.streaming_stopped),
        )
        is ClientLocal.Action.OfferLink -> InteractiveCard {
            val name = action.name ?: action.guid
            Text(stringResource(if (action.terminal) R.string.offer_link_terminal else R.string.offer_link_browser, name), style = emphasis)
            Text(stringResource(if (action.terminal) R.string.offer_link_terminal_body else R.string.offer_link_browser_body))
            ActionButtons(model, message, ActionButton(stringResource(R.string.link)) { model.linkSession(message, action.guid, action.terminal) })
        }
        is ClientLocal.Action.Permissions -> Text(stringResource(R.string.permissions_updated))
        is ClientLocal.Action.WorkgroupPermissionRequest -> InteractiveCard {
            val question = if (action.workgroupID.startsWith("session:")) R.string.workgroup_permission_session else R.string.workgroup_permission_workgroup
            Text(stringResource(question, action.workgroupName), style = emphasis)
            if (action.summary.isNotEmpty()) Text(action.summary)
            ActionButtons(
                model,
                message,
                ActionButton(stringResource(R.string.approve)) {
                    model.respondUserCommand(message, UserCommand.WorkgroupPermissionResponse(action.requestID, approved = true))
                },
                ActionButton(stringResource(R.string.deny), destructive = true) {
                    model.respondUserCommand(message, UserCommand.WorkgroupPermissionResponse(action.requestID, approved = false))
                },
            )
        }
        is ClientLocal.Action.EnableOrchestrationRequest -> InteractiveCard {
            Text(stringResource(R.string.enable_orchestration_title), style = emphasis)
            Text(stringResource(R.string.enable_orchestration_body))
            ActionButtons(
                model,
                message,
                ActionButton(stringResource(R.string.enable_orchestration)) {
                    model.respondUserCommand(message, UserCommand.EnableOrchestrationResponse(action.requestID, approved = true))
                },
                ActionButton(stringResource(R.string.not_now), destructive = true) {
                    model.respondUserCommand(message, UserCommand.EnableOrchestrationResponse(action.requestID, approved = false))
                },
            )
        }
        ClientLocal.Action.OfferOrchestration -> Text(stringResource(R.string.offer_orchestration), textAlign = TextAlign.Center)
        is ClientLocal.Action.OrchestrationPermissionGranted -> InteractiveCard {
            Text(stringResource(R.string.orchestration_granted_title, action.name), style = emphasis)
            Text(stringResource(R.string.orchestration_granted_body))
            ActionButtons(
                model,
                message,
                ActionButton(stringResource(R.string.revoke), destructive = true) {
                    model.respondUserCommand(message, UserCommand.RevokeOrchestrationPermission(action.scope))
                },
            )
        }
    }
}

@Composable
private fun InteractiveCard(content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp), horizontalAlignment = Alignment.Start) { content() }
}

private class ActionButton(val title: String, val destructive: Boolean = false, val onClick: () -> Unit)

/** The buttons under an interactive message; disabled once answered, since each request takes one answer. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ActionButtons(model: AppModel, message: Message, vararg buttons: ActionButton) {
    val answered = message.uniqueID in model.respondedMessageIDs
    FlowRow(
        Modifier.alpha(if (answered) 0.5f else 1f),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        for (button in buttons) {
            OutlinedButton(
                onClick = button.onClick,
                enabled = !answered,
                colors = if (button.destructive) {
                    ButtonDefaults.outlinedButtonColors(contentColor = MaterialTheme.colorScheme.error)
                } else {
                    ButtonDefaults.outlinedButtonColors()
                },
            ) {
                Text(button.title)
            }
        }
    }
}

@Composable
private fun AttachmentView(attachment: LlmAttachment) {
    when (val type = attachment.type) {
        is LlmAttachment.Type.Code -> Text(type.text, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall)
        is LlmAttachment.Type.StatusUpdate -> Text(
            statusText(type.update),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        is LlmAttachment.Type.FileAttachment -> {
            val file = type.file
            val image = if (file.mimeType.startsWith("image/")) rememberAttachmentImage(file.content) else null
            if (image != null) {
                Image(
                    image.asImageBitmap(),
                    contentDescription = file.name,
                    contentScale = ContentScale.Fit,
                    modifier = Modifier.heightIn(max = ATTACHMENT_MAX_HEIGHT_DP.dp).clip(RoundedCornerShape(8.dp)),
                )
            } else {
                FileLabel(file.name)
            }
        }
        is LlmAttachment.Type.FileID -> FileLabel(type.name)
    }
}

@Composable
private fun FileLabel(name: String) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Filled.AttachFile, contentDescription = null, modifier = Modifier.size(16.dp))
        Spacer(Modifier.width(4.dp))
        Text(name)
    }
}

/** Decodes an image attachment at about the size it's shown, off the main thread; null until then, or if it isn't one. */
@Composable
private fun rememberAttachmentImage(bytes: ByteArray): Bitmap? {
    val metrics = LocalResources.current.displayMetrics
    val maxWidth = metrics.widthPixels
    val maxHeight = (ATTACHMENT_MAX_HEIGHT_DP * metrics.density).toInt()
    val key = AttachmentKey(bytes, maxWidth, maxHeight)
    val image by produceState(attachmentImages.get(key), key) {
        if (value == null) {
            value = withContext(Dispatchers.Default) {
                decodeDownsampled(bytes, maxWidth, maxHeight, maxSourcePixels = ATTACHMENT_MAX_SOURCE_PIXELS)
            }?.also { attachmentImages.put(key, it) }
        }
    }
    return image
}

/** Keyed by the very array (a ByteArray's equals is identity), which lives as long as its message. */
private data class AttachmentKey(val bytes: ByteArray, val maxWidth: Int, val maxHeight: Int)

/** Decoded attachments, so a bubble scrolled back into view needn't decode again. */
private val attachmentImages = object : LruCache<AttachmentKey, Bitmap>(16 * 1024 * 1024) {
    override fun sizeOf(key: AttachmentKey, value: Bitmap) = value.allocationByteCount
}

/** Port of LLM.Message.StatusUpdate.displayString. */
@Composable
private fun statusText(update: LlmStatusUpdate): String = when (update) {
    LlmStatusUpdate.WebSearchStarted -> stringResource(R.string.status_web_search_started)
    is LlmStatusUpdate.WebSearchFinished ->
        update.query?.let { stringResource(R.string.status_web_search_finished_query, it) } ?: stringResource(R.string.status_web_search_finished)
    LlmStatusUpdate.CodeInterpreterStarted -> stringResource(R.string.status_code_started)
    LlmStatusUpdate.CodeInterpreterFinished -> stringResource(R.string.status_code_finished)
    is LlmStatusUpdate.ReasoningSummaryUpdate -> update.text
    is LlmStatusUpdate.Multipart -> statusPartsForDisplay(update.parts).map { statusText(it) }.joinToString("\n")
}

/** Keeps the last long update and everything after it, like the Mac. */
internal fun statusPartsForDisplay(parts: List<LlmStatusUpdate>): List<LlmStatusUpdate> {
    fun explode(u: LlmStatusUpdate): List<LlmStatusUpdate> = if (u is LlmStatusUpdate.Multipart) u.parts.flatMap(::explode) else listOf(u)
    val single = parts.flatMap(::explode)
    val keepStart = single.indexOfLast {
        it is LlmStatusUpdate.ReasoningSummaryUpdate || it is LlmStatusUpdate.WebSearchFinished || it == LlmStatusUpdate.CodeInterpreterFinished
    }
    return if (keepStart > 0) single.drop(keepStart) else single
}

private val WARNING = Color(0xFFE65100)

private const val ATTACHMENT_MAX_HEIGHT_DP = 240

/** A photo from a phone is tens of megapixels; far past that is not worth decoding. */
private const val ATTACHMENT_MAX_SOURCE_PIXELS = 100L * 1024 * 1024
