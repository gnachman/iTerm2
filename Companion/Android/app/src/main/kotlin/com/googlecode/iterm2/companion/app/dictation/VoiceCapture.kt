package com.googlecode.iterm2.companion.app.dictation

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.googlecode.iterm2.companion.app.identity.BuddyLog
import com.googlecode.iterm2.companion.whisper.WhisperContext
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.util.Locale
import kotlin.coroutines.cancellation.CancellationException
import kotlin.math.sqrt

/**
 * The microphone and the running transcript, port of VoiceCaptureController: records 16 kHz
 * mono audio and, once there's new speech, transcribes the recent audio again, so earlier words
 * can be corrected as context arrives. Everything but the audio reader runs on the main thread.
 */
class VoiceCapture(private val scope: CoroutineScope) {
    enum class State { IDLE, LISTENING, FINALIZING }

    var state by mutableStateOf(State.IDLE)
        private set

    /** The transcript so far. */
    var liveText by mutableStateOf("")
        private set

    /** 0 to 1, for the mic button's pulse. */
    var level by mutableFloatStateOf(0f)
        private set

    /** The recording stopped on its own (the microphone failed or was taken), not by [stop] or [cancel]. */
    var onInterrupted: (() -> Unit)? = null

    /**
     * Bumped by each start and cancel. Work from an earlier recording (a pass, a stop waiting
     * for one, the audio reader) checks it and leaves alone a recording that has since replaced its own.
     */
    private var generation = 0L

    private var recorder: AudioRecord? = null
    private var reader: Job? = null
    private var pass: Job? = null
    private var stopping: CompletableDeferred<String>? = null
    private var whisper: WhisperContext? = null
    private var language = "en"

    /** This recording's audio after what's settled. Each recording gets its own, so a late write from the last one can't land in it. */
    private var audio = SampleBuffer()

    /** Text from audio already dropped from [audio], which passes no longer transcribe again. */
    private var settledText = ""

    /** How much of [audio] the last pass covered, and its transcript. */
    private var transcribedCount = 0
    private var tailText = ""

    /** Voice activity, as iOS judges it: energy well above the recent quietest level. */
    private val recentLevels = ArrayDeque<Float>()
    private var speechSincePass = false

    /**
     * Where the latest quiet stretch ended, counted from the start of the recording rather than of
     * [audio], which settling trims: a place to settle without cutting a word.
     */
    private var lastQuietEnd = 0L

    /** Starts recording with [model]. The caller has the RECORD_AUDIO permission. */
    @SuppressLint("MissingPermission")
    fun start(model: WhisperContext, englishOnly: Boolean): Boolean {
        if (state != State.IDLE) return false
        val minBuffer = AudioRecord.getMinBufferSize(SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_FLOAT)
        // Two seconds, so a busy main thread doesn't cost words.
        val record = AudioRecord(
            MediaRecorder.AudioSource.VOICE_RECOGNITION, SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_FLOAT, maxOf(minBuffer, SAMPLE_RATE * 4 * 2),
        )
        if (record.state != AudioRecord.STATE_INITIALIZED) {
            record.release()
            throw IllegalStateException("The microphone is unavailable")
        }
        record.startRecording()
        if (record.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
            record.release()
            throw IllegalStateException("The microphone is in use")
        }
        generation++
        whisper = model
        language = if (englishOnly) "en" else whisperLanguage(Locale.getDefault())
        clearRecording()
        recorder = record
        state = State.LISTENING
        val gen = generation
        val buffer = audio
        reader = scope.launch(Dispatchers.IO) { read(record, buffer, gen) }
        return true
    }

    private suspend fun read(record: AudioRecord, buffer: SampleBuffer, gen: Long) {
        val chunk = FloatArray(SAMPLE_RATE / 10)
        while (currentCoroutineContext().isActive) {
            val n = record.read(chunk, 0, chunk.size, AudioRecord.READ_BLOCKING)
            if (n <= 0) {
                scope.launch { if (gen == generation && state == State.LISTENING) interrupted("read returned $n") }
                return
            }
            val count = buffer.append(chunk, n)
            var sum = 0f
            for (i in 0 until n) sum += chunk[i] * chunk[i]
            val rms = sqrt(sum / n)
            // Not waited for: the reader must keep up with the microphone whatever the main thread is doing.
            scope.launch { if (gen == generation) chunkArrived(rms, count) }
        }
    }

