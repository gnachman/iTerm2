package com.googlecode.iterm2.companion.app.ui.screens

import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.unit.dp
import com.googlecode.iterm2.companion.app.R
import com.googlecode.iterm2.companion.wire.CompanionBrowserNavigationState

/**
 * Back, forward, an address field, and reload or stop for a browser session, port of the
 * iOS BrowserControlsBar. Go loads what was typed: the Mac opens an address or searches
 * for anything else.
 */
@Composable
fun BrowserControlsBar(
    navigation: CompanionBrowserNavigationState?,
    isLive: Boolean,
    onBack: () -> Unit,
    onForward: () -> Unit,
    onReload: () -> Unit,
    onStop: () -> Unit,
    onLoad: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val url = navigation?.url.orEmpty()
    var address by remember { mutableStateOf(TextFieldValue(url)) }
    var focused by remember { mutableStateOf(false) }
    val focusManager = LocalFocusManager.current
    // Don't replace what the user is typing.
    LaunchedEffect(url) { if (!focused) address = TextFieldValue(url) }
    Surface(tonalElevation = 3.dp, modifier = modifier.fillMaxWidth()) {
        Row(Modifier.padding(horizontal = 4.dp, vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack, enabled = isLive && navigation?.canGoBack == true) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back))
            }
            IconButton(onClick = onForward, enabled = isLive && navigation?.canGoForward == true) {
                Icon(Icons.AutoMirrored.Filled.ArrowForward, contentDescription = stringResource(R.string.browser_forward))
            }
            OutlinedTextField(
                value = address,
                onValueChange = { address = it },
                enabled = isLive,
                singleLine = true,
                textStyle = MaterialTheme.typography.bodyMedium,
                placeholder = { Text(stringResource(R.string.browser_address_placeholder)) },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Go, autoCorrectEnabled = false),
                keyboardActions = KeyboardActions(onGo = {
                    onLoad(address.text)
                    focusManager.clearFocus()
                }),
                modifier = Modifier.weight(1f).onFocusChanged { state ->
                    if (state.isFocused == focused) return@onFocusChanged
                    focused = state.isFocused
                    // Select the address so typing replaces it; leaving without going anywhere restores it.
                    address = if (focused) address.copy(selection = TextRange(0, address.text.length)) else TextFieldValue(url)
                },
            )
            if (navigation?.isLoading == true) {
                IconButton(onClick = onStop, enabled = isLive) {
                    Icon(Icons.Filled.Close, contentDescription = stringResource(R.string.browser_stop))
                }
            } else {
                IconButton(onClick = onReload, enabled = isLive && navigation != null) {
                    Icon(Icons.Filled.Refresh, contentDescription = stringResource(R.string.browser_reload))
                }
            }
        }
    }
}
