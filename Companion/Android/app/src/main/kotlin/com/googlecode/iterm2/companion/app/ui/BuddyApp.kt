package com.googlecode.iterm2.companion.app.ui

import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.googlecode.iterm2.companion.app.R
import com.googlecode.iterm2.companion.app.model.AppModel
import com.googlecode.iterm2.companion.app.model.MacAlertTracker
import com.googlecode.iterm2.companion.app.ui.screens.ConversationScreen
import com.googlecode.iterm2.companion.app.ui.screens.CreateChatScreen
import com.googlecode.iterm2.companion.app.ui.screens.WorkgroupScreen
import com.googlecode.iterm2.companion.app.ui.screens.HomeScreen
import com.googlecode.iterm2.companion.app.ui.screens.LaunchScreen
import com.googlecode.iterm2.companion.app.ui.screens.MacAlertDialog
import com.googlecode.iterm2.companion.app.ui.screens.MacAlertPill
import com.googlecode.iterm2.companion.app.ui.screens.PairingScreen
import com.googlecode.iterm2.companion.app.ui.screens.ScanningScreen
import com.googlecode.iterm2.companion.app.ui.screens.SessionScreen
import com.googlecode.iterm2.companion.app.ui.screens.SettingsSheet
import com.googlecode.iterm2.companion.app.ui.screens.UnpairConfirmation
import com.googlecode.iterm2.companion.app.ui.screens.UpgradeScreen
import com.googlecode.iterm2.companion.app.ui.theme.BuddyTheme

/** The root: one screen per phase, and once paired, the top of the navigation stack. */
@Composable
fun BuddyApp(model: AppModel) {
    BuddyTheme {
        when (val phase = model.phase) {
            AppModel.Phase.Launch -> {
                var confirmForget by remember { mutableStateOf(false) }
                LaunchScreen(
                    hasStoredPairing = model.hasStoredPairing,
                    onScan = model::beginScanning,
                    onReconnect = model::handleLaunch,
                    onForget = { confirmForget = true },
                    onSettings = { model.showSettings = true },
                )
                if (confirmForget) {
                    UnpairConfirmation(
                        onConfirm = {
                            confirmForget = false
                            model.unpair()
                        },
                        onDismiss = { confirmForget = false },
                    )
                }
            }
            AppModel.Phase.Scanning -> {
                BackHandler(onBack = model::cancelToLaunch)
                ScanningScreen(onCode = model::handleScannedCode, onBack = model::cancelToLaunch)
            }
            AppModel.Phase.Pairing -> {
                BackHandler(onBack = model::cancelPairing)
                Box(Modifier.fillMaxSize()) {
                    PairingScreen(
                        state = model.pairing,
                        onRetry = model::retryPairing,
                        onPairDifferentMac = model::beginScanning,
                        onCancel = model::cancelPairing,
                    )
                    // Loading can be held up by an alert on the Mac; let it be answered from here.
                    MacAlerts(model, viewedSession = null)
                }
            }
            is AppModel.Phase.NeedsUpgrade -> UpgradeScreen(
                phase.side,
                onRetry = model::retryAfterUpgrade,
                onPairDifferentMac = model::beginScanning,
            )
            AppModel.Phase.Home -> Paired(model)
        }
        NotificationPrompts(model.pushController)
        if (model.showSettings) {
            SettingsSheet(model, onDismiss = { model.showSettings = false })
        }
        model.pendingExternalCode?.let { code ->
            AlertDialog(
                onDismissRequest = model::declineExternalLink,
                title = { Text(stringResource(R.string.external_pair_title)) },
                text = {
                    val host = model.relayHostForConfirmation(code) ?: stringResource(R.string.external_pair_unspecified_relay)
                    val body = stringResource(R.string.external_pair_body, host)
                    Text(if (model.hasStoredPairing) body + "\n\n" + stringResource(R.string.external_pair_replaces) else body)
                },
                confirmButton = {
                    TextButton(onClick = model::acceptExternalLink) { Text(stringResource(R.string.external_pair_confirm)) }
                },
                dismissButton = {
                    TextButton(onClick = model::declineExternalLink) { Text(stringResource(R.string.cancel)) }
                },
            )
        }
        model.externalLinkNotice?.let { notice ->
            AlertDialog(
                onDismissRequest = model::dismissExternalLinkNotice,
                text = { Text(notice) },
                confirmButton = {
                    TextButton(onClick = model::dismissExternalLinkNotice) { Text(stringResource(R.string.ok)) }
                },
            )
        }
    }
}

@Composable
private fun Paired(model: AppModel) {
    val top = model.path.lastOrNull()
    BackHandler(enabled = top != null, onBack = model::pop)
    // Screens under the top one leave composition; this keeps their saved state for when they come back.
    val saved = rememberSaveableStateHolder()
    // The path isn't restored after the process dies but saved state is, so keys from another
    // run mustn't match: this run's nonce keeps an old scroll position from reappearing.
    val run = remember { java.util.UUID.randomUUID().toString() }
    val keys = model.path.mapIndexed { i, d -> "$run:$i:$d" }
    val live = remember { HashSet<String>() }
    LaunchedEffect(keys) {
        (live - keys.toSet()).forEach(saved::removeState)
        live.retainAll(keys.toSet())
        live.addAll(keys)
    }
    Box(Modifier.fillMaxSize()) {
        saved.SaveableStateProvider(keys.lastOrNull() ?: "home") { Destination(model, top) }
        MacAlerts(model, viewedSession = (top as? AppModel.Destination.Session)?.guid)
    }
}

@Composable
private fun Destination(model: AppModel, top: AppModel.Destination?) {
    when (top) {
        null -> HomeScreen(model)
        is AppModel.Destination.Conversation -> ConversationScreen(model, top.chatID, onBack = model::pop)
        // Keyed by session, so another session's screen starts with fresh state.
        is AppModel.Destination.Session -> key(top.guid) { SessionScreen(model, top.title, onBack = model::pop) }
        AppModel.Destination.CreateChat -> CreateChatScreen(
            aiAvailable = model.aiAvailable,
            tree = model.sessionTree,
            treeError = model.sessionTreeError,
            isCreating = model.isCreatingChat,
            error = model.createChatError,
            onRefreshTree = model::refreshSessionTree,
            onCreate = model::createChat,
            onPreview = model::openSession,
            onBack = model::pop,
        )
        is AppModel.Destination.Workgroup -> key(top.id) {
            WorkgroupScreen(
                title = top.title,
                load = { model.workgroupInfo(top.id) },
                errorMessage = model::userMessage,
                onOpenSession = model::openSession,
                onBack = model::pop,
            )
        }
    }
}

/** The Mac's alerts: the card in front, or the pill for one set aside. Drawn inside a full-screen Box. */
@Composable
private fun BoxScope.MacAlerts(model: AppModel, viewedSession: String?) {
    when (val presentation = model.macAlerts.presentation(viewedSession)) {
        MacAlertTracker.Presentation.None -> Unit
        is MacAlertTracker.Presentation.Pill -> MacAlertPill(
            presentation.alert,
            onOpen = { model.macAlerts.open(presentation.alert.id) },
            modifier = Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(top = 64.dp),
        )
        is MacAlertTracker.Presentation.Card -> {
            val alert = presentation.alert
            MacAlertDialog(
                alert,
                presentation.state,
                onAnswer = { index, suppress, inputs -> model.answerMacAlert(alert.id, index, suppress, inputs) },
                onNotNow = { model.macAlerts.dismiss(alert.id) },
            )
        }
    }
}
