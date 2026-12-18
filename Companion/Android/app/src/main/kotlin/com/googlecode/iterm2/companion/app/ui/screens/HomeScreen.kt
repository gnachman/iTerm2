package com.googlecode.iterm2.companion.app.ui.screens

import com.googlecode.iterm2.companion.wire.CompanionMentionResolution
import com.googlecode.iterm2.companion.app.ui.RichMessageText
import androidx.compose.material3.LocalContentColor
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.rememberCoroutineScope
import kotlinx.coroutines.launch
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.material3.SwipeToDismissBoxValue
import androidx.compose.material3.rememberSwipeToDismissBoxState
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.TextButton
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.NotificationsOff
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.LaunchedEffect
import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Chat
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Terminal
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.googlecode.iterm2.companion.app.R
import com.googlecode.iterm2.companion.app.model.AppModel
import com.googlecode.iterm2.companion.wire.CompanionChatListEntry
import com.googlecode.iterm2.companion.wire.CompanionSessionSummary
import java.text.DateFormat
import java.util.Date

/** The paired home: chats and sessions tabs. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun HomeScreen(model: AppModel) {
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(if (model.tab == AppModel.Tab.CHATS) R.string.tab_chats else R.string.tab_sessions)) },
                navigationIcon = {
                    IconButton(onClick = { model.showSettings = true }) {
                        Icon(Icons.Filled.Settings, contentDescription = stringResource(R.string.settings))
                    }
                },
                actions = {
                    if (model.tab == AppModel.Tab.CHATS && model.aiAvailable) {
                        IconButton(onClick = model::beginCreateChat) {
                            Icon(Icons.Filled.Edit, contentDescription = stringResource(R.string.new_chat))
                        }
                    }
                },
            )
        },
        bottomBar = {
            NavigationBar {
                NavigationBarItem(
                    selected = model.tab == AppModel.Tab.CHATS,
                    onClick = { model.tab = AppModel.Tab.CHATS },
                    icon = { Icon(Icons.AutoMirrored.Filled.Chat, contentDescription = null) },
                    label = { Text(stringResource(R.string.tab_chats)) },
                )
                NavigationBarItem(
                    selected = model.tab == AppModel.Tab.SESSIONS,
                    onClick = { model.tab = AppModel.Tab.SESSIONS },
                    icon = { Icon(Icons.Filled.Terminal, contentDescription = null) },
                    label = { Text(stringResource(R.string.tab_sessions)) },
                )
            }
        },
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding)) {
            ConnectionBanner(model)
            PullToRefreshBox(isRefreshing = false, onRefresh = {
                model.refreshHome()
                if (model.tab == AppModel.Tab.SESSIONS) model.refreshSessionTree()
            }, modifier = Modifier.weight(1f)) {
                when (model.tab) {
                    AppModel.Tab.CHATS -> ChatList(model)
                    AppModel.Tab.SESSIONS -> SessionList(model)
                }
            }
        }
    }
}

@Composable
fun ConnectionBanner(model: AppModel) {
    val text = when {
        model.isReconnecting -> model.reconnectStatus ?: stringResource(R.string.reconnecting_banner)
        model.refreshError != null -> model.refreshError
        else -> null
    } ?: return
    Text(
        text,
        style = MaterialTheme.typography.bodyMedium,
        color = MaterialTheme.colorScheme.onSecondaryContainer,
        modifier = Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.secondaryContainer).padding(12.dp),
    )
}

@Composable
private fun ChatList(model: AppModel) {
    when {
        !model.aiAvailable -> EmptyState(stringResource(R.string.ai_unavailable_title), stringResource(R.string.ai_unavailable_body))
        model.chats.isEmpty() -> EmptyState(stringResource(R.string.no_chats_title), stringResource(R.string.no_chats_body))
        else -> LazyColumn(Modifier.fillMaxSize()) {
            items(model.chats, key = { it.chat.id }) { entry ->
                SwipeableChatRow(model, entry)
                HorizontalDivider()
            }
        }
    }
}

/** Swipe left to delete; swipe right to mute or unmute, on a Mac that keeps the muted set. */
@Composable
private fun SwipeableChatRow(model: AppModel, entry: CompanionChatListEntry) {
    val id = entry.chat.id
    val canMute = model.macSupportsChatMuting
    val muted = entry.muted == true
    var confirmDelete by remember { mutableStateOf(false) }
    val state = rememberSwipeToDismissBoxState()
    val scope = rememberCoroutineScope()
    SwipeToDismissBox(
        state = state,
        enableDismissFromStartToEnd = canMute,
        onDismiss = { value ->
            when (value) {
                SwipeToDismissBoxValue.EndToStart -> confirmDelete = true
                SwipeToDismissBoxValue.StartToEnd -> model.setChatMuted(id, !muted)
                SwipeToDismissBoxValue.Settled -> Unit
            }
            // The row stays; deleting waits for the confirmation, and muting only changes its badge.
            scope.launch { state.snapTo(SwipeToDismissBoxValue.Settled) }
        },
        backgroundContent = {
            val toDelete = state.dismissDirection == SwipeToDismissBoxValue.EndToStart
            Row(
                Modifier.fillMaxSize()
                    .background(if (toDelete) MaterialTheme.colorScheme.errorContainer else MaterialTheme.colorScheme.tertiaryContainer)
                    .padding(horizontal = 24.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = if (toDelete) Arrangement.End else Arrangement.Start,
            ) {
                if (toDelete) {
                    Icon(Icons.Filled.Delete, contentDescription = stringResource(R.string.chat_delete), tint = MaterialTheme.colorScheme.onErrorContainer)
                } else {
                    Icon(
                        if (muted) Icons.Filled.Notifications else Icons.Filled.NotificationsOff,
                        contentDescription = stringResource(if (muted) R.string.chat_unmute else R.string.chat_mute),
                        tint = MaterialTheme.colorScheme.onTertiaryContainer,
                    )
                }
            }
        },
    ) {
        ChatRow(entry, muted = canMute && muted, model.mentionResolutions) {
            model.push(AppModel.Destination.Conversation(id))
            model.openConversation(id)
        }
    }
    if (confirmDelete) {
        AlertDialog(
            onDismissRequest = { confirmDelete = false },
            title = { Text(stringResource(R.string.delete_chat_title, entry.chat.title)) },
            text = { Text(stringResource(R.string.delete_chat_body)) },
            confirmButton = {
                TextButton(onClick = {
                    confirmDelete = false
                    model.deleteChat(id)
                }) { Text(stringResource(R.string.chat_delete), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text(stringResource(R.string.cancel)) } },
        )
    }
}

@Composable
private fun ChatRow(entry: CompanionChatListEntry, muted: Boolean, resolutions: Map<String, CompanionMentionResolution>, onClick: () -> Unit) {
    val chat = entry.chat
    Row(
        Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surface).clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        ChatIcon(chat.icon)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    chat.title,
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                if (muted) {
                    Icon(
                        Icons.Filled.NotificationsOff,
                        contentDescription = stringResource(R.string.chat_muted),
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(end = 6.dp).size(16.dp),
                    )
                }
                Text(
                    timestamp(chat.lastModifiedDate.epochMillis.toLong()),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            entry.snippet?.takeIf { it.isNotEmpty() }?.let {
                CompositionLocalProvider(LocalContentColor provides MaterialTheme.colorScheme.onSurfaceVariant) {
                    RichMessageText(
                        text = it,
                        markdown = true,
                        resolutions = resolutions,
                        defunctText = stringResource(R.string.mention_defunct),
                        linkColor = MaterialTheme.colorScheme.primary,
                        onMention = null,
                        style = MaterialTheme.typography.bodyMedium,
                        maxLines = 2,
                    )
                }
            }
        }
    }
}

@Composable
private fun ChatIcon(png: ByteArray?) {
    // Keyed on the bytes, not the array: every list refresh brings new arrays with the same icons.
    val bitmap = remember(png?.contentHashCode()) { png?.let { BitmapFactory.decodeByteArray(it, 0, it.size) }?.asImageBitmap() }
    val modifier = Modifier.size(44.dp).clip(CircleShape)
    if (bitmap != null) {
        Image(bitmap, contentDescription = null, contentScale = ContentScale.Crop, modifier = modifier)
    } else {
        Box(modifier.background(MaterialTheme.colorScheme.surfaceVariant), contentAlignment = Alignment.Center) {
            Icon(Icons.AutoMirrored.Filled.Chat, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** Time of day within a day, the date beyond that. */
private fun timestamp(epochMillis: Long): String {
    val age = System.currentTimeMillis() - epochMillis
    val format = if (age < 24 * 60 * 60 * 1000L) DateFormat.getTimeInstance(DateFormat.SHORT) else DateFormat.getDateInstance(DateFormat.SHORT)
    return format.format(Date(epochMillis))
}

@Composable
private fun SessionList(model: AppModel) {
    LaunchedEffect(Unit) { model.refreshSessionTree() }
    val alerted = model.macAlerts.status.modalAlerts.flatMapTo(HashSet()) { it.sessionGuids }
    SessionTreeBrowser(model.sessionTree, model.sessionTreeError, onRetry = model::refreshSessionTree) { session, title, level ->
        SessionTreeRow(
            session.icon,
            title,
            level,
            modifier = Modifier.clickable { model.openSession(session.guid, title) },
            subtitle = session.subtitle,
            hasAlert = session.guid in alerted,
        )
    }
}

@Composable
private fun EmptyState(title: String, body: String?) {
    Column(
        Modifier.fillMaxSize().padding(40.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(title, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
        if (body != null) {
            Spacer(Modifier.height(12.dp))
            Text(body, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
        }
    }
}
