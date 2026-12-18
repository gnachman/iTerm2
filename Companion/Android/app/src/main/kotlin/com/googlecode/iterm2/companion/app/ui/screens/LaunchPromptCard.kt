package com.googlecode.iterm2.companion.app.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PauseCircle
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.googlecode.iterm2.companion.app.R
import com.googlecode.iterm2.companion.wire.CompanionLaunchPrompt

/**
 * The panel a session shows on the Mac before its program starts, port of
 * LaunchPromptCard.swift: a workgroup's Diff member waiting for changes, or its Code
 * Review member waiting for a prompt. The video doesn't show the panel, so without this
 * the session would look blank and couldn't be started from here. The strings are the
 * Mac's own, already localized there, so they are shown as they come.
 */
@Composable
fun LaunchPromptCard(
    prompt: CompanionLaunchPrompt,
    isSending: Boolean,
    onAnswer: (buttonID: String, text: String?) -> Unit,
    modifier: Modifier = Modifier,
) {
    // What the user typed, or null until they touch the field, which then shows the Mac's text.
    var entered by remember(prompt.id) { mutableStateOf<String?>(null) }
    val text = entered ?: prompt.text
    val focusManager = LocalFocusManager.current
    Surface(shape = RoundedCornerShape(22.dp), tonalElevation = 6.dp, modifier = modifier.widthIn(max = 420.dp).padding(24.dp)) {
        Column(
            Modifier.padding(20.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                Icon(Icons.Filled.PauseCircle, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(stringResource(R.string.launch_prompt_waiting), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (prompt.title.isNotEmpty()) {
                Text(prompt.title, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
            }
            if (prompt.body.isNotEmpty()) {
                // A long body scrolls rather than push the buttons away.
                Box(Modifier.heightIn(max = 220.dp).verticalScroll(rememberScrollState())) {
                    Text(prompt.body, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.fillMaxWidth())
                }
            }
            prompt.textLabel?.let { label ->
                Column(Modifier.fillMaxWidth()) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(label, style = MaterialTheme.typography.bodyMedium)
                        Spacer(Modifier.weight(1f))
                        if (prompt.savedTexts.isNotEmpty()) SavedTextsMenu(prompt.savedTexts) { entered = it }
                    }
                    OutlinedTextField(
                        value = text,
                        onValueChange = { entered = it },
                        enabled = !isSending,
                        textStyle = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
                        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false),
                        modifier = Modifier.fillMaxWidth().heightIn(min = 100.dp, max = 200.dp),
                    )
                }
            }
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                for (button in prompt.buttons) {
                    val answer = {
                        focusManager.clearFocus()
                        onAnswer(button.id, if (prompt.textLabel == null) null else text)
                    }
                    if (button.isDefault) {
                        Button(onClick = answer, enabled = !isSending, modifier = Modifier.fillMaxWidth()) { Text(button.title) }
                    } else {
                        OutlinedButton(onClick = answer, enabled = !isSending, modifier = Modifier.fillMaxWidth()) { Text(button.title) }
                    }
                }
            }
            if (isSending) CircularProgressIndicator()
        }
    }
}

@Composable
private fun SavedTextsMenu(saved: List<CompanionLaunchPrompt.SavedText>, onPick: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        TextButton(onClick = { open = true }) { Text(stringResource(R.string.launch_prompt_saved)) }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            for (entry in saved) {
                DropdownMenuItem(text = { Text(entry.name) }, onClick = {
                    open = false
                    onPick(entry.text)
                })
            }
        }
    }
}
