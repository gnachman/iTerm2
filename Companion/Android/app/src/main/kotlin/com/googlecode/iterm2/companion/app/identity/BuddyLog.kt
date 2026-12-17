package com.googlecode.iterm2.companion.app.identity

import android.util.Log
import java.io.File
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale
import java.util.concurrent.Executors
import kotlin.coroutines.resume
import kotlinx.coroutines.suspendCancellableCoroutine

/**
 * The app's diagnostic log: logcat plus a size-capped file the user can share
 * from Settings, like CompanionFileLog on iOS. Never log secrets.
 */
object BuddyLog {
    private const val TAG = "iTerm2Buddy"
    private const val MAX_BYTES = 2L * 1024 * 1024
    private const val CURRENT = "buddy.log"
    private const val PREVIOUS = "buddy.log.1"
    private const val SHARED = "buddy-shared.log"

    @Volatile
    private var file: File? = null
    private val formatter = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss.SSS", Locale.US)

    /** Logs go in [directory], which holds nothing else: it is what the app shares. */
    fun install(directory: File) {
        directory.mkdirs()
        file = File(directory, CURRENT)
    }

    /** File appends happen here, in order, so callers on the main or receive thread never wait on disk. */
    private val writer = Executors.newSingleThreadExecutor { Thread(it, "BuddyLog").apply { isDaemon = true } }

    fun log(message: String) {
        Log.i(TAG, message)
        val f = file ?: return
        val line = "${formatter.format(LocalDateTime.now())} $message\n"
        writer.execute {
            try {
                if (f.length() > MAX_BYTES) {
                    f.renameTo(File(f.parentFile, PREVIOUS))
                }
                f.appendText(line)
            } catch (_: Exception) {
                // Logging must never crash the app.
            }
        }
    }

    /**
     * A file holding the whole log, older half first, for sharing: right after a rotation the
     * current file alone is nearly empty. Runs after every line logged before the call.
     */
    suspend fun exportForSharing(): File? {
        val f = file ?: return null
        return suspendCancellableCoroutine { continuation ->
            writer.execute { continuation.resume(combine(f.parentFile ?: return@execute continuation.resume(null))) }
        }
    }

    /** Joins the previous and current log files into one, or null when there's no log yet. */
    internal fun combine(directory: File): File? {
        val parts = listOf(File(directory, PREVIOUS), File(directory, CURRENT)).filter { it.exists() }
        if (parts.isEmpty()) return null
        return try {
            File(directory, SHARED).also { out ->
                out.outputStream().use { stream -> parts.forEach { part -> part.inputStream().use { it.copyTo(stream) } } }
            }
        } catch (_: Exception) {
            null
        }
    }
}
