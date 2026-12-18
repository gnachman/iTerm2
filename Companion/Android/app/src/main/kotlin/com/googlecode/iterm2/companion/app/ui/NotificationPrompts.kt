package com.googlecode.iterm2.companion.app.ui

import android.Manifest
import android.os.Build
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import com.googlecode.iterm2.companion.app.R
import com.googlecode.iterm2.companion.app.push.PushController

/**
 * The system notification prompt, shown when the controller wants it and only while the app is
 * in front (a request that arrived in the background waits, as on iOS), and the soft prompt
 * offered once after a fresh pairing.
 */
@Composable
fun NotificationPrompts(push: PushController) {
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { push.permissionPromptFinished() }
    val state by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    val prompt = push.pendingPrompt
    val resumed = state.isAtLeast(Lifecycle.State.RESUMED)
    LaunchedEffect(prompt, resumed) {
        if (prompt == null || !resumed) return@LaunchedEffect
        if (Build.VERSION.SDK_INT >= 33) {
            launcher.launch(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            push.permissionPromptFinished()
        }
    }
    val activity = LocalActivity.current
    LaunchedEffect(push.wantsDistributor, resumed) {
        if (push.wantsDistributor && resumed && activity != null) push.useDefaultDistributor(activity)
    }
    if (push.showOptIn) {
        AlertDialog(
            onDismissRequest = { push.showOptIn = false },
            title = { Text(stringResource(R.string.notification_opt_in_title)) },
            text = { Text(stringResource(R.string.notification_opt_in_body)) },
            confirmButton = {
                TextButton(onClick = {
                    push.showOptIn = false
                    push.ensurePermission(null)
                }) { Text(stringResource(R.string.notification_opt_in_enable)) }
            },
            dismissButton = {
                TextButton(onClick = { push.showOptIn = false }) { Text(stringResource(R.string.notification_opt_in_not_now)) }
            },
        )
    }
}
