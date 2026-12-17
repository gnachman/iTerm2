package com.googlecode.iterm2.companion.app.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedSecureTextField
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextFieldLabelScope
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.googlecode.iterm2.companion.app.R
import com.googlecode.iterm2.companion.app.model.MacAlertTracker.CardState
import com.googlecode.iterm2.companion.wire.CompanionModalAlert

/**
 * A modal alert showing on the Mac, answerable from the phone (the Mac's
 * iTermWarning makes them remotely answerable). Only buttons the Mac offers
 * remotely appear. It goes away when the Mac's next status no longer lists it;
 * “Not now” sets it aside behind [MacAlertPill].
 */
@Composable
fun MacAlertDialog(
    alert: CompanionModalAlert,
    state: CardState,
    onAnswer: (buttonIndex: Int, suppress: Boolean, inputs: Map<String, String>) -> Unit,
    onNotNow: () -> Unit,
) {
    var suppress by remember(alert.id) { mutableStateOf(alert.suppressionDefault) }
    val fields = remember(alert.id) { alert.inputs.associate { it.id to TextFieldState(it.value) } }
    val offered = alert.buttons.withIndex().filter { it.value.offered }
    AlertDialog(
        onDismissRequest = onNotNow,
        title = {
            Column {
                Text(stringResource(R.string.mac_alert_on_your_mac), style = MaterialTheme.typography.labelMedium)
                Text(alert.heading)
            }
        },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (alert.body.isNotEmpty()) Text(alert.body)
                if (alert.hasAccessory) {
                    Text(
                        stringResource(R.string.mac_alert_more_details),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                alert.inputs.forEach { input -> AlertInput(input, fields.getValue(input.id)) }
                when {
                    state == CardState.ANSWER_ON_MAC -> Notice(stringResource(R.string.mac_alert_answer_on_mac))
                    offered.isEmpty() -> Notice(stringResource(R.string.mac_alert_no_buttons))
                }
                alert.suppressionLabel?.let { label ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(checked = suppress, onCheckedChange = { suppress = it })
                        Text(label, style = MaterialTheme.typography.bodyMedium)
                    }
                }
            }
        },
        confirmButton = {
            Column(horizontalAlignment = Alignment.End) {
                if (state == CardState.SENDING) {
                    CircularProgressIndicator(Modifier.padding(8.dp).size(24.dp))
                }
                offered.forEach { (index, button) ->
                    TextButton(
                        enabled = state == CardState.READY,
                        onClick = { onAnswer(index, suppress, fields.mapValues { it.value.text.toString() }) },
                    ) {
                        Text(
                            button.title,
                            color = if (button.isDestructive) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary,
                        )
                    }
                }
                TextButton(onClick = onNotNow) { Text(stringResource(R.string.mac_alert_not_now)) }
            }
        },
    )
}

@Composable
private fun AlertInput(input: CompanionModalAlert.Input, state: TextFieldState) {
    val label: (@Composable TextFieldLabelScope.() -> Unit)? = input.label?.let { { Text(it) } }
    if (input.kind == CompanionModalAlert.Input.SECRET_KIND) {
        OutlinedSecureTextField(state = state, label = label, modifier = Modifier.fillMaxWidth())
    } else {
        OutlinedTextField(
            state = state,
            label = label,
            keyboardOptions = KeyboardOptions(
                keyboardType = if (input.kind == CompanionModalAlert.Input.INTEGER_KIND) KeyboardType.Number else KeyboardType.Text,
            ),
            lineLimits = TextFieldLineLimits.SingleLine,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

@Composable
private fun Notice(text: String) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Default.Warning, contentDescription = null, tint = MaterialTheme.colorScheme.error)
        Text(text, style = MaterialTheme.typography.bodySmall, modifier = Modifier.padding(start = 8.dp))
    }
}

/** A compact reminder of an alert waiting on the Mac; tapping it opens the card. */
@Composable
fun MacAlertPill(alert: CompanionModalAlert, onOpen: () -> Unit, modifier: Modifier = Modifier) {
    Surface(
        onClick = onOpen,
        shape = MaterialTheme.shapes.extraLarge,
        color = MaterialTheme.colorScheme.tertiaryContainer,
        shadowElevation = 4.dp,
        modifier = modifier,
    ) {
        Row(Modifier.padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Default.Warning, contentDescription = null, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Text(
                stringResource(R.string.mac_alert_pill, alert.heading),
                style = MaterialTheme.typography.labelLarge,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}