    private fun interrupted(why: String) {
        BuddyLog.log("Dictation: the microphone stopped ($why)")
        cancel()
        onInterrupted?.invoke()
    }

    private fun chunkArrived(rms: Float, count: Long) {
        // Speech sits around -30 dBFS; scale so it fills most of the range.
        level = (rms * 8).coerceAtMost(1f)
        // The floor is the quietest of the chunks before this one, as on iOS.
        val floor = recentLevels.minOrNull() ?: rms
        recentLevels.addLast(rms)
        if (recentLevels.size > NOISE_WINDOW_CHUNKS) recentLevels.removeFirst()
        if (rms > MIN_SPEECH_RMS && rms > floor * SPEECH_OVER_NOISE) speechSincePass = true else lastQuietEnd = count
        if (state == State.LISTENING && pass == null && speechSincePass && audio.size() - transcribedCount >= SAMPLE_RATE) {
            startPass()
        }
    }

    private fun startPass() {
        val model = whisper ?: return
        val gen = generation
        speechSincePass = false
        pass = scope.launch {
            try {
                transcribe(model, gen)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                BuddyLog.log("Dictation: a pass failed: $e")
            } finally {
                if (gen == generation) pass = null
            }
        }
    }

    /**
     * Transcribes the audio after what's settled. Once there's [SETTLE_SAMPLES] of it, the part up
     * to the latest pause is transcribed and settled on its own, then the rest is transcribed in
     * the same pass, so passes stay within one of whisper's 30-second windows, a settled stretch
     * doesn't end mid-word, and the words after the pause don't drop out of sight meanwhile.
     */
    private suspend fun transcribe(model: WhisperContext, gen: Long) {
        val available = audio.size()
        val quiet = (lastQuietEnd - audio.discarded()).toInt()
        if (available >= SETTLE_SAMPLES && quiet in MIN_SETTLE_SAMPLES..available) {
            val head = model.transcribe(audio.copy(0, quiet), language) ?: return
            if (gen != generation) return
            // The previous tail ran past the pause, so it can't stand in for an empty result here.
            settle(sanitized(head), quiet)
        }
        val end = audio.size()
        if (end == 0) {
            liveText = settledText
            return
        }
        val samples = audio.copy(0, end)
        val text = model.transcribe(samples, language) ?: return
        if (gen != generation) return
        transcribedCount = end
        val cleaned = sanitized(text)
        // A pass that heard nothing it could write keeps what earlier passes found, as on iOS.
        if (cleaned.isNotEmpty() || samples.size < SAMPLE_RATE) tailText = cleaned
        // No pause to settle at: settle it all rather than let passes grow.
        if (end >= SETTLE_SAMPLES) settle(tailText, end)
        liveText = join(settledText, tailText)
    }

    /** Settles [text], the transcript of the first [end] samples, and drops their audio. */
    private fun settle(text: String, end: Int) {
        settledText = join(settledText, text)
        tailText = ""
        audio.discard(end)
        transcribedCount = 0
    }

    /**
     * Stops recording, transcribes what's left, and returns the whole transcript. Calls made
     * while one is finishing get the same result rather than a partial one.
     */
    suspend fun stop(): String {
        stopping?.let { return it.await() }
        if (state != State.LISTENING) return liveText
        val done = CompletableDeferred<String>()
        stopping = done
        val gen = generation
        state = State.FINALIZING
        stopRecorder()
        var finished = false
        try {
            pass?.join()
            val model = whisper
            // Only if speech came after the last pass: whisper given room noise invents words, like “Thank you.”
            if (gen == generation && model != null && speechSincePass && audio.size() > transcribedCount) {
                try {
                    transcribe(model, gen)
                } catch (e: CancellationException) {
                    // The model going away fails this pass; only this coroutine's own cancellation stops the stop.
                    if (!currentCoroutineContext().isActive) throw e
                    BuddyLog.log("Dictation: the final pass was cut off: $e")
                } catch (e: Exception) {
                    BuddyLog.log("Dictation: the final pass failed: $e")
                }
            }
            val text = liveText
            done.complete(text)
            finished = true
            return text
        } finally {
            if (gen == generation) {
                if (!finished) {
                    // Cut off partway: anything still running belongs to a recording that's over.
                    generation++
                    whisper?.cancel()
                }
                reset()
            }
            if (stopping === done) stopping = null
            done.complete(liveText)
        }
    }

