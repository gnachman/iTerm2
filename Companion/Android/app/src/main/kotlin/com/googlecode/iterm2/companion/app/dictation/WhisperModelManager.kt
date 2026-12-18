package com.googlecode.iterm2.companion.app.dictation

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import com.googlecode.iterm2.companion.app.identity.BuddyLog
import com.googlecode.iterm2.companion.whisper.WhisperContext
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.isActive
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import kotlin.coroutines.cancellation.CancellationException

/**
 * The speech model for dictation, port of WhisperModelManager: which one, whether it's on this
 * phone, and the loaded copy. Models are whisper.cpp's, downloaded once and checked against a
 * pinned hash, then run entirely on the phone.
 */
class WhisperModelManager(private val context: Context, private val scope: CoroutineScope) {
    /** A model offered in Settings. Quantized, which costs little accuracy and saves most of the size. */
    data class Model(val id: String, val sizeBytes: Long, val sha256: String, val englishOnly: Boolean) {
        val fileName get() = "ggml-$id.bin"
        val url get() = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$fileName"
    }

    sealed interface Status {
        data object Idle : Status
        data class Downloading(val fraction: Float) : Status
        data object Preparing : Status
        data object Ready : Status
        data class Failed(val message: String) : Status
    }

    private val prefs = context.getSharedPreferences("dictation", Context.MODE_PRIVATE)
    private val folder = File(context.noBackupFilesDir, "whisper")

    var status by mutableStateOf<Status>(Status.Idle)
        private set

    var isEnabled by mutableStateOf(prefs.getBoolean(ENABLED_KEY, false))
        private set

    var selected by mutableStateOf(MODELS.firstOrNull { it.id == prefs.getString(MODEL_KEY, null) } ?: DEFAULT)
        private set

    /** Bumped when a model file appears or goes, so Compose rereads [isDownloaded]. */
    private var filesVersion by mutableStateOf(0)

    /** The loaded model, once [status] is ready. */
    var whisper: WhisperContext? = null
        private set

    private var loading: Job? = null

    fun isDownloaded(model: Model = selected): Boolean {
        filesVersion
        return File(folder, model.fileName).length() == model.sizeBytes
    }

    fun updateEnabled(enabled: Boolean) {
        isEnabled = enabled
        prefs.edit { putBoolean(ENABLED_KEY, enabled) }
        if (!enabled) unload()
    }

    /** The model the mic button's first-run prompt would download: the one chosen in Settings, if dictation is on. */
    val modelToEnable: Model get() = if (isEnabled || isDownloaded()) selected else DEFAULT

    /** The mic button's first-run answer: turn dictation on, with the default model unless one was chosen. */
    fun enableWithDefaultModel() {
        select(modelToEnable)
        updateEnabled(true)
    }

    fun select(model: Model) {
        if (model == selected) return
        selected = model
        prefs.edit { putString(MODEL_KEY, model.id) }
        unload()
    }

    /** Frees the selected model's space; it downloads again when next needed. */
    fun delete(model: Model) {
        if (model == selected) unload()
        File(folder, model.fileName).delete()
        filesVersion++
    }

    /** Whether this phone can dictate at all: whisper.cpp is built for 64-bit phones only. */
    val isSupported: Boolean get() = WhisperContext.isAvailable

    /**
     * Frees the loaded model, which holds a lot of memory, until dictation is next wanted. A
     * download in progress carries on: starting it over from nothing would be worse.
     */
    fun release() {
        if (status is Status.Downloading) {
            // The download finishes, but the model stays on disk until it's wanted.
            loadAfterDownload = false
            return
        }
        unload()
    }

    /** False once [release] asks a download in progress not to load what it fetched. */
    private var loadAfterDownload = true

    private fun unload() {
        loading?.cancel()
        loading = null
        val old = whisper
        whisper = null
        status = Status.Idle
        if (old != null) scope.launch { old.release() }
    }

