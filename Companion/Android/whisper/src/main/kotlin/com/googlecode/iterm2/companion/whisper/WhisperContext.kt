package com.googlecode.iterm2.companion.whisper

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExecutorCoroutineDispatcher
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.withContext
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicLong

/**
 * A loaded whisper.cpp model. A context does one thing at a time, so every call runs on its own
 * thread, which it keeps for itself since a transcription holds it for seconds. [cancel] is the
 * exception: it may come from any thread.
 */
class WhisperContext private constructor(handle: Long) {
    private val thread: ExecutorCoroutineDispatcher = Executors.newSingleThreadExecutor { Thread(it, "whisper") }.asCoroutineDispatcher()

    /** Guarded by itself: [cancel] reads it from any thread while [release] frees it. */
    private val lock = Any()
    private var handle = handle

    private val calls = AtomicLong(0)

    /**
     * The text spoken in [samples] (16 kHz mono, -1 to 1), or null if [cancel] came after this
     * was called and before it returned. [language] is a code whisper knows, such as "en".
     */
    suspend fun transcribe(samples: FloatArray, language: String): String? {
        val call = calls.incrementAndGet()
        return withContext(thread) {
            val h = synchronized(lock) { handle }
            check(h != 0L) { "Released" }
            nativeTranscribe(h, call, samples, language, THREADS)?.toString(Charsets.UTF_8)
        }
    }

    /** Cancels every transcription asked for so far, whether it has started or not. */
    fun cancel() = synchronized(lock) {
        if (handle != 0L) nativeCancel(handle, calls.get())
    }

    /** Frees the model once any transcription in progress is done. */
    suspend fun release() {
        withContext(thread) {
            synchronized(lock) {
                if (handle != 0L) nativeFree(handle)
                handle = 0
            }
        }
        thread.close()
    }

    companion object {
        /**
         * Whether whisper.cpp is here: it's built for 64-bit phones only, and a 32-bit one can
         * still install the app. Nothing else in here may be used without it.
         */
        val isAvailable: Boolean by lazy {
            try {
                System.loadLibrary("buddywhisper")
                true
            } catch (_: UnsatisfiedLinkError) {
                false
            }
        }

        /** Big cores do the work; more threads than that only contend. */
        private val THREADS = Runtime.getRuntime().availableProcessors().coerceIn(1, 4)

        /**
         * Loads the model at [file], or null if it isn't a model whisper.cpp can read.
         * [nativeLibraryDir] is where ggml finds its CPU backends: the app's native library folder.
         */
        suspend fun load(file: File, nativeLibraryDir: String): WhisperContext? = withContext(Dispatchers.IO) {
            check(isAvailable) { "whisper.cpp isn’t built for this device" }
            check(nativeLoadBackends(nativeLibraryDir)) { "No ggml CPU backend loaded from $nativeLibraryDir" }
            nativeLoad(file.absolutePath).takeIf { it != 0L }?.let { WhisperContext(it) }
        }

        /** Whether whisper knows [language], a code such as "en" or "no". */
        fun isLanguage(language: String): Boolean = isAvailable && nativeIsLanguage(language)

        @JvmStatic private external fun nativeLoadBackends(dir: String): Boolean
        @JvmStatic private external fun nativeLoad(path: String): Long
        @JvmStatic private external fun nativeFree(handle: Long)
        @JvmStatic private external fun nativeCancel(handle: Long, through: Long)
        @JvmStatic private external fun nativeIsLanguage(language: String): Boolean
        @JvmStatic private external fun nativeTranscribe(handle: Long, call: Long, samples: FloatArray, language: String, threads: Int): ByteArray?
    }
}
