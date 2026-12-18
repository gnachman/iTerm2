package com.googlecode.iterm2.companion.app.ui.screens

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Error
import androidx.compose.material.icons.filled.PauseCircle
import androidx.compose.material.icons.filled.PlayCircle
import androidx.compose.material.icons.filled.RadioButtonUnchecked
import androidx.compose.material.icons.filled.Terminal
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.googlecode.iterm2.companion.app.R
import com.googlecode.iterm2.companion.wire.CompanionWorkgroupInfo
import com.googlecode.iterm2.companion.wire.CompanionWorkgroupMember
import com.googlecode.iterm2.companion.wire.SessionState
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/**
 * A workgroup's members and what each is doing, port of WorkgroupView.swift. Reached by
 * tapping a workgroup mention in a chat; a member that has started opens its session.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun WorkgroupScreen(
    title: String,
    load: suspend () -> CompanionWorkgroupInfo,
    errorMessage: (Exception) -> String,
    onOpenSession: (guid: String, title: String) -> Unit,
    onBack: () -> Unit,
) {
    var info by remember { mutableStateOf<CompanionWorkgroupInfo?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var refreshing by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    suspend fun reload() {
        try {
            info = load()
            error = null
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = errorMessage(e)
        }
    }
    LaunchedEffect(Unit) { reload() }
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(info?.name ?: title, maxLines = 1) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back))
                    }
                },
            )
        },
    ) { padding ->
        val current = info
        val modifier = Modifier.fillMaxSize().padding(padding)
        when {
            current != null -> PullToRefreshBox(
                isRefreshing = refreshing,
                onRefresh = {
                    scope.launch {
                        refreshing = true
                        reload()
                        refreshing = false
                    }
                },
                modifier = modifier,
            ) {
                if (current.members.isEmpty()) {
                    CenteredNotice(Icons.Filled.Terminal, stringResource(R.string.workgroup_no_members), null)
                } else {
                    LazyColumn(Modifier.fillMaxSize()) {
                        itemsIndexed(current.members) { _, member ->
                            MemberRow(member, onOpenSession)
                            HorizontalDivider()
                        }
                    }
                }
            }
            error != null -> CenteredNotice(Icons.Filled.Warning, stringResource(R.string.workgroup_load_failed), error, modifier) {
                OutlinedButton(onClick = {
                    error = null
                    scope.launch { reload() }
                }) { Text(stringResource(R.string.try_again)) }
            }
            else -> Column(modifier, verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
                CircularProgressIndicator()
            }
        }
    }
}

@Composable
private fun MemberRow(member: CompanionWorkgroupMember, onOpenSession: (String, String) -> Unit) {
    val guid = member.sessionGuid
    Row(
        Modifier.fillMaxWidth()
            .then(if (guid != null) Modifier.clickable { onOpenSession(guid, member.roleName) } else Modifier)
            .alpha(if (guid == null) 0.6f else 1f)
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.Top,
    ) {
        StateIcon(member)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(member.roleName, fontWeight = FontWeight.Medium)
            val secondary = MaterialTheme.colorScheme.onSurfaceVariant
            member.sessionName?.takeIf { it != member.roleName }?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = secondary)
            }
            statusLine(member)?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = secondary) }
        }
    }
}

@Composable
private fun statusLine(member: CompanionWorkgroupMember): String? {
    if (member.sessionGuid == null) return stringResource(R.string.workgroup_member_not_started)
    val status = member.statusText ?: return member.detailText
    val detail = member.detailText ?: return status
    return stringResource(R.string.workgroup_member_status, status, detail)
}

@Composable
private fun StateIcon(member: CompanionWorkgroupMember) {
    val secondary = MaterialTheme.colorScheme.onSurfaceVariant
    val (icon, tint) = when {
        member.sessionGuid == null -> Icons.Filled.RadioButtonUnchecked to secondary
        member.state == SessionState.WORKING -> Icons.Filled.PlayCircle to Color(0xFF2E7D32)
        member.state == SessionState.WAITING -> Icons.Filled.Error to Color(0xFFF57C00)
        member.state == SessionState.IDLE -> Icons.Filled.PauseCircle to secondary
        else -> Icons.Filled.Terminal to secondary
    }
    Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.padding(top = 2.dp))
}
