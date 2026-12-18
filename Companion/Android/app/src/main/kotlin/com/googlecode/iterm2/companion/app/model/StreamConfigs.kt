package com.googlecode.iterm2.companion.app.model

import com.googlecode.iterm2.companion.wire.CompanionStreamConfig

/**
 * Stream configurations that arrived before the start reply named their stream. The Mac sends
 * the reply, the configuration and the first frames back to back, and the reply reaches the
 * stream state only after a few hops on the main thread, so the configuration can get there
 * first. Without it the session view would wait forever, since the Mac sends nothing more for
 * a static screen. Main thread only.
 */
class EarlyStreamConfigs(private val capacity: Int = 4) {
    private val byStream = LinkedHashMap<UInt, CompanionStreamConfig>()

    fun hold(config: CompanionStreamConfig) {
        byStream.remove(config.streamID)
        byStream[config.streamID] = config
        while (byStream.size > capacity) {
            byStream.remove(byStream.keys.first())
        }
    }

    /** The configuration held for [streamID], if any, which is forgotten. */
    fun take(streamID: UInt): CompanionStreamConfig? = byStream.remove(streamID)

    fun clear() = byStream.clear()
}

/**
 * Applies a configuration for this stream. A configuration with new parameter sets may be usable
 * where the last one wasn't, so it clears the error; a mere resend keeps it.
 */
fun AppModel.StreamState.withConfig(config: CompanionStreamConfig): AppModel.StreamState {
    val old = this.config
    val changed = old == null || old.generationId != config.generationId ||
        !old.codecExtradata.contentEquals(config.codecExtradata)
    return copy(
        config = config,
        error = if (changed) null else error,
        firstAbsLine = config.firstAbsLine,
        totalLines = config.totalLines,
        // A new generation after the first renumbers the lines, so the selection's are stale;
        // the Mac sends the reflowed selection. The first keeps one sent on subscribe.
        selection = if (old != null && old.generationId != config.generationId) null else selection,
    )
}

/**
 * A configuration from the Mac. It applies to this stream if the stream has adopted its ID; a
 * stream still waiting for its start reply holds it in [early] for [adopt] to apply.
 */
fun AppModel.StreamState.receiving(config: CompanionStreamConfig, early: EarlyStreamConfigs): AppModel.StreamState {
    if (streamID == config.streamID) return withConfig(config)
    if (streamID == null && !paused && ended == null) early.hold(config)
    return this
}

/** The start reply named this stream's ID: take it, with any configuration that came first. */
fun AppModel.StreamState.adopt(streamID: UInt, early: EarlyStreamConfigs): AppModel.StreamState {
    val adopted = copy(streamID = streamID)
    return early.take(streamID)?.let { adopted.withConfig(it) } ?: adopted
}