    /**
     * Downloads the selected model if need be and loads it. Returns once it's ready or has
     * failed; a second caller waits for the first one's work rather than starting its own.
     */
    suspend fun prepare() {
        loadAfterDownload = true
        if (status == Status.Ready && whisper != null) return
        val job = loading ?: scope.launch { load(selected) }.also { loading = it }
        job.join()
        if (loading === job) loading = null
    }

    private suspend fun load(model: Model) {
        try {
            val file = File(folder, model.fileName)
            if (file.length() != model.sizeBytes) {
                status = Status.Downloading(0f)
                download(model, file)
                filesVersion++
                if (!loadAfterDownload) {
                    status = Status.Idle
                    return
                }
            }
            status = Status.Preparing
            // Not cancellable: a load abandoned partway would leave its model in memory, unowned.
            val loaded = withContext(NonCancellable) { WhisperContext.load(file, context.applicationInfo.nativeLibraryDir) }
                ?: throw IOException("whisper.cpp couldn’t read ${model.fileName}")
            if (!currentCoroutineContext().isActive || selected != model) {
                withContext(NonCancellable) { loaded.release() }
                return
            }
            whisper = loaded
            status = Status.Ready
            BuddyLog.log("Dictation: ${model.id} ready")
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            BuddyLog.log("Dictation: preparing ${model.id} failed: $e")
            status = Status.Failed(e.message ?: e.toString())
        }
    }

    /** Fetches [model] to a temporary file and moves it into place only once its hash checks out. */
    private suspend fun download(model: Model, file: File) = withContext(Dispatchers.IO) {
        folder.mkdirs()
        // Its own file, so a cancelled download still finishing can't remove the next one's.
        val partial = File.createTempFile(model.fileName, ".partial", folder)
        val digest = MessageDigest.getInstance("SHA-256")
        val connection = URL(model.url).openConnection() as HttpURLConnection
        try {
            connection.connectTimeout = 30_000
            connection.readTimeout = 30_000
            if (connection.responseCode != 200) throw IOException("HTTP ${connection.responseCode}")
            var received = 0L
            var reported = -1
            connection.inputStream.use { input ->
                partial.outputStream().use { output ->
                    val buffer = ByteArray(1 shl 16)
                    while (true) {
                        ensureActive()
                        val n = input.read(buffer)
                        if (n < 0) break
                        output.write(buffer, 0, n)
                        digest.update(buffer, 0, n)
                        received += n
                        if (received > model.sizeBytes) throw IOException("Larger than expected")
                        val percent = (received * 100 / model.sizeBytes).toInt()
                        if (percent != reported) {
                            reported = percent
                            withContext(Dispatchers.Main) { status = Status.Downloading(percent / 100f) }
                        }
                    }
                }
            }
            val hash = digest.digest().joinToString("") { "%02x".format(it) }
            if (received != model.sizeBytes || hash != model.sha256) throw IOException("The download was damaged")
            if (!partial.renameTo(file)) throw IOException("Couldn’t save the model")
        } finally {
            connection.disconnect()
            partial.delete()
        }
    }

    companion object {
        private const val ENABLED_KEY = "enabled"
        private const val MODEL_KEY = "model"

        val MODELS = listOf(
            Model("tiny.en-q5_1", 32_166_155, "c77c5766f1cef09b6b7d47f21b546cbddd4157886b3b5d6d4f709e91e66c7c2b", englishOnly = true),
            Model("base.en-q5_1", 59_721_011, "4baf70dd0d7c4247ba2b81fafd9c01005ac77c2f9ef064e00dcf195d0e2fdd2f", englishOnly = true),
            Model("small.en-q5_1", 190_098_681, "bfdff4894dcb76bbf647d56263ea2a96645423f1669176f4844a1bf8e478ad30", englishOnly = true),
            Model("base-q5_1", 59_707_625, "422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898", englishOnly = false),
            Model("small-q5_1", 190_085_487, "ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb", englishOnly = false),
        )

        /**
         * base.en rather than iOS's small.en: on a phone's CPU, small takes long enough per pass
         * that the live text falls behind the speaker. Settings offers small for accuracy.
         */
        val DEFAULT = MODELS.first { it.id == "base.en-q5_1" }
    }
}
