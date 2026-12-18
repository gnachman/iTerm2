package com.googlecode.iterm2.companion.app.ui

import android.Manifest
import android.content.pm.PackageManager
import android.text.format.Formatter
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.StopCircle
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.scale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import com.googlecode.iterm2.companion.app.R
import com.googlecode.iterm2.companion.app.dictation.DictationController
import com.googlecode.iterm2.companion.app.dictation.VoiceCapture
import com.googlecode.iterm2.companion.app.dictation.WhisperModelManager
import com.googlecode.iterm2.companion.app.model.MentionDraft
import kotlinx.coroutines.launch

/** One composer's claim on dictation, and what it does with the transcript. Port of AgentComposerBar's dictation. */
class DictationSession(val controller: DictationController, private val draft: MentionDraft) {
    val token = Any()
    val isActive get() = controller.isActive(token)

    /** Stops and puts the final transcript in the draft. False if the mic was lost meanwhile. */
    suspend fun finish(): Boolean {
        val text = controller.finish(token) ?: return false
        draft.endLive(text)
        return true
    }
}

@Composable
fun rememberDictationSession(controller: DictationController, draft: MentionDraft): DictationSession {
    val session = remember(controller, draft) { DictationSession(controller, draft) }
    // Leaving the screen drops a recording in progress.
    DisposableEffect(session) { onDispose { controller.relinquish(session.token) } }
    LaunchedEffect(session) {
        val manager = controller.models
        // Loads the model ahead of the first tap, so dictation starts at once.
        if (manager.isEnabled && manager.isDownloaded() && manager.status == WhisperModelManager.Status.Idle) manager.prepare()
    }
    if (session.isActive) {
        val text = controller.voice.liveText
        LaunchedEffect(text) { draft.updateLive(text) }
    } else {
        // Cancelled (left the screen, the app went to the background): stop tracking the span.
        LaunchedEffect(Unit) { draft.dropLive() }
    }
    return session
}

@Composable
fun DictationButton(session: DictationSession, draft: MentionDraft, enabled: Boolean) {
    val controller = session.controller
    val manager = controller.models
    val voice = controller.voice
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var problem by remember { mutableStateOf<String?>(null) }
    var confirmingEnable by remember { mutableStateOf(false) }
    val failedToStart = stringResource(R.string.dictation_failed)
    val micDenied = stringResource(R.string.dictation_mic_denied)

    fun begin() {
        scope.launch {
            when (val outcome = controller.start(session.token)) {
                DictationController.StartOutcome.Started -> draft.beginLive()
                is DictationController.StartOutcome.Failed -> problem = outcome.message?.let { "$failedToStart\n\n$it" } ?: failedToStart
                else -> Unit
            }
        }
    }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) begin() else problem = micDenied
    }
    fun beginWithPermission() {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            begin()
        } else {
            permission.launch(Manifest.permission.RECORD_AUDIO)
        }
    }

    val listening = session.isActive && voice.state == VoiceCapture.State.LISTENING
    val loading = manager.status is WhisperModelManager.Status.Downloading || manager.status == WhisperModelManager.Status.Preparing
    // Another composer's dictation: a tap here mustn't stop it into the wrong draft.
    val ownedByOther = !controller.owns(session.token) && voice.state != VoiceCapture.State.IDLE
    IconButton(
        onClick = {
            when {
                listening -> scope.launch { session.finish() }
                // A model still loading is fine: starting waits for it.
                voice.state != VoiceCapture.State.IDLE -> Unit
                !manager.isEnabled || !manager.isDownloaded() -> confirmingEnable = true
                else -> beginWithPermission()
            }
        },
        enabled = enabled && !ownedByOther,
    ) {
        when {
            loading && controller.owns(session.token) -> CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp)
            listening -> Icon(
                Icons.Filled.StopCircle,
                contentDescription = stringResource(R.string.dictation_stop),
                tint = MaterialTheme.colorScheme.error,
                modifier = Modifier.scale(1f + voice.level * 0.3f),
            )
            else -> Icon(Icons.Filled.Mic, contentDescription = stringResource(R.string.dictation_start), tint = MaterialTheme.colorScheme.primary)
        }
    }
    if (confirmingEnable) {
        val size = Formatter.formatShortFileSize(context, manager.modelToEnable.sizeBytes)
        AlertDialog(
            onDismissRequest = { confirmingEnable = false },
            title = { Text(stringResource(R.string.dictation_enable_title)) },
            text = { Text(stringResource(R.string.dictation_enable_body, size)) },
            confirmButton = {
                TextButton(onClick = {
                    confirmingEnable = false
                    manager.enableWithDefaultModel()
                    beginWithPermission()
                }) { Text(stringResource(R.string.dictation_enable_confirm)) }
            },
            dismissButton = { TextButton(onClick = { confirmingEnable = false }) { Text(stringResource(R.string.cancel)) } },
        )
    }
    problem?.let {
        AlertDialog(
            onDismissRequest = { problem = null },
            title = { Text(stringResource(R.string.dictation_problem_title)) },
            text = { Text(it) },
            confirmButton = { TextButton(onClick = { problem = null }) { Text(stringResource(R.string.ok)) } },
        )
    }
}
