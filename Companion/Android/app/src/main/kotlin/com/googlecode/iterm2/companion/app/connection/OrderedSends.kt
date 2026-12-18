package com.googlecode.iterm2.companion.app.connection

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.launch

/**
 * Runs sends one at a time in the order they were queued. Coroutines launched one after
 * another don't promise to reach the socket in that order, and a terminal is an ordered
 * byte stream: keys out of order corrupt input, and a selection's first move overtaking
 * its begin is lost. Each send should bound its own time, since a stuck one holds up the
 * rest.
 */
class OrderedSends(scope: CoroutineScope) {
    private val queue = Channel<suspend () -> Unit>(Channel.UNLIMITED)

    init {
        scope.launch {
            for (send in queue) send()
        }
    }

    fun enqueue(send: suspend () -> Unit) {
        queue.trySend(send)
    }
}
