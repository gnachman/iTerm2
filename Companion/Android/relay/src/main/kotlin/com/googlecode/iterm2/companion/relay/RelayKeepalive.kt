package com.googlecode.iterm2.companion.relay

import com.googlecode.iterm2.companion.core.transport.CompanionLog
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Pings a relay socket so a parked or quiet connection is not reaped by the
 * edge (observed around 30 seconds idle), and reports the socket's death. When
 * a ping fails, the loop ends and the death handler fires, so the owner can
 * hard-close even if an in-flight receive does not unblock on its own. A
 * deliberate [stop] never fires it. Mirrors RelayKeepalive.swift.
 *
 * @param scope where the loop runs. Tests pass one on a virtual-time dispatcher.
 */
class RelayKeepalive(
    intervalMillis: Long,
    private val scope: CoroutineScope = defaultScope(),
    private val ping: suspend () -> Boolean,
) {
    // A zero interval with an always-succeeding ping would busy-spin.
    private val intervalMillis = maxOf(intervalMillis, MINIMUM_INTERVAL_MILLIS)
    private val lock = Any()
    private var job: Job? = null
    private var stopped = false
    private var onDeath: (() -> Unit)? = null

    /** Invoked once if a ping fails (the socket died), never after [stop]. */
    fun setOnDeath(handler: () -> Unit) {
        synchronized(lock) { onDeath = handler }
    }

    private fun fireDeath() {
        val handler = synchronized(lock) { if (stopped) null else onDeath }
        handler?.invoke()
    }

    fun start() {
        synchronized(lock) {
            if (stopped || job != null) return
            job = scope.launch {
                while (isActive) {
                    delay(intervalMillis)
                    if (!ping()) {
                        fireDeath()
                        break
                    }
                }
            }
        }
    }

    fun stop() {
        val j = synchronized(lock) {
            stopped = true
            val j = job
            job = null
            j
        }
        j?.cancel()
    }

    companion object {
        /** 15 seconds, comfortably under the observed ~30-second idle-reap window. */
        const val DEFAULT_INTERVAL_MILLIS = 15_000L

        /**
         * How long one ping may run before it counts as failed: above a healthy
         * round trip and below the interval. A black-holed half-open socket can
         * leave a ping waiting forever, which would wedge the loop with no
         * failure and so no teardown and no reconnect.
         */
        const val PING_TIMEOUT_MILLIS = 10_000L

        private const val MINIMUM_INTERVAL_MILLIS = 1L

        internal fun defaultScope(): CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    }
}

/**
 * Runs [ping], returning its result, or null if [timeoutMillis] elapse first.
 * The ping runs in [scope], not as a child of the caller, so a ping that
 * ignores cancellation cannot hold this function past the timeout: it is
 * cancelled and abandoned. Mirrors withPingTimeout in RelayTransport.swift.
 */
internal suspend fun withPingTimeout(
    timeoutMillis: Long,
    scope: CoroutineScope,
    ping: suspend () -> Boolean,
): Boolean? {
    val attempt = scope.async { runCatching { ping() }.getOrDefault(false) }
    val result = withTimeoutOrNull(timeoutMillis) { attempt.await() }
    if (result == null) attempt.cancel()
    return result
}

/**
 * The keepalive for a relay socket: a ping that fails, or hangs past the ping
 * timeout, CANCELS the socket and fires the death handler. A half-open
 * connection (after a network change, or the edge reaping it without a close
 * frame) would otherwise leave a parked receive blocked forever, and the
 * error-driven reconnect path would never engage.
 */
internal fun relayKeepalive(
    ws: RelayWebSocket,
    intervalMillis: Long = RelayKeepalive.DEFAULT_INTERVAL_MILLIS,
    pingTimeoutMillis: Long = RelayKeepalive.PING_TIMEOUT_MILLIS,
    scope: CoroutineScope = RelayKeepalive.defaultScope(),
): RelayKeepalive =
    RelayKeepalive(intervalMillis, scope) {
        val pinged = withPingTimeout(pingTimeoutMillis, scope) { ws.sendPing() }
        if (pinged == true) {
            true
        } else {
            CompanionLog.log {
                if (pinged == null) {
                    "relay keepalive ping TIMED OUT after ${pingTimeoutMillis / 1000}s -> cancelling socket"
                } else {
                    "relay keepalive ping FAILED -> cancelling socket"
                }
            }
            ws.cancel()
            false
        }
    }
