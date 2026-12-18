package com.googlecode.iterm2.companion.app

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import com.googlecode.iterm2.companion.app.push.BuddyNotifier
import com.googlecode.iterm2.companion.app.ui.BuddyApp

class MainActivity : ComponentActivity() {
    private val model get() = (application as BuddyApplication).model

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent { BuddyApp(model) }
        // Not tied to savedInstanceState: after process death the bundle survives but the model is new.
        model.handleFirstLaunch()
        if (savedInstanceState == null) {
            handlePairingLink(intent)
            handleNotificationTap(intent)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handlePairingLink(intent)
        handleNotificationTap(intent)
    }

    /** A chat's notification opens that chat; others just bring the app forward. */
    private fun handleNotificationTap(intent: Intent?) {
        if (intent?.action != BuddyNotifier.ACTION_OPEN) return
        intent.getStringExtra(BuddyNotifier.EXTRA_CHAT_ID)?.let { model.openFromNotification(it) }
    }

    private fun handlePairingLink(intent: Intent?) {
        val data = intent?.takeIf { it.action == Intent.ACTION_VIEW }?.dataString ?: return
        model.handleExternalLink(data)
    }
}
