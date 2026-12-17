package com.googlecode.iterm2.companion.app.connection

import com.googlecode.iterm2.companion.app.identity.BuddyLog
import com.googlecode.iterm2.companion.core.transport.TransportException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Like withDeadline, for a request the Mac answers on its main thread: the
 * clock stops while [isMacBlocked] says that thread is stuck (an app-modal
 * alert, say), as iOS's MacRequestWatchdog does. A dead connection still
 * fails the request: the transport's keepalive closes it and fails its waiter.
 */
suspend fun <T> withMacDeadline(
    timeoutMillis: Long,
    label: String,
    isMacBlocked: () -> Boolean,
    pollMillis: Long = 1_000,
    body: suspend () -> T,
): T = coroutineScope {
    val work = async { body() }
    var waited = 0L
    while (withTimeoutOrNull(pollMillis) { work.join() } == null) {
        waited = if (isMacBlocked()) 0 else waited + pollMillis
        if (waited >= timeoutMillis) {
            work.cancel()
            BuddyLog.log("Deadline exceeded: $label")
            throw TransportException.ConnectionFailed("$label timed out")
        }
    }
    work.await()
}
