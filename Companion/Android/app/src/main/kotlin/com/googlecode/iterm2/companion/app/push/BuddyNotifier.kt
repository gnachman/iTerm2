package com.googlecode.iterm2.companion.app.push

import android.annotation.SuppressLint
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.googlecode.iterm2.companion.app.MainActivity
import com.googlecode.iterm2.companion.app.R
import com.googlecode.iterm2.companion.app.identity.BuddyLog

/**
 * Posts what a wakeup found, as the iOS Notification Service Extension does: one notification
 * per message or alert, with the sound and any "(+ more)" on the newest.
 */
class BuddyNotifier(private val context: Context) {
    private val manager = NotificationManagerCompat.from(context)

    init {
        manager.createNotificationChannelsCompat(
            listOf(
                channel(CHATS, R.string.notification_channel_chats, NotificationManager.IMPORTANCE_HIGH),
                channel(ALERTS, R.string.notification_channel_alerts, NotificationManager.IMPORTANCE_HIGH),
            ).map { androidx.core.app.NotificationChannelCompat.Builder(it.id, it.importance).setName(it.name).build() },
        )
    }

    private fun channel(id: String, name: Int, importance: Int) = NotificationChannel(id, context.getString(name), importance)

    /**
     * Shows [decision]. True when the watermarks may advance: what was fetched was shown (or
     * deliberately not, for a chat on screen). False after a fallback or when posting failed,
     * so the next wakeup fetches the same items again.
     */
    fun show(decision: SyncCoordinator.Decision, isChatOnScreen: (String) -> Boolean): Boolean = when (decision) {
        SyncCoordinator.Decision.Silent -> true
        SyncCoordinator.Decision.Fallback -> {
            post(GENERIC_TAG, CHATS, context.getString(R.string.app_name), context.getString(R.string.notification_generic), chatID = null, silent = false)
            false
        }
        is SyncCoordinator.Decision.Content -> {
            // Real content now stands in for an earlier generic notice.
            manager.cancel(GENERIC_TAG, ID)
            val shown = decision.items.filter { it !is SyncCoordinator.Item.Message || !isChatOnScreen(it.chatID) }
            val newest = shown.indexOfLast { it !is SyncCoordinator.Item.Placeholder }
            var ok = true
            shown.forEachIndexed { i, item ->
                val more = decision.truncated && i == newest
                ok = ok and when (item) {
                    is SyncCoordinator.Item.Message -> post(
                        chatTag(item.chatID) + item.uniqueID, CHATS, item.chatName, withMore(item.body, more),
                        chatID = item.chatID, silent = i != newest,
                    )
                    is SyncCoordinator.Item.Alert -> post(
                        item.alertID.toString(), ALERTS, item.title, withMore(item.body, more),
                        chatID = null, silent = i != newest,
                    )
                    SyncCoordinator.Item.Placeholder -> post(
                        PLACEHOLDER_TAG, CHATS, context.getString(R.string.app_name), context.getString(R.string.notification_placeholder),
                        chatID = null, silent = true,
                    )
                }
            }
            ok
        }
    }

    /** A plain alert the Mac sends through the relay (the notify tool), shown as it came. */
    fun plainAlert(title: String, body: String) {
        post("alert:" + System.nanoTime(), ALERTS, title.ifEmpty { context.getString(R.string.app_name) }, body, chatID = null, silent = false)
    }

    /** Taking a chat's notifications away once its conversation is opened, including ones an earlier run posted. */
    fun cancelChat(chatID: String) {
        val prefix = chatTag(chatID)
        manager.activeNotifications.filter { it.tag?.startsWith(prefix) == true }.forEach { manager.cancel(it.tag, it.id) }
    }

    fun cancelAll() = manager.cancelAll()

    /** A chat's notifications' tags start with this, so they can be found again. */
    private fun chatTag(chatID: String) = "chat:$chatID:"

    private fun withMore(body: String, more: Boolean) = if (more) context.getString(R.string.notification_more, body) else body

    @SuppressLint("MissingPermission") // Checked first: posting without it is the failure this reports.
    private fun post(tag: String, channel: String, title: String, body: String, chatID: String?, silent: Boolean): Boolean {
        if (!manager.areNotificationsEnabled()) return false
        val open = Intent(context, MainActivity::class.java).apply {
            action = ACTION_OPEN
            chatID?.let { putExtra(EXTRA_CHAT_ID, it) }
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val pending = PendingIntent.getActivity(context, tag.hashCode(), open, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val notification = NotificationCompat.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setContentIntent(pending)
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .setSilent(silent)
            .build()
        return try {
            manager.notify(tag, ID, notification)
            true
        } catch (e: SecurityException) {
            BuddyLog.log("Posting a notification failed: $e")
            false
        }
    }

    companion object {
        const val CHATS = "chats"
        const val ALERTS = "alerts"
        const val ACTION_OPEN = "com.googlecode.iterm2.companion.OPEN_NOTIFICATION"
        const val EXTRA_CHAT_ID = "chatID"
        private const val ID = 1
        private const val GENERIC_TAG = "generic"
        private const val PLACEHOLDER_TAG = "placeholder"
    }
}
