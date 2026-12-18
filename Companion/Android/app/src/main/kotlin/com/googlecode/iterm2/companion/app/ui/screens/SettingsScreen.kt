package com.googlecode.iterm2.companion.app.ui.screens

import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import com.googlecode.iterm2.companion.app.dictation.WhisperModelManager
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.Alignment
import androidx.compose.material3.Switch
import androidx.compose.material3.RadioButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.layout.Row
import android.text.format.Formatter
import android.content.ActivityNotFoundException
import android.content.Intent
import androidx.core.net.toUri
import android.provider.Settings
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import com.googlecode.iterm2.companion.app.R
import com.googlecode.iterm2.companion.app.identity.BuddyLog
import com.googlecode.iterm2.companion.app.model.AppModel
import com.googlecode.iterm2.companion.app.connection.CompanionClient
import com.googlecode.iterm2.companion.app.push.PushController
import com.googlecode.iterm2.companion.wire.CompanionPushAuthorization
import kotlinx.coroutines.launch

/** Settings, reachable in every phase so a user who can't connect can still send logs. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsSheet(model: AppModel, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var confirmUnpair by remember { mutableStateOf(false) }
    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text(stringResource(R.string.settings), style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
            val paired = model.hasStoredPairing
            Text(stringResource(if (paired) R.string.settings_paired_with else R.string.settings_not_paired))
            if (model.macRevision > 0) {
                Text(
                    stringResource(R.string.settings_mac_revision, model.macRevision),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (paired) NotificationSettings(model.pushController)
            if (model.dictation.models.isSupported) VoiceSettings(model.dictation.models)
            if (paired) {
                Button(
                    onClick = { confirmUnpair = true },
                    colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.error),
                    modifier = Modifier.fillMaxWidth(),
                ) { Text(stringResource(R.string.settings_unpair)) }
            }
            OutlinedButton(
                onClick = {
                    scope.launch {
                        val file = BuddyLog.exportForSharing() ?: return@launch
                        val uri = FileProvider.getUriForFile(context, "${context.packageName}.logs", file)
                        val send = Intent(Intent.ACTION_SEND)
                            .setType("text/plain")
                            .putExtra(Intent.EXTRA_STREAM, uri)
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        context.startActivity(Intent.createChooser(send, null))
                    }
                },
                modifier = Modifier.fillMaxWidth(),
            ) { Text(stringResource(R.string.settings_share_log)) }
            val version = remember {
                context.packageManager.getPackageInfo(context.packageName, 0).versionName.orEmpty()
            }
            Text(
                stringResource(R.string.settings_version, version, CompanionClient.REVISION),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
    if (confirmUnpair) {
        UnpairConfirmation(
            onConfirm = {
                confirmUnpair = false
                model.unpair()
            },
            onDismiss = { confirmUnpair = false },
        )
    }
}

/** The Notifications section, as on iOS, plus the push app Android needs in place of APNs. */
@Composable
private fun NotificationSettings(push: PushController) {
    val context = LocalContext.current
    val activity = LocalActivity.current
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(stringResource(R.string.settings_notifications), style = MaterialTheme.typography.titleMedium)
        when (push.authorization) {
            CompanionPushAuthorization.NOT_DETERMINED -> {
                OutlinedButton(onClick = { push.ensurePermission(null) }, modifier = Modifier.fillMaxWidth()) {
                    Text(stringResource(R.string.settings_notifications_turn_on))
                }
                Footnote(stringResource(R.string.notification_opt_in_body))
            }
            CompanionPushAuthorization.DENIED -> {
                OutlinedButton(
                    onClick = {
                        try {
                            context.startActivity(
                                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName),
                            )
                        } catch (e: ActivityNotFoundException) {
                            BuddyLog.log("No notification settings screen: $e")
                        }
                    },
                    modifier = Modifier.fillMaxWidth(),
                ) { Text(stringResource(R.string.settings_notifications_open_settings)) }
                Footnote(stringResource(R.string.settings_notifications_denied))
            }
            CompanionPushAuthorization.AUTHORIZED -> when {
                !push.distributorInstalled -> {
                    OutlinedButton(
                        onClick = {
                            try {
                                context.startActivity(Intent(Intent.ACTION_VIEW, NTFY_URL.toUri()))
                            } catch (e: ActivityNotFoundException) {
                                BuddyLog.log("No app to open $NTFY_URL: $e")
                            }
                        },
                        modifier = Modifier.fillMaxWidth(),
                    ) { Text(stringResource(R.string.settings_notifications_get_ntfy)) }
                    Footnote(stringResource(R.string.settings_notifications_no_distributor))
                }
                push.distributor == null -> {
                    OutlinedButton(onClick = { activity?.let(push::pickDistributor) }, modifier = Modifier.fillMaxWidth()) {
                        Text(stringResource(R.string.settings_notifications_choose_app))
                    }
                    Footnote(stringResource(R.string.settings_notifications_choose_footer))
                }
                else -> {
                    val name = push.distributorLabel().orEmpty()
                    Text(
                        stringResource(
                            if (push.hasEndpoint) R.string.settings_notifications_on_through else R.string.settings_notifications_waiting_for,
                            name,
                        ),
                    )
                    if (push.distributorCount > 1) {
                        TextButton(onClick = { activity?.let(push::pickDistributor) }) {
                            Text(stringResource(R.string.settings_notifications_change_app))
                        }
                    }
                    Footnote(stringResource(R.string.settings_notifications_on_footer))
                }
            }
        }
    }
}

