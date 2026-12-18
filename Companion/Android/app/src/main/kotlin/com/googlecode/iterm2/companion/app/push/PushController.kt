package com.googlecode.iterm2.companion.app.push

import android.Manifest
import android.app.Activity
import android.app.Application
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.content.edit
import com.googlecode.iterm2.companion.app.connection.CompanionClient
import com.googlecode.iterm2.companion.app.connection.CompanionSession
import com.googlecode.iterm2.companion.app.connection.PairingEstablisher
import com.googlecode.iterm2.companion.app.identity.BuddyLog
import com.googlecode.iterm2.companion.app.identity.PhoneIdentity
import com.googlecode.iterm2.companion.core.push.PushNonceCrypto
import com.googlecode.iterm2.companion.wire.CompanionPushAuthorization
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ProcessLifecycleOwner
import com.googlecode.iterm2.companion.core.toHex
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive
import org.unifiedpush.android.connector.UnifiedPush
import org.unifiedpush.android.connector.data.ResolvedDistributor
import kotlin.coroutines.cancellation.CancellationException

/**
 * Notifications for the Android app, through UnifiedPush instead of APNs: a distributor app
 * the user chooses (such as ntfy) holds the connection that pushes arrive on, so nothing here
 * involves Google. Mirrors the iOS app's push status reporting and its Notification Service
 * Extension: a wakeup push makes the phone connect, ask the Mac what's new, and show it.
 */
