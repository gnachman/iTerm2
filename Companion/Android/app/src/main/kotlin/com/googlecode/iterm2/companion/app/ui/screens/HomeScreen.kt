package com.googlecode.iterm2.companion.app.ui.screens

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
                        IconButton(onClick = { model.createChat() }) {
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
            PullToRefreshBox(isRefreshing = false, onRefresh = { model.refreshHome() }, modifier = Modifier.weight(1f)) {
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
                ChatRow(entry) {
                    model.push(AppModel.Destination.Conversation(entry.chat.id))
                    model.openConversation(entry.chat.id)
                }
                HorizontalDivider()
            }
        }
    }
}

@Composable
private fun ChatRow(entry: CompanionChatListEntry, onClick: () -> Unit) {
    val chat = entry.chat
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 12.dp),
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
                Text(
                    timestamp(chat.lastModifiedDate.epochMillis.toLong()),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            entry.snippet?.takeIf { it.isNotEmpty() }?.let {
                Text(
                    it,
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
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
    if (model.sessions.isEmpty()) {
        EmptyState(stringResource(R.string.no_sessions), null)
        return
    }
    LazyColumn(Modifier.fillMaxSize()) {
        items(model.sessions, key = { it.guid }) { session ->
            SessionRow(session) { model.openSession(session.guid, session.name) }
            HorizontalDivider()
        }
    }
}

@Composable
private fun SessionRow(session: CompanionSessionSummary, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            if (session.isBrowser) Icons.Filled.Language else Icons.Filled.Terminal,
            contentDescription = if (session.isBrowser) stringResource(R.string.browser_session) else null,
            tint = MaterialTheme.colorScheme.primary,
        )
        Spacer(Modifier.width(16.dp))
        Column(Modifier.weight(1f)) {
            Text(session.name, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (session.subtitle.isNotEmpty()) {
                Text(
                    session.subtitle,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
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
