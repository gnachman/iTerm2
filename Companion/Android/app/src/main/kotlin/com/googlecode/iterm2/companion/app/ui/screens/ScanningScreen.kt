package com.googlecode.iterm2.companion.app.ui.screens

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.googlecode.iterm2.companion.app.R
import com.googlecode.iterm2.companion.app.ui.theme.DarkContent

/**
 * The QR scanner. [onCode] returns an error message to show, or null when the
 * code was accepted. A malformed (non-pairing) code is reported quietly as an
 * empty string, so stray QR codes in view don't flash errors.
 */
@Composable
fun ScanningScreen(
    onCode: (String, quietOnMalformed: Boolean) -> String?,
    onBack: () -> Unit,
) {
    var errorMessage by remember { mutableStateOf<String?>(null) }
    var handled by remember { mutableStateOf(false) }
    var manualCode by remember { mutableStateOf("") }
    val cameraUnavailable = stringResource(R.string.scan_camera_unavailable)

    fun handle(text: String, quiet: Boolean) {
        if (handled) return
        val error = onCode(text, quiet)
        when {
            error == null -> handled = true
            error.isNotEmpty() -> errorMessage = error
        }
    }

    DarkContent { Box(Modifier.fillMaxSize().background(Color.Black)) {
        QrScanner(
            onCode = { handle(it, true) },
            onCameraError = { errorMessage = it },
            cameraUnavailableMessage = cameraUnavailable,
            modifier = Modifier.fillMaxSize(),
        )
        BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            val side = minOf(maxWidth, maxHeight) * 0.65f
            Box(Modifier.size(side).border(BorderStroke(3.dp, Color.White.copy(alpha = 0.9f)), RoundedCornerShape(24.dp)))
        }
        Column(Modifier.fillMaxSize().safeDrawingPadding()) {
            IconButton(
                onClick = onBack,
                modifier = Modifier.padding(16.dp).background(Color.Black.copy(alpha = 0.4f), CircleShape),
            ) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back), tint = Color.White)
            }
            Spacer(Modifier.weight(1f))
            Text(
                stringResource(R.string.scan_hint),
                color = Color.White,
                style = MaterialTheme.typography.titleMedium,
                textAlign = TextAlign.Center,
                modifier = Modifier
                    .padding(horizontal = 24.dp)
                    .fillMaxWidth()
                    .background(Color.Black.copy(alpha = 0.55f), RoundedCornerShape(12.dp))
                    .padding(16.dp),
            )
            // A pasted iterm2://pair link, for emulators and devices without a usable camera.
            Row(Modifier.padding(horizontal = 24.dp, vertical = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                OutlinedTextField(
                    value = manualCode,
                    onValueChange = { manualCode = it },
                    placeholder = { Text(stringResource(R.string.scan_manual_hint)) },
                    singleLine = true,
                    modifier = Modifier.weight(1f).background(Color.Black.copy(alpha = 0.55f), RoundedCornerShape(4.dp)),
                )
                Spacer(Modifier.width(8.dp))
                Button(onClick = { handle(manualCode.trim(), false) }, enabled = manualCode.isNotBlank()) {
                    Text(stringResource(R.string.scan_manual_pair))
                }
            }
            errorMessage?.let {
                Text(
                    it,
                    color = Color.White,
                    textAlign = TextAlign.Center,
                    modifier = Modifier
                        .padding(horizontal = 24.dp, vertical = 16.dp)
                        .fillMaxWidth()
                        .background(Color.Red.copy(alpha = 0.85f), RoundedCornerShape(12.dp))
                        .padding(16.dp),
                )
            }
        }
    }
} }
