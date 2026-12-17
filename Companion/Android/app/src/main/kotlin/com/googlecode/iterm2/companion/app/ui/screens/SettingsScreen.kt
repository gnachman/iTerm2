package com.googlecode.iterm2.companion.app.ui.screens

import android.content.Intent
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
import kotlinx.coroutines.launch

/** Settings, reachable in every phase so a user who can't connect can still send logs. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsSheet(model: AppModel, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var confirmUnpair by remember { mutableStateOf(false) }
    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(Modifier.fillMaxWidth().padding(24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text(stringResource(R.string.settings), style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
            val paired = model.hasStoredPairing
            Text(stringResource(if (paired) R.string.settings_paired_with else R.string.settings_not_paired))
            if (model.macRevision > 0) {
                Text(
                    stringResource(R.string.settings_mac_revision, model.macRevision),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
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
