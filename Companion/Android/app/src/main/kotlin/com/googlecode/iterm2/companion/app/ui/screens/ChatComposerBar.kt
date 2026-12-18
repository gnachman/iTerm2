package com.googlecode.iterm2.companion.app.ui.screens

import com.googlecode.iterm2.companion.app.dictation.VoiceCapture
import com.googlecode.iterm2.companion.app.ui.rememberDictationSession
import com.googlecode.iterm2.companion.app.ui.DictationButton
import com.googlecode.iterm2.companion.app.dictation.DictationController
import kotlinx.coroutines.launch
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.material3.TextButton
import androidx.compose.material3.AlertDialog
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.AlternateEmail
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.SheetValue
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.googlecode.iterm2.companion.app.R
import com.googlecode.iterm2.companion.app.model.MentionDraft
import com.googlecode.iterm2.companion.wire.CompanionSessionTree

/**
 * The chat's input row, port of AgentComposerBar: a mention button, a field where mentions
 * are atomic tokens, and Send. [onSend] gets the draft with mentions as "@<guid>".
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChatComposerBar(
    draft: MentionDraft,
    placeholder: String,
    enabled: Boolean,
    tree: CompanionSessionTree?,
    treeError: String?,
    onRefreshTree: () -> Unit,
    onPreview: (guid: String, title: String) -> Unit,
    onSend: (String) -> Unit,
    dictation: DictationController,
    modifier: Modifier = Modifier,
) {
    val session = rememberDictationSession(dictation, draft)
    val scope = rememberCoroutineScope()
    var interrupted by remember { mutableStateOf(false) }
    var picking by remember { mutableStateOf(false) }
    val focus = remember { FocusRequester() }
    val linkColor = MaterialTheme.colorScheme.primary
    Row(
        modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 6.dp).alpha(if (enabled) 1f else 0.4f),
        verticalAlignment = Alignment.Bottom,
    ) {
        // A mention would land in the middle of what dictation is writing.
        IconButton(onClick = { picking = true }, enabled = enabled && !session.isActive) {
            Icon(Icons.Filled.AlternateEmail, contentDescription = stringResource(R.string.mention_a_session), tint = linkColor)
        }
        OutlinedTextField(
            state = draft.state,
            enabled = enabled,
            // Dictation's words land in a span of the text; typing meanwhile would move it.
            readOnly = session.isActive,
            placeholder = { Text(placeholder) },
            inputTransformation = draft.inputTransformation,
            outputTransformation = remember(draft, linkColor) { draft.outputTransformation(linkColor) },
            lineLimits = TextFieldLineLimits.MultiLine(maxHeightInLines = 6),
            modifier = Modifier.weight(1f).focusRequester(focus),
        )
        if (dictation.models.isSupported) DictationButton(session, draft, enabled)
        IconButton(
            onClick = {
                if (session.isActive) {
                    // Send what was said, including its last words, as iOS does.
                    scope.launch {
                        if (session.finish()) {
                            // The final transcript may have come out empty.
                            if (!draft.isBlank) {
                                onSend(draft.serialized)
                                draft.clear()
                            }
                        } else {
                            interrupted = true
                        }
                    }
                } else {
                    onSend(draft.serialized)
                    draft.clear()
                }
            },
            // While dictation finishes, the send it was asked for is already waiting.
            enabled = enabled && !draft.isBlank && dictation.voice.state != VoiceCapture.State.FINALIZING,
        ) {
            Icon(Icons.AutoMirrored.Filled.Send, contentDescription = stringResource(R.string.send))
        }
    }
    if (interrupted) {
        AlertDialog(
            onDismissRequest = { interrupted = false },
            title = { Text(stringResource(R.string.dictation_problem_title)) },
            text = { Text(stringResource(R.string.dictation_interrupted)) },
            confirmButton = { TextButton(onClick = { interrupted = false }) { Text(stringResource(R.string.ok)) } },
        )
    }
    if (picking) {
        ModalBottomSheet(onDismissRequest = { picking = false }, sheetState = rememberBottomSheetState(SheetValue.Hidden, setOf(SheetValue.Hidden, SheetValue.Expanded))) {
            Text(
                stringResource(R.string.mention_a_session),
                style = MaterialTheme.typography.titleMedium,
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
            )
            SessionTreeBrowser(tree, treeError, onRetry = onRefreshTree, modifier = Modifier.fillMaxHeight(0.8f)) { session, title, level ->
                SessionTreeRow(
                    session.icon,
                    title,
                    level,
                    modifier = Modifier.clickable {
                        picking = false
                        // The tree's label, such as a peer's “Code Review: zsh”, keeps the context.
                        draft.insert(session.guid, title.ifEmpty { session.name })
                        focus.requestFocus()
                    },
                    subtitle = session.subtitle,
                ) {
                    IconButton(onClick = {
                        picking = false
                        onPreview(session.guid, title)
                    }) {
                        Icon(Icons.Filled.Visibility, contentDescription = stringResource(R.string.preview_session, title), tint = linkColor)
                    }
                }
            }
        }
        // Fetch the tree fresh each time the picker opens.
        androidx.compose.runtime.LaunchedEffect(Unit) { onRefreshTree() }
    }
}
