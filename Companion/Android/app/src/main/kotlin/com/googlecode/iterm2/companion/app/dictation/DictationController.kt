package com.googlecode.iterm2.companion.app.dictation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/**
 * The one owner of dictation, port of DictationController: which composer holds the mic.
 * Starting waits on a model download and load, so every step after a wait checks that the
 * composer still owns it; one that left meanwhile mustn't leave a microphone on.
 */
class DictationController(val models: WhisperModelManager, val voice: VoiceCapture) {
    init {
        // The microphone stopping by itself mustn't leave a composer owning a dead recording.
        voice.onInterrupted = { owner = null }
    }

    var owner by mutableStateOf<Any?>(null)
        private set

    fun owns(token: Any) = owner === token

    fun isActive(token: Any) = owns(token) && voice.state != VoiceCapture.State.IDLE

    sealed interface StartOutcome {
        data object Started : StartOutcome
        data object Busy : StartOutcome
        data object Superseded : StartOutcome
        data class Failed(val message: String?) : StartOutcome
    }

    /** Claims the mic for [token], readies the model, and starts recording. The caller holds the mic permission. */
    suspend fun start(token: Any): StartOutcome {
        if (owner != null) return StartOutcome.Busy
        owner = token
        try {
            models.prepare()
        } catch (e: Throwable) {
            if (owns(token)) owner = null
            throw e
        }
        if (!owns(token)) return StartOutcome.Superseded
        val model = models.whisper
        if (model == null) {
            owner = null
            return StartOutcome.Failed((models.status as? WhisperModelManager.Status.Failed)?.message)
        }
        return try {
            if (voice.start(model, models.selected.englishOnly)) {
                StartOutcome.Started
            } else {
                owner = null
                StartOutcome.Busy
            }
        } catch (e: Exception) {
            owner = null
            StartOutcome.Failed(e.message)
        }
    }

    /** Stops and returns the transcript, or null if [token] lost the mic while it finished. */
    suspend fun finish(token: Any): String? {
        if (!owns(token)) return null
        val text = try {
            voice.stop()
        } catch (e: Throwable) {
            // However the stop ended, the recording is over and the mic is free again.
            if (owns(token)) owner = null
            throw e
        }
        // Lost the mic while it finished (the screen left, the app went to the background).
        if (!owns(token)) return null
        owner = null
        return text
    }

    /** [token]'s composer went away: drop the recording. */
    fun relinquish(token: Any) {
        if (!owns(token)) return
        voice.cancel()
        owner = null
    }

    /** Unpairing and the like: stop whoever is dictating. */
    fun cancelActive() {
        owner ?: return
        voice.cancel()
        owner = null
    }
}
