package com.googlecode.iterm2.companion.app.ui.screens

import androidx.compose.foundation.layout.Arrangement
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
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.SpaceDashboard
import androidx.compose.material.icons.filled.Terminal
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material.icons.filled.WebAsset
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.googlecode.iterm2.companion.app.R
import com.googlecode.iterm2.companion.wire.CompanionSessionSummary
import com.googlecode.iterm2.companion.wire.CompanionSessionTree

/** What a session row shows: the session, its label in the tree, and how deep it sits. */
typealias SessionRowContent = @Composable (session: CompanionSessionSummary, title: String, level: Int) -> Unit

val CompanionSessionSummary.icon: ImageVector get() = if (isBrowser) Icons.Filled.Language else Icons.Filled.Terminal

/**
 * The Mac's sessions as window, tab, pane and peer, port of SessionTreeBrowser: loading,
 * empty, and failed states around [SessionTreeList]. Callers supply the rows, so the
 * Sessions tab, the new-chat screen and the mention picker can each act on a tap.
 */
@Composable
fun SessionTreeBrowser(
    tree: CompanionSessionTree?,
    error: String?,
    onRetry: () -> Unit,
    modifier: Modifier = Modifier,
    sessionRow: SessionRowContent,
) {
    when {
        tree != null && tree.windows.isEmpty() -> CenteredNotice(
            Icons.Filled.Terminal,
            stringResource(R.string.no_sessions),
            stringResource(R.string.no_sessions_body),
            modifier,
        )
        tree != null -> SessionTreeList(tree, modifier, sessionRow)
        error != null -> CenteredNotice(Icons.Filled.Warning, stringResource(R.string.sessions_load_failed), error, modifier) {
            OutlinedButton(onClick = onRetry) { Text(stringResource(R.string.try_again)) }
        }
        else -> Column(modifier.fillMaxSize(), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
            CircularProgressIndicator()
        }
    }
}

@Composable
fun SessionTreeList(tree: CompanionSessionTree, modifier: Modifier = Modifier, sessionRow: SessionRowContent) {
    LazyColumn(modifier.fillMaxSize()) {
        tree.windows.forEachIndexed { windowIndex, window ->
            item(key = "window-$windowIndex") {
                Row(
                    Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 20.dp, bottom = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(Icons.Filled.WebAsset, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(8.dp))
                    Text(window.title, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
            window.tabs.forEachIndexed { tabIndex, tab ->
                item(key = "tab-$windowIndex-$tabIndex") { SessionTreeRow(Icons.Filled.Folder, tab.title, level = 0) }
                tab.panes.forEachIndexed { paneIndex, pane ->
                    if (pane.peers.isEmpty()) {
                        item(key = "pane-$windowIndex-$tabIndex-$paneIndex") { sessionRow(pane.session, pane.session.name, 1) }
                    } else {
                        // Split peers sit under a heading only when the tab has other panes to tell them from.
                        val nested = tab.panes.size > 1
                        if (nested) {
                            item(key = "split-$windowIndex-$tabIndex-$paneIndex") {
                                SessionTreeRow(Icons.Filled.SpaceDashboard, stringResource(R.string.split_pane), level = 1)
                            }
                        }
                        pane.peers.forEachIndexed { peerIndex, peer ->
                            item(key = "peer-$windowIndex-$tabIndex-$paneIndex-$peerIndex") {
                                sessionRow(peer.session, peerTitle(peer), if (nested) 2 else 1)
                            }
                        }
                    }
                }
            }
            item(key = "divider-$windowIndex") { HorizontalDivider(Modifier.padding(top = 8.dp)) }
        }
    }
}

/** A peer's role, and its session's name when that says something more. */
fun peerTitle(peer: CompanionSessionTree.Peer): String =
    if (peer.session.name.isEmpty() || peer.session.name == peer.roleName) peer.roleName else "${peer.roleName}: ${peer.session.name}"

@Composable
fun SessionTreeRow(
    icon: ImageVector,
    title: String,
    level: Int,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    hasAlert: Boolean = false,
    trailing: @Composable () -> Unit = {},
) {
    Row(
        modifier.fillMaxWidth().padding(start = 16.dp + 24.dp * level, end = 8.dp, top = 10.dp, bottom = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(22.dp))
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (!subtitle.isNullOrEmpty()) {
                Text(
                    subtitle,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (hasAlert) {
            Icon(
                Icons.Filled.Warning,
                contentDescription = stringResource(R.string.mac_needs_response),
                tint = Color(0xFFF57C00),
                modifier = Modifier.padding(horizontal = 8.dp),
            )
        }
        trailing()
    }
}

/** A centered icon, title and message, with optional actions under them. */
@Composable
fun CenteredNotice(
    icon: ImageVector,
    title: String,
    body: String?,
    modifier: Modifier = Modifier,
    actions: @Composable () -> Unit = {},
) {
    Column(
        modifier.fillMaxSize().padding(40.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(48.dp))
        Spacer(Modifier.height(16.dp))
        Text(title, style = MaterialTheme.typography.titleLarge, textAlign = TextAlign.Center)
        if (!body.isNullOrEmpty()) {
            Spacer(Modifier.height(8.dp))
            Text(body, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
        }
        Spacer(Modifier.height(16.dp))
        actions()
    }
}
