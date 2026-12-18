// The few whisper.cpp calls dictation needs: load a model, transcribe samples, free it.
#include <jni.h>
#include <android/log.h>
#include <atomic>
#include <cstdint>
#include <mutex>
#include <string>
#include "ggml-backend.h"
#include "whisper.h"

#define TAG "iTerm2Buddy"

namespace {

struct Handle {
    whisper_context *ctx;
    // Calls numbered up to this one are cancelled, including ones that haven't started yet.
    std::atomic<int64_t> cancelled_through{0};
    int64_t current_call = 0;
};

// While backends load, which one ggml chose is worth a line in the log; after that only problems are.
std::atomic<bool> loading_backends{false};

void log_callback(ggml_log_level level, const char *text, void *) {
    if (level >= GGML_LOG_LEVEL_WARN || loading_backends.load()) __android_log_print(ANDROID_LOG_INFO, TAG, "whisper: %s", text);
}

std::once_flag backends_loaded;

}  // namespace

/** Loads ggml's CPU backends from [dir], keeping the best this CPU supports. True if one loaded. */
extern "C" JNIEXPORT jboolean JNICALL
Java_com_googlecode_iterm2_companion_whisper_WhisperContext_nativeLoadBackends(JNIEnv *env, jclass, jstring dir) {
    const char *d = env->GetStringUTFChars(dir, nullptr);
    std::string path(d);
    env->ReleaseStringUTFChars(dir, d);
    std::call_once(backends_loaded, [&] {
        whisper_log_set(log_callback, nullptr);
        ggml_log_set(log_callback, nullptr);
        loading_backends.store(true);
        ggml_backend_load_all_from_path(path.c_str());
        loading_backends.store(false);
    });
    return ggml_backend_dev_count() > 0;
}

extern "C" JNIEXPORT jlong JNICALL
Java_com_googlecode_iterm2_companion_whisper_WhisperContext_nativeLoad(JNIEnv *env, jclass, jstring path) {
    const char *p = env->GetStringUTFChars(path, nullptr);
    whisper_context_params params = whisper_context_default_params();
    params.use_gpu = false;
    whisper_context *ctx = whisper_init_from_file_with_params(p, params);
    env->ReleaseStringUTFChars(path, p);
    if (!ctx) return 0;
    return reinterpret_cast<jlong>(new Handle{ctx});
}

extern "C" JNIEXPORT void JNICALL
Java_com_googlecode_iterm2_companion_whisper_WhisperContext_nativeFree(JNIEnv *, jclass, jlong handle) {
    auto *h = reinterpret_cast<Handle *>(handle);
    whisper_free(h->ctx);
    delete h;
}

/** Cancels every call numbered up to [through]; one in progress stops soon. Safe from any thread. */
extern "C" JNIEXPORT void JNICALL
Java_com_googlecode_iterm2_companion_whisper_WhisperContext_nativeCancel(JNIEnv *, jclass, jlong handle, jlong through) {
    auto &c = reinterpret_cast<Handle *>(handle)->cancelled_through;
    int64_t seen = c.load();
    while (seen < through && !c.compare_exchange_weak(seen, through)) {}
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_googlecode_iterm2_companion_whisper_WhisperContext_nativeIsLanguage(JNIEnv *env, jclass, jstring language) {
    const char *l = env->GetStringUTFChars(language, nullptr);
    int id = whisper_lang_id(l);
    env->ReleaseStringUTFChars(language, l);
    return id >= 0;
}

/**
 * The UTF-8 text of 16 kHz mono [samples], or null if call [call] was cancelled. Bytes rather than
 * a string, because whisper's tokens can split a character and JNI's strings mustn't be malformed.
 */
extern "C" JNIEXPORT jbyteArray JNICALL
Java_com_googlecode_iterm2_companion_whisper_WhisperContext_nativeTranscribe(
    JNIEnv *env, jclass, jlong handle, jlong call, jfloatArray samples, jstring language, jint threads) {
    auto *h = reinterpret_cast<Handle *>(handle);
    h->current_call = call;
    whisper_full_params params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    params.print_realtime = false;
    params.print_progress = false;
    params.print_timestamps = false;
    params.print_special = false;
    params.no_timestamps = true;
    params.translate = false;
    params.n_threads = threads;
    params.suppress_blank = true;
    const char *lang = env->GetStringUTFChars(language, nullptr);
    std::string lang_copy(lang);
    env->ReleaseStringUTFChars(language, lang);
    params.language = lang_copy.c_str();
    params.detect_language = false;
    params.abort_callback = [](void *user) {
        auto *h = static_cast<Handle *>(user);
        return h->current_call <= h->cancelled_through.load();
    };
    params.abort_callback_user_data = h;

    jsize n = env->GetArrayLength(samples);
    jfloat *data = env->GetFloatArrayElements(samples, nullptr);
    int rc = h->current_call <= h->cancelled_through.load() ? -1 : whisper_full(h->ctx, params, data, n);
    env->ReleaseFloatArrayElements(samples, data, JNI_ABORT);
    if (call <= h->cancelled_through.load()) return nullptr;
    if (rc != 0) {
        env->ThrowNew(env->FindClass("java/lang/IllegalStateException"), ("whisper_full failed: " + std::to_string(rc)).c_str());
        return nullptr;
    }

    std::string text;
    int segments = whisper_full_n_segments(h->ctx);
    for (int i = 0; i < segments; i++) text += whisper_full_get_segment_text(h->ctx, i);
    jbyteArray out = env->NewByteArray(static_cast<jsize>(text.size()));
    env->SetByteArrayRegion(out, 0, static_cast<jsize>(text.size()), reinterpret_cast<const jbyte *>(text.data()));
    return out;
}
