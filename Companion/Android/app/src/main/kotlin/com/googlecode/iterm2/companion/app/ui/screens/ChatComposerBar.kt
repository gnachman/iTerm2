package com.googlecode.iterm2.companion.app.ui.screens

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
    modifier: Modifier = Modifier,
) {
    var picking by remember { mutableStateOf(false) }
    val focus = remember { FocusRequester() }
    val linkColor = MaterialTheme.colorScheme.primary
    Row(
        modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 6.dp).alpha(if (enabled) 1f else 0.4f),
        verticalAlignment = Alignment.Bottom,
    ) {
        IconButton(onClick = { picking = true }, enabled = enabled) {
            Icon(Icons.Filled.AlternateEmail, contentDescription = stringResource(R.string.mention_a_session), tint = linkColor)
        }
        OutlinedTextField(
            state = draft.state,
            enabled = enabled,
            placeholder = { Text(placeholder) },
            inputTransformation = draft.inputTransformation,
            outputTransformation = remember(draft, linkColor) { draft.outputTransformation(linkColor) },
            lineLimits = TextFieldLineLimits.MultiLine(maxHeightInLines = 6),
            modifier = Modifier.weight(1f).focusRequester(focus),
        )
        IconButton(
            onClick = {
                onSend(draft.serialized)
                draft.clear()
            },
            enabled = enabled && !draft.isBlank,
        ) {
            Icon(Icons.AutoMirrored.Filled.Send, contentDescription = stringResource(R.string.send))
        }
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