/** Port of the iOS Voice Input section: on or off, which model, and its download. */
@Composable
private fun VoiceSettings(manager: WhisperModelManager) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(stringResource(R.string.settings_voice_input), style = MaterialTheme.typography.titleMedium)
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.settings_voice_dictate), modifier = Modifier.weight(1f))
            Switch(checked = manager.isEnabled, onCheckedChange = manager::updateEnabled)
        }
        if (manager.isEnabled) {
            Text(stringResource(R.string.settings_voice_model), style = MaterialTheme.typography.labelLarge)
            WhisperModelManager.MODELS.forEach { m ->
                Row(
                    Modifier.fillMaxWidth().selectable(selected = m == manager.selected, role = Role.RadioButton) { manager.select(m) },
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    RadioButton(selected = m == manager.selected, onClick = null)
                    Text(
                        stringResource(R.string.settings_voice_model_label, m.id, Formatter.formatShortFileSize(context, m.sizeBytes)),
                        modifier = Modifier.padding(start = 8.dp),
                    )
                }
            }
            when (val status = manager.status) {
                WhisperModelManager.Status.Idle -> OutlinedButton(onClick = { scope.launch { manager.prepare() } }) {
                    Text(stringResource(if (manager.isDownloaded()) R.string.settings_voice_load else R.string.settings_voice_download))
                }
                is WhisperModelManager.Status.Downloading -> {
                    LinearProgressIndicator(progress = { status.fraction }, modifier = Modifier.fillMaxWidth())
                    Footnote(stringResource(R.string.settings_voice_downloading, (status.fraction * 100).toInt()))
                }
                WhisperModelManager.Status.Preparing -> Footnote(stringResource(R.string.settings_voice_preparing))
                WhisperModelManager.Status.Ready -> Text(stringResource(R.string.settings_voice_ready), color = MaterialTheme.colorScheme.primary)
                is WhisperModelManager.Status.Failed -> {
                    Text(stringResource(R.string.settings_voice_failed), color = MaterialTheme.colorScheme.error)
                    Footnote(status.message)
                    OutlinedButton(onClick = { scope.launch { manager.prepare() } }) { Text(stringResource(R.string.settings_voice_retry)) }
                }
            }
            if (manager.isDownloaded()) {
                TextButton(onClick = { manager.delete(manager.selected) }) {
                    Text(stringResource(R.string.settings_voice_remove), color = MaterialTheme.colorScheme.error)
                }
            }
        }
        Footnote(stringResource(R.string.settings_voice_footer))
    }
}

@Composable
private fun Footnote(text: String) {
    Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

/** ntfy, a UnifiedPush distributor, from F-Droid: no Google account involved. */
private const val NTFY_URL = "https://f-droid.org/packages/io.heckel.ntfy/"

/** Asks before forgetting the pairing, which can only be undone by scanning a new code. */
@Composable
fun UnpairConfirmation(onConfirm: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.settings_unpair_confirm_title)) },
        text = { Text(stringResource(R.string.settings_unpair_confirm_body)) },
        confirmButton = {
            TextButton(onClick = onConfirm) { Text(stringResource(R.string.settings_unpair)) }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel)) }
        },
    )
}