class PushController(
    private val app: Application,
    private val identity: PhoneIdentity,
    private val establisher: PairingEstablisher,
    /** Where state changes and the work that makes them run: the main thread. */
    private val scope: CoroutineScope,
    /** Where a wakeup's connection reads. */
    private val io: CoroutineScope,
    /** The app's live connection to the Mac, if any. */
    private val currentClient: () -> CompanionClient?,
    /** Whether the user is looking at this chat right now, so a notification for it would be noise. */
    private val isChatOnScreen: (String) -> Boolean,
    /** Whether the app is in front, where its own connection shows what's new. */
    private val isAppInForeground: () -> Boolean,
    private val registrar: PushRelayRegistrar = PushRelayRegistrar(),
) {
    private val prefs = app.getSharedPreferences("push", Context.MODE_PRIVATE)
    private val watermarks = WatermarkStore(PrefsWatermarkBacking(app.getSharedPreferences("push-watermarks", Context.MODE_PRIVATE)))
    private val notifier = BuddyNotifier(app)
    private val syncing = Mutex()

    var authorization by mutableStateOf(readAuthorization())
        private set

    /** The distributor app pushes come through, or null if none is chosen. */
    var distributor by mutableStateOf(UnifiedPush.getAckDistributor(app))
        private set

    /** Whether any distributor is installed; without one, the user has to install one first. */
    var distributorInstalled by mutableStateOf(false)
        private set

    /** Whether the distributor gave this phone an endpoint, so pushes can reach it. */
    var hasEndpoint by mutableStateOf(false)
        private set

    /** The distributor's app name, for Settings. */
    fun distributorLabel(): String? = distributor?.let { pkg ->
        try {
            app.packageManager.getApplicationLabel(app.packageManager.getApplicationInfo(pkg, 0)).toString()
        } catch (_: PackageManager.NameNotFoundException) {
            pkg
        }
    }

    /** How many distributors are installed; with more than one the user may switch. */
    var distributorCount by mutableStateOf(0)
        private set

    /** A permission prompt is wanted; the activity shows the system's when it can. Carries the Mac's request id, if it asked. */
    data class PromptRequest(val macRequestID: ULong?)

    var pendingPrompt by mutableStateOf<PromptRequest?>(null)
        private set

    /** After a fresh pairing, offer notifications once before the system prompt, as iOS does. */
    var showOptIn by mutableStateOf(false)

    // region Permission

    private fun readAuthorization(): CompanionPushAuthorization = when {
        NotificationManagerCompat.from(app).areNotificationsEnabled() &&
            (Build.VERSION.SDK_INT < 33 || ContextCompat.checkSelfPermission(app, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) ->
            CompanionPushAuthorization.AUTHORIZED
        Build.VERSION.SDK_INT >= 33 && !prefs.getBoolean(ASKED_KEY, false) -> CompanionPushAuthorization.NOT_DETERMINED
        else -> CompanionPushAuthorization.DENIED
    }

    fun refresh() {
        authorization = readAuthorization()
        distributor = UnifiedPush.getAckDistributor(app)
        distributorCount = UnifiedPush.getDistributors(app).size
        distributorInstalled = distributorCount > 0
        hasEndpoint = subscription() != null
    }

    init {
        refresh()
    }

    /** Asks for permission if it's undecided, else reports what it is. Port of ensureNotificationPermission. */
    fun ensurePermission(macRequestID: ULong?) {
        refresh()
        if (authorization == CompanionPushAuthorization.NOT_DETERMINED) {
            if (ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) {
                pendingPrompt = PromptRequest(macRequestID)
            } else {
                // The prompt waits for the app to come forward; the Mac mustn't wait that long.
                answer(macRequestID)
                pendingPrompt = PromptRequest(null)
            }
            return
        }
        answer(macRequestID)
        if (authorization == CompanionPushAuthorization.AUTHORIZED) subscribe()
        reportStatus()
    }

    /** The system prompt was answered (or skipped, below Android 13). */
    fun permissionPromptFinished() {
        val request = pendingPrompt
        pendingPrompt = null
        prefs.edit { putBoolean(ASKED_KEY, true) }
        refresh()
        answer(request?.macRequestID)
        if (authorization == CompanionPushAuthorization.AUTHORIZED) subscribe()
        reportStatus()
    }

    private fun answer(macRequestID: ULong?) {
        macRequestID ?: return
        val c = currentClient() ?: return
        val auth = authorization
        scope.launch {
            try {
                c.sendNotificationPermissionResponse(macRequestID, auth)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                BuddyLog.log("Notification permission response failed: $e")
            }
        }
    }

    // endregion

    // region Distributor and endpoint

    /** A distributor must be chosen, which takes an activity; the UI calls [useDefaultDistributor] when it can. */
    var wantsDistributor by mutableStateOf(false)
        private set

    /**
     * Subscribes through the chosen distributor. The distributor answers with an endpoint (in
     * [BuddyPushService]), which [endpointChanged] registers.
     */
    private fun subscribe(automatic: Boolean = false) {
        when {
            // Saved, even if it hasn't answered yet: registering goes to it.
            UnifiedPush.getSavedDistributor(app) != null -> UnifiedPush.register(app)
            // On a connection, only take a distributor that needs no choosing: a chooser that
            // came back every reconnect after being dismissed would nag. Settings offers it.
            automatic -> if (UnifiedPush.resolveDefaultDistributor(app) is ResolvedDistributor.Found) wantsDistributor = true
            else -> wantsDistributor = true
        }
    }

    /** Uses the distributor already chosen, or the user's default, or the only one installed. */
    fun useDefaultDistributor(activity: Activity) {
        wantsDistributor = false
        UnifiedPush.tryUseCurrentOrDefaultDistributor(activity) { found ->
            refresh()
            if (found) {
                UnifiedPush.register(app)
            } else {
                BuddyLog.log("Push: no UnifiedPush distributor to use")
            }
        }
    }

    /** Lets the user choose among several installed distributors. */
    fun pickDistributor(activity: Activity) {
        UnifiedPush.tryPickDistributor(activity) { picked ->
            refresh()
            if (picked) UnifiedPush.register(app)
        }
    }

    fun endpointChanged(endpoint: String, p256dh: String, auth: String) {
        val changed = subscription() != PushRelayRegistrar.WebPush(endpoint, p256dh, auth)
        if (!changed) {
            // The distributor confirming what it gave before: every connection renews it already.
            refresh()
            return
        }
        prefs.edit {
            putString(ENDPOINT_KEY, endpoint)
            putString(P256DH_KEY, p256dh)
            putString(AUTH_KEY, auth)
        }
        BuddyLog.log("Push: new endpoint from ${UnifiedPush.getAckDistributor(app)}")
        refresh()
        registerAndReport()
    }

    fun endpointLost() {
        prefs.edit {
            remove(ENDPOINT_KEY)
            remove(P256DH_KEY)
            remove(AUTH_KEY)
        }
        BuddyLog.log("Push: endpoint gone")
        refresh()
        reportStatus()
    }

    private fun subscription(): PushRelayRegistrar.WebPush? {
        val endpoint = prefs.getString(ENDPOINT_KEY, null) ?: return null
        val key = prefs.getString(P256DH_KEY, null) ?: return null
        val auth = prefs.getString(AUTH_KEY, null) ?: return null
        return PushRelayRegistrar.WebPush(endpoint, key, auth)
    }

    // endregion

    // region Reporting to the Mac

    /**
     * After each connection: renew the relay registration (it lapses if never renewed) and tell
     * the Mac what this phone can receive. Port of reportPushStatus.
     */
    fun connected(wantsPermission: Boolean, freshPairing: Boolean) {
        refresh()
        when {
            wantsPermission -> ensurePermission(null)
            freshPairing && authorization == CompanionPushAuthorization.NOT_DETERMINED -> showOptIn = true
            // Renews the endpoint, or after an unpair (which forgets the distributor) asks for one again.
            authorization == CompanionPushAuthorization.AUTHORIZED -> subscribe(automatic = true)
        }
        registerAndReport()
    }

    private fun registerAndReport() {
        val sub = subscription()
        scope.launch {
            if (sub != null && readAuthorization() == CompanionPushAuthorization.AUTHORIZED) {
                registrar.register(identity.pushToken().toHex(), identity.pushRelaySecret(), sub)
            }
            sendStatus()
        }
    }

    private fun reportStatus() {
        scope.launch { sendStatus() }
    }

    private suspend fun sendStatus() {
        val c = currentClient() ?: return
        val auth = readAuthorization()
        // A token only once there's somewhere to deliver: without one the Mac knows not to try.
        val withToken = auth == CompanionPushAuthorization.AUTHORIZED && subscription() != null
        try {
            c.sendPushStatus(auth, if (withToken) identity.pushToken() else null, if (withToken) identity.pushRelaySecret() else null)
            BuddyLog.log("Push status sent: $auth (token: $withToken)")
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            BuddyLog.log("Push status send failed: $e")
        }
    }

    /** A fresh pairing: the new Mac's sequence numbers mean nothing next to the old one's. */
    fun pairingReset() {
        watermarks.reset()
        notifier.cancelAll()
    }

    /** The user opened [chatID], so its notifications have done their job. */
    fun chatOpened(chatID: String) = notifier.cancelChat(chatID)

    /** Unpairing: stop receiving, and forget the secret so the old Mac can't push here. */
    fun forget() {
        UnifiedPush.unregister(app)
        prefs.edit { clear() }
        watermarks.reset()
        identity.deletePushRelaySecret()
        notifier.cancelAll()
        refresh()
    }

    // endregion

    // region Receiving

    /** The Mac read chat [chatID] up to [seq] in the app, so a wakeup needn't show it again. */
    fun chatRead(chatID: String, seq: Long) = watermarks.advance(chatID, seq)

    /** A decrypted push: a wakeup to sync, or a plain alert from the notify tool. */
    fun received(content: ByteArray) {
        val message = try {
            Json.parseToJsonElement(content.toString(Charsets.UTF_8)) as? JsonObject
        } catch (e: Exception) {
            null
        }
        when (message?.get("kind")?.jsonPrimitive?.contentOrNull) {
            "wake" -> WakeSyncWorker.enqueue(app, message["n"]?.jsonPrimitive?.contentOrNull)
            "alert" -> notifier.plainAlert(
                message["title"]?.jsonPrimitive?.contentOrNull.orEmpty(),
                message["body"]?.jsonPrimitive?.contentOrNull.orEmpty(),
            )
            else -> BuddyLog.log("Push: ignoring a message of unknown kind")
        }
    }

    /** Whether a wakeup is waiting for the one in progress; its sync will cover any more that come. */
    private var wakeQueued = false

    /** Whether a wakeup was dropped in favor of the waiting one, which must then not vanish silently. */
    private var droppedForQueued = false

    /**
     * Connects without displacing the app's own connection, asks for what's new, and shows it;
     * port of NotificationService.runSync. [WakeSyncWorker] runs it, which keeps the process
     * alive meanwhile. One runs at a time, and one more waits; later ones are dropped, since the
     * waiting sync starts after them and fetches whatever they announced.
     */
    suspend fun wake(sealedNonce: String?) = withContext(Dispatchers.Main) {
        var waiting = false
        if (syncing.isLocked) {
            if (wakeQueued) {
                droppedForQueued = true
                return@withContext
            }
            wakeQueued = true
            waiting = true
        }
        try {
            syncing.withLock {
                if (waiting) {
                    wakeQueued = false
                    droppedForQueued = false
                    waiting = false
                }
                sync(sealedNonce)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            // A push mustn't take the app down; the next one tries again.
            BuddyLog.log("Push: the wakeup failed: $e")
        } finally {
            // Stopped while waiting: a later wakeup must be able to take its place, and one
            // dropped in this one's favor runs after all.
            if (waiting) {
                wakeQueued = false
                if (droppedForQueued) {
                    droppedForQueued = false
                    WakeSyncWorker.enqueue(app, null)
                }
            }
        }
    }

    private suspend fun sync(sealedNonce: String?) {
        val code = identity.pairingCode()
        val roomSecret = identity.existingRoomSecret()
        if (code == null || roomSecret == null) {
            BuddyLog.log("Push: not paired; ignoring the wakeup")
            return
        }
        val nonce = sealedNonce?.let { PushNonceCrypto.open(it, roomSecret) }
        var client: CompanionClient? = null
        val coordinator = SyncCoordinator(watermarks, { messageSeq, alertSeq, limit ->
            val channel = establisher.establishQuietly(code, WAKE_DEADLINE_MILLIS)
                ?: throw IllegalStateException("The room isn't established")
            val c = CompanionClient(CompanionSession(channel)).also { client = it }
            c.start(io, onEvent = {}, onClose = {})
            c.syncSince(messageSeq, alertSeq, limit, nonce)
        })
        val outcome = try {
            withTimeoutOrNull(WAKE_DEADLINE_MILLIS) { coordinator.run() } ?: coordinator.fallback()
        } finally {
            client?.close()
        }
        if (!roomSecret.contentEquals(identity.existingRoomSecret())) {
            // Unpaired or paired anew meanwhile: these numbers belong to the old Mac.
            BuddyLog.log("Push: the pairing changed during the wakeup; dropping its results")
            return
        }
        if (outcome.decision == SyncCoordinator.Decision.Fallback && isAppInForeground()) {
            // Most likely the app's own connection displaced this one; it shows what's new itself.
            BuddyLog.log("Push: no sync, but the app is in front; no generic notice")
            return
        }
        if (notifier.show(outcome.decision, isChatOnScreen)) coordinator.commit(outcome)
    }

    // endregion

    private class PrefsWatermarkBacking(private val prefs: android.content.SharedPreferences) : WatermarkBacking {
        override fun get(key: String): Long? = if (prefs.contains(key)) prefs.getLong(key, 0) else null
        override fun set(key: String, value: Long) = prefs.edit { putLong(key, value) }
        override fun removeAll(prefix: String) = prefs.edit { prefs.all.keys.filter { it.startsWith(prefix) }.forEach { remove(it) } }
    }

    private companion object {
        const val ENDPOINT_KEY = "endpoint"
        const val P256DH_KEY = "p256dh"
        const val AUTH_KEY = "auth"
        const val ASKED_KEY = "askedPermission"

        /** As long as the iOS extension gets, give or take. */
        const val WAKE_DEADLINE_MILLIS = 15_000L

    }
}
