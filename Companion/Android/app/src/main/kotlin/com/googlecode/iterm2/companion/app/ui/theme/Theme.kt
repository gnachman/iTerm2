package com.googlecode.iterm2.companion.app.ui.theme

import android.os.Build
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext

private val ITermGreen = Color(0xFF2E9E4F)

@Composable
private fun colorScheme(dark: Boolean): ColorScheme {
    val context = LocalContext.current
    return when {
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S ->
            if (dark) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        dark -> darkColorScheme(primary = ITermGreen)
        else -> lightColorScheme(primary = ITermGreen)
    }
}

@Composable
fun BuddyTheme(content: @Composable () -> Unit) {
    val scheme = colorScheme(isSystemInDarkTheme())
    MaterialTheme(colorScheme = scheme) {
        // Paint the scheme's background so screens never show the window's own color behind text.
        Surface(Modifier.fillMaxSize(), color = scheme.background, content = content)
    }
}

/** The dark scheme whatever the system setting, for content drawn over a camera or video. */
@Composable
fun DarkContent(content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = colorScheme(dark = true), content = content)
}