    /** Abandons the recording. */
    fun cancel() {
        if (state == State.IDLE) return
        generation++
        whisper?.cancel()
        pass?.cancel()
        stopRecorder()
        stopping?.complete(liveText)
        stopping = null
        reset()
    }

    private fun stopRecorder() {
        reader?.cancel()
        reader = null
        recorder?.let {
            try {
                it.stop()
            } catch (_: IllegalStateException) {
            }
            it.release()
        }
        recorder = null
        level = 0f
    }

    private fun reset() {
        state = State.IDLE
        whisper = null
        pass = null
        clearRecording()
    }

    private fun clearRecording() {
        audio = SampleBuffer()
        settledText = ""
        transcribedCount = 0
        tailText = ""
        liveText = ""
        recentLevels.clear()
        speechSincePass = false
        lastQuietEnd = 0L
    }

    private class SampleBuffer {
        private var data = FloatArray(SAMPLE_RATE * 10)
        private var count = 0
        private var dropped = 0L

        /** Returns how many samples have been recorded in all, including discarded ones. */
        @Synchronized fun append(chunk: FloatArray, n: Int): Long {
            if (count + n > data.size) data = data.copyOf(maxOf(data.size * 2, count + n))
            System.arraycopy(chunk, 0, data, count, n)
            count += n
            return dropped + count
        }

        /** How many samples [discard] has dropped in all. */
        @Synchronized fun discarded() = dropped

        @Synchronized fun copy(from: Int, to: Int): FloatArray = data.copyOfRange(from, to)

        @Synchronized fun size() = count

        /** Drops the first [n] samples. */
        @Synchronized fun discard(n: Int) {
            System.arraycopy(data, n, data, 0, count - n)
            count -= n
            dropped += n
        }
    }

    companion object {
        const val SAMPLE_RATE = 16_000

        /** Settling starts after this much audio, at the latest pause at least [MIN_SETTLE_SAMPLES] in. */
        private const val SETTLE_SAMPLES = SAMPLE_RATE * 25
        private const val MIN_SETTLE_SAMPLES = SAMPLE_RATE * 10

        private const val NOISE_WINDOW_CHUNKS = 20
        private const val SPEECH_OVER_NOISE = 3f
        private const val MIN_SPEECH_RMS = 0.005f

        private val ANNOTATION = Regex("""^\s*[\[(][^\[\]()]*[\])]\s*$""")

        /**
         * Trims, and drops a result that is nothing but one of the annotations Whisper writes
         * for silence or noise, like “[BLANK_AUDIO]” or “(buzzing)”. Dictation that merely
         * contains brackets is left alone.
         */
        fun sanitized(text: String): String {
            val trimmed = text.trim()
            return if (ANNOTATION.matches(trimmed)) "" else trimmed
        }

        private fun join(a: String, b: String) = if (a.isEmpty() || b.isEmpty()) a + b else "$a $b"

        /** Java's legacy and newer codes that whisper spells differently. */
        private val WHISPER_ALIASES = mapOf("nb" to "no", "fil" to "tl", "iw" to "he", "in" to "id", "ji" to "yi")

        /** The language to transcribe [locale] as, or automatic detection for one whisper doesn't know. */
        fun whisperLanguage(locale: Locale): String {
            val code = locale.language.ifEmpty { return "en" }
            val mapped = WHISPER_ALIASES[code] ?: code
            return if (WhisperContext.isLanguage(mapped)) mapped else "auto"
        }
    }
}
