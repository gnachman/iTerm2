package com.googlecode.iterm2.companion.whisper

import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Runs whisper.cpp on the device. Needs a model and whisper.cpp's samples/jfk.wav pushed first,
 * since neither belongs in the repository:
 *   adb push ggml-tiny.en-q5_1.bin /data/local/tmp/whisper-test/model.bin
 *   adb push jfk.wav /data/local/tmp/whisper-test/jfk.wav
 */
class WhisperContextTest {
    private val folder = File("/data/local/tmp/whisper-test")
    private val libDir = InstrumentationRegistry.getInstrumentation().context.applicationInfo.nativeLibraryDir

    /** 16-bit mono PCM from a canonical 44-byte-header WAV, as floats from -1 to 1. */
    private fun samples(wav: File): FloatArray {
        val pcm = ByteBuffer.wrap(wav.readBytes(), 44, wav.length().toInt() - 44).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        return FloatArray(pcm.remaining()) { pcm.get(it) / 32768f }
    }

    private fun load(): WhisperContext? {
        val model = File(folder, "model.bin")
        assumeTrue("Push a model to $model", model.canRead())
        return runBlocking { WhisperContext.load(model, libDir) }
    }

    @Test
    fun transcribesSpeech() = runBlocking {
        val whisper = assertLoaded(load())
        val text = whisper.transcribe(samples(File(folder, "jfk.wav")), "en")
        whisper.release()
        assertNotNull(text)
        assertTrue(text, text!!.contains("ask not what your country can do for you", ignoreCase = true))
    }

    /** Deterministic: the cancel comes after the call and before its result, whenever the work happens. */
    @Test
    fun aCancelledTranscriptionReturnsNothing() = runBlocking {
        val whisper = assertLoaded(load())
        val audio = samples(File(folder, "jfk.wav"))
        val pending = async(start = CoroutineStart.UNDISPATCHED) { whisper.transcribe(audio, "en") }
        whisper.cancel()
        assertNull(pending.await())
        // A cancel covers only calls made before it.
        assertNotNull(whisper.transcribe(audio, "en"))
        whisper.release()
    }

    @Test
    fun whisperKnowsItsLanguageCodes() {
        assertTrue(WhisperContext.isLanguage("no"))
        assertTrue(!WhisperContext.isLanguage("nb"))
    }

    @Test
    fun aFileThatIsNotAModelDoesNotLoad() {
        val junk = File.createTempFile("junk", ".bin").apply { writeText("not a model") }
        assertNull(runBlocking { WhisperContext.load(junk, libDir) })
        junk.delete()
    }

    private fun assertLoaded(w: WhisperContext?): WhisperContext {
        assertNotNull("The model didn’t load", w)
        return w!!
    }
}
