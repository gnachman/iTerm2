package com.googlecode.iterm2.companion.app.ui.screens

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.AccountTree
import androidx.compose.material.icons.filled.CloudOff
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.googlecode.iterm2.companion.app.R
import com.googlecode.iterm2.companion.wire.CompanionNewChatMode
import com.googlecode.iterm2.companion.wire.CompanionSessionTree

/**
 * Starts a chat, port of CreateView.swift: with the orchestrator, which sees across every
 * session, or bound to one session picked from the tree. A session can be previewed first.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CreateChatScreen(
    aiAvailable: Boolean,
    tree: CompanionSessionTree?,
    treeError: String?,
    isCreating: Boolean,
    error: String?,
    onRefreshTree: () -> Unit,
    onCreate: (CompanionNewChatMode) -> Unit,
    onPreview: (guid: String, title: String) -> Unit,
    onBack: () -> Unit,
) {
    var orchestrator by rememberSaveable { mutableStateOf(true) }
    LaunchedEffect(Unit) { onRefreshTree() }
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.new_chat)) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back))
                    }
                },
            )
        },
    ) { padding ->
        if (!aiAvailable) {
            CenteredNotice(
                Icons.Filled.CloudOff,
                stringResource(R.string.ai_unavailable_title),
                stringResource(R.string.ai_unavailable_body),
                Modifier.padding(padding),
            )
            return@Scaffold
        }
        Column(Modifier.fillMaxSize().padding(padding)) {
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
                SegmentedButton(
                    selected = !orchestrator,
                    onClick = { orchestrator = false },
                    shape = SegmentedButtonDefaults.itemShape(0, 2),
                ) { Text(stringResource(R.string.new_chat_kind_session)) }
                SegmentedButton(
                    selected = orchestrator,
                    onClick = { orchestrator = true },
                    shape = SegmentedButtonDefaults.itemShape(1, 2),
                ) { Text(stringResource(R.string.new_chat_kind_orchestration)) }
            }
            Text(
                stringResource(if (orchestrator) R.string.new_chat_orchestration_explanation else R.string.new_chat_session_explanation),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
            )
            error?.let {
                Text(
                    it,
                    color = MaterialTheme.colorScheme.error,
                    style = MaterialTheme.typography.bodyMedium,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                )
            }
            if (orchestrator) {
                Button(
                    onClick = { onCreate(CompanionNewChatMode.Orchestrator) },
                    enabled = !isCreating,
                    modifier = Modifier.fillMaxWidth().padding(16.dp),
                ) {
                    Icon(Icons.Filled.AccountTree, contentDescription = null, modifier = Modifier.padding(end = 8.dp))
                    Text(stringResource(R.string.new_chat_create_orchestrator))
                }
            } else {
                SessionTreeBrowser(tree, treeError, onRetry = onRefreshTree) { session, title, level ->
                    SessionTreeRow(
                        session.icon,
                        title,
                        level,
                        modifier = Modifier.clickable(enabled = !isCreating) { onCreate(CompanionNewChatMode.Session(session.guid)) },
                        subtitle = session.subtitle,
                    ) {
                        IconButton(onClick = { onPreview(session.guid, title) }) {
                            Icon(
                                Icons.Filled.Visibility,
                                contentDescription = stringResource(R.string.preview_session, title),
                                tint = MaterialTheme.colorScheme.primary,
                            )
                        }
                    }
                }
            }
        }
    }
}
