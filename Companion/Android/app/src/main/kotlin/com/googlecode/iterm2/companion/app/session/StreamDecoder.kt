package com.googlecode.iterm2.companion.app.session

import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.view.Surface
import com.googlecode.iterm2.companion.app.identity.BuddyLog
import com.googlecode.iterm2.companion.media.DecoderInput
import com.googlecode.iterm2.companion.media.VideoDecoderConfig
import java.nio.ByteBuffer
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Decodes a live session's video onto a Surface with MediaCodec, the Android
 * counterpart of CompanionVideoView's VideoToolbox session. Every codec call
 * runs on one private thread, so no state needs a lock.
 *
 * The decoder starts (and restarts after any error or reconfiguration) by
 * dropping input until a keyframe, asking the Mac for one through [onNeedsKeyframe].
 */
class StreamDecoder(
    private val onNeedsKeyframe: () -> Unit,
    /** The configuration failed [FAILURES_BEFORE_UNUSABLE] times in a row. Called on the decoder thread. */
    private val onUnusable: () -> Unit,
) {
    private val thread = HandlerThread("StreamDecoder").apply { start() }
    private val handler = Handler(thread.looper)
    private var surface: Surface? = null
    private var config: VideoDecoderConfig? = null
    private var codec: MediaCodec? = null
    private val pending = ArrayDeque<DecoderInput>()
    private val freeInputs = ArrayDeque<Int>()
    private var awaitingKeyframe = true
    /** Written on the decoder thread; read there and by [detachSurfaceAndWait]. */
    @Volatile
    private var released = false
    private var rebuildRetryScheduled = false
    private val rebuildRetry = Runnable {
        rebuildRetryScheduled = false
        if (!released && codec == null) rebuild()
    }
    private var rebuildRetryMillis = REBUILD_RETRY_MILLIS
    private var consecutiveFailures = 0
    private val keyframeThrottle = KeyframeThrottle()
    private var keyframeRequestScheduled = false

    fun setSurface(newSurface: Surface?) = post { applySurface(newSurface) }

    /**
     * Detaches the surface and waits until the codec has let go of it, as
     * SurfaceHolder.Callback.surfaceDestroyed requires: the surface is gone once
     * that callback returns.
     */
    fun detachSurfaceAndWait() {
        val done = CountDownLatch(1)
        val posted = handler.post {
            if (!released) applySurface(null)
            done.countDown()
        }
        // A released decoder's looper has quit and drops the post: nothing holds the surface then.
        if (!posted) return
        if (!done.await(DETACH_TIMEOUT_MILLIS, TimeUnit.MILLISECONDS)) {
            BuddyLog.log("StreamDecoder: timed out detaching the surface")
        }
    }

    private fun applySurface(newSurface: Surface?) {
        if (surface === newSurface) return
        surface = newSurface
        rebuild()
    }

    fun configure(newConfig: VideoDecoderConfig) = post {
        if (newConfig.isEquivalent(config)) return@post
        config = newConfig
        consecutiveFailures = 0
        rebuildRetryMillis = REBUILD_RETRY_MILLIS
        rebuild()
    }

    /** Queues one access unit; may be called from any thread. */
    fun enqueue(input: DecoderInput) = post {
        // No codec yet, or setting one up failed and a retry is scheduled.
        if (codec == null) return@post
        if (awaitingKeyframe) {
            if (!input.isKeyframe) return@post
            awaitingKeyframe = false
        }
        pending.addLast(input)
        if (pending.size > MAX_PENDING) {
            // The decoder can't keep up; skip ahead to the next keyframe.
            pending.clear()
            needKeyframe("decoder backlog")
            return@post
        }
        drain()
    }

    fun release() = post {
        releaseCodec()
        // Only now: until the codec has let go of the surface, detachSurfaceAndWait must wait.
        released = true
        thread.quitSafely()
    }

    private fun post(block: () -> Unit) {
        handler.post { if (!released) block() }
    }

    private fun needKeyframe(reason: String) {
        if (!awaitingKeyframe) BuddyLog.log("StreamDecoder: requesting keyframe ($reason)")
        awaitingKeyframe = true
        requestKeyframe()
    }

    private fun requestKeyframe() {
        if (keyframeRequestScheduled) return
        val now = SystemClock.elapsedRealtime()
        val wait = keyframeThrottle.delayBeforeRequest(now)
        if (wait > 0) {
            keyframeRequestScheduled = true
            handler.postDelayed({
                keyframeRequestScheduled = false
                if (!released && awaitingKeyframe) requestKeyframe()
            }, wait)
            return
        }
        keyframeThrottle.requestSent(now)
        onNeedsKeyframe()
    }

    private fun rebuild() {
        // Any rebuild supersedes a pending retry, so failures never start a second retry chain.
        handler.removeCallbacks(rebuildRetry)
        rebuildRetryScheduled = false
        releaseCodec()
        val s = surface ?: return
        val c = config ?: return
        var decoder: MediaCodec? = null
        try {
            val format = MediaFormat.createVideoFormat(c.mimeType, c.width, c.height)
            c.csd.forEachIndexed { i, bytes -> format.setByteBuffer(VideoDecoderConfig.csdKey(i), ByteBuffer.wrap(bytes)) }
            // The default input buffer suits camera video; a keyframe of a large Retina screen can be bigger.
            format.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, MAX_INPUT_BYTES)
            decoder = MediaCodec.createDecoderByType(c.mimeType)
            decoder.setCallback(Callback(decoder), handler)
            decoder.configure(format, s, null, 0)
            decoder.start()
            codec = decoder
            rebuildRetryMillis = REBUILD_RETRY_MILLIS
            consecutiveFailures = 0
            BuddyLog.log("StreamDecoder: configured ${c.mimeType} ${c.width}x${c.height} on ${decoder.name}")
        } catch (e: Exception) {
            BuddyLog.log("StreamDecoder: configure failed: $e")
            if (codec == null) decoder?.release()
            releaseCodec()
            // Retries a few times (a codec may free up), then says so rather than show black
            // forever, and stops: the error stays on screen until a new configuration arrives.
            consecutiveFailures += 1
            if (consecutiveFailures >= FAILURES_BEFORE_UNUSABLE) {
                onUnusable()
                return
            }
            scheduleRebuildRetry()
            return
        }
        needKeyframe("decoder (re)configured")
    }

    /** The Mac sends keyframes only when asked, so a failed setup retries on its own, backing off. */
    private fun scheduleRebuildRetry() {
        if (rebuildRetryScheduled) return
        rebuildRetryScheduled = true
        val wait = rebuildRetryMillis
        rebuildRetryMillis = (rebuildRetryMillis * 2).coerceAtMost(MAX_REBUILD_RETRY_MILLIS)
        handler.postDelayed(rebuildRetry, wait)
    }

    private fun releaseCodec() {
        codec?.let {
            try {
                it.stop()
            } catch (_: Exception) {
            }
            it.release()
        }
        codec = null
        pending.clear()
        freeInputs.clear()
    }

    private fun drain() {
        val decoder = codec ?: return
        while (pending.isNotEmpty() && freeInputs.isNotEmpty()) {
            val input = pending.removeFirst()
            val index = freeInputs.removeFirst()
            val buffer = decoder.getInputBuffer(index) ?: continue
            if (buffer.capacity() < input.data.size) {
                BuddyLog.log("StreamDecoder: ${input.data.size}-byte access unit exceeds the ${buffer.capacity()}-byte input buffer")
                decoder.queueInputBuffer(index, 0, 0, input.presentationTimeUs, 0)
                needKeyframe("oversized access unit")
                continue
            }
            buffer.clear()
            buffer.put(input.data)
            decoder.queueInputBuffer(index, 0, input.data.size, input.presentationTimeUs, input.flags)
        }
    }

    private inner class Callback(private val owner: MediaCodec) : MediaCodec.Callback() {
        override fun onInputBufferAvailable(codec: MediaCodec, index: Int) {
            if (codec !== this@StreamDecoder.codec || codec !== owner) return
            freeInputs.addLast(index)
            drain()
        }

        override fun onOutputBufferAvailable(codec: MediaCodec, index: Int, info: MediaCodec.BufferInfo) {
            if (codec !== this@StreamDecoder.codec) return
            // Show every frame as soon as it's decoded: this is a live view.
            codec.releaseOutputBuffer(index, info.size > 0)
            if (info.size > 0) keyframeThrottle.frameDecoded()
        }

        override fun onError(codec: MediaCodec, e: MediaCodec.CodecException) {
            if (codec !== this@StreamDecoder.codec) return
            BuddyLog.log("StreamDecoder: codec error ${e.diagnosticInfo} (recoverable=${e.isRecoverable}, transient=${e.isTransient})")
            rebuild()
        }

        override fun onOutputFormatChanged(codec: MediaCodec, format: MediaFormat) = Unit
    }

    private companion object {
        /** About half a second of frames at 30 fps. */
        const val MAX_PENDING = 15
        const val MAX_INPUT_BYTES = 4 shl 20
        const val DETACH_TIMEOUT_MILLIS = 1_000L
        const val REBUILD_RETRY_MILLIS = 2_000L
        const val MAX_REBUILD_RETRY_MILLIS = 30_000L
        const val FAILURES_BEFORE_UNUSABLE = 3
    }
}
