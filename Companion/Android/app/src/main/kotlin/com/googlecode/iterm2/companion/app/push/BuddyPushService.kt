package com.googlecode.iterm2.companion.app.push

import com.googlecode.iterm2.companion.app.BuddyApplication
import com.googlecode.iterm2.companion.app.identity.BuddyLog
import org.unifiedpush.android.connector.FailedReason
import org.unifiedpush.android.connector.PushService
import org.unifiedpush.android.connector.data.PushEndpoint
import org.unifiedpush.android.connector.data.PushMessage

/** Where the UnifiedPush distributor delivers this app's endpoint and its pushes. */
class BuddyPushService : PushService() {
    private val push get() = (application as BuddyApplication).model.pushController

    override fun onNewEndpoint(endpoint: PushEndpoint, instance: String) {
        // The relay encrypts to these keys (RFC 8291); without them it couldn't deliver.
        val keys = endpoint.pubKeySet ?: run {
            BuddyLog.log("Push: an endpoint without keys; can’t use it")
            return
        }
        push.endpointChanged(endpoint.url, keys.pubKey, keys.auth)
    }

    override fun onMessage(message: PushMessage, instance: String) {
        if (!message.decrypted) {
            BuddyLog.log("Push: a message the connector couldn’t decrypt; ignoring it")
            return
        }
        push.received(message.content)
    }

    override fun onRegistrationFailed(reason: FailedReason, instance: String) {
        BuddyLog.log("Push: registration failed: $reason")
        // A network hiccup leaves the endpoint it gave before working; only the distributor
        // wanting something of the user means there's no endpoint to keep.
        if (reason == FailedReason.ACTION_REQUIRED) push.endpointLost() else push.refresh()
    }

    override fun onUnregistered(instance: String) {
        BuddyLog.log("Push: unregistered by the distributor")
        push.endpointLost()
    }
}
