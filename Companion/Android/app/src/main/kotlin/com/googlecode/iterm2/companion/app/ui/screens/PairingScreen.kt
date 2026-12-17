package com.googlecode.iterm2.companion.app.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.GppMaybe
import androidx.compose.material.icons.filled.Shield
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.googlecode.iterm2.companion.app.R
import kotlinx.coroutines.delay

/** Everything the pairing screen shows. */
data class PairingUiState(
    val isReconnect: Boolean = false,
    val status: String = "",
    val startedAtMillis: Long? = null,
    val sasCode: String? = null,
    /** A non-default relay host to disclose next to the SAS code. */
    val relayHostToShow: String? = null,
    val error: String? = null,
    val errorDetails: String? = null,
    val reconnectProblem: String? = null,
    val reconnectProblemDetails: String? = null,
)

@Composable
fun PairingScreen(
    state: PairingUiState,
    onRetry: () -> Unit,
    onPairDifferentMac: () -> Unit,
    onCancel: () -> Unit,
) {
    Column(
        Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = 32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(24.dp),
    ) {
        Spacer(Modifier.weight(1f))
        when {
            state.error != null -> {
                Icon(Icons.Filled.Warning, contentDescription = null, tint = Color(0xFFFF9500), modifier = Modifier.size(56.dp))
                Text(stringResource(R.string.pairing_failed_title), style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
                Text(
                    state.error,
                    style = MaterialTheme.typography.bodyLarge,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center,
                )
                state.errorDetails?.let { DetailsDisclosure(it) }
            }
            state.sasCode != null -> {
                Icon(Icons.Filled.Shield, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(44.dp))
                val spokenCode = state.sasCode.toList().joinToString(" ")
                val description = stringResource(R.string.pairing_code_description, spokenCode)
                Text(
                    state.sasCode,
                    fontFamily = FontFamily.Monospace,
                    fontWeight = FontWeight.SemiBold,
                    fontSize = 56.sp,
                    letterSpacing = 6.sp,
                    modifier = Modifier.semantics { contentDescription = description },
                )
                Text(
                    stringResource(R.string.pairing_enter_code),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center,
                )
                state.relayHostToShow?.let { host ->
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Icon(Icons.Filled.GppMaybe, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                        Text(host, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Text(
                            stringResource(R.string.pairing_custom_relay),
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            textAlign = TextAlign.Center,
                        )
                    }
                }
            }
            else -> {
                CircularProgressIndicator(Modifier.size(48.dp))
                Text(
                    stringResource(if (state.isReconnect) R.string.pairing_connecting else R.string.pairing_pairing),
                    style = MaterialTheme.typography.titleMedium,
                )
                state.startedAtMillis?.let { ElapsedStatus(state.status, it) }
                state.reconnectProblem?.let {
                    Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
                    state.reconnectProblemDetails?.let { details -> DetailsDisclosure(details) }
                }
            }
        }
        Spacer(Modifier.weight(1f))
        if (state.error != null) {
            Button(onClick = onRetry, modifier = Modifier.fillMaxWidth().height(52.dp)) {
                Text(stringResource(R.string.pairing_try_again))
            }
            TextButton(onClick = onPairDifferentMac) { Text(stringResource(R.string.pairing_different_mac)) }
        }
        TextButton(onClick = onCancel, modifier = Modifier.padding(bottom = 24.dp)) {
            Text(stringResource(R.string.cancel))
        }
    }
}

@Composable
private fun ElapsedStatus(status: String, startedAtMillis: Long) {
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(startedAtMillis) {
        while (true) {
            now = System.currentTimeMillis()
            delay(1000)
        }
    }
    val elapsed = ((now - startedAtMillis) / 1000).coerceAtLeast(0).toInt()
    Text(
        stringResource(R.string.pairing_status_elapsed, status, elapsed),
        style = MaterialTheme.typography.bodyMedium,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
}

@Composable
fun DetailsDisclosure(details: String) {
    var expanded by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth()) {
        TextButton(onClick = { expanded = !expanded }) { Text(stringResource(R.string.details)) }
        if (expanded) {
            SelectionContainer {
                Text(
                    details,
                    style = MaterialTheme.typography.bodySmall,
                    modifier = Modifier.heightIn(max = 200.dp).verticalScroll(rememberScrollState()),
                )
            }
        }
    }
}
