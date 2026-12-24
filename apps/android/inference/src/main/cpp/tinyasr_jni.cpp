#include <jni.h>
#include <cstdint>
#include <cstring>
#include <memory>
#include <new>
#include <zlib.h>
#include "tinyasr.h"

#define TINY_JNI(name) JNICALL Java_org_openoffline_translator_inference_TinyNative_##name

// The Kotlin caller checks the pinned digest first. Decompress into bounded native
// memory instead of retaining a second 40 MB array on the Java heap.
extern "C" JNIEXPORT jlong TINY_JNI(load)(JNIEnv *env, jobject, jstring path, jint size, jbyteArray vad) {
    if (!path || !vad || size <= 0 || size > 48 * 1024 * 1024) return 0;
    const char *name = env->GetStringUTFChars(path, nullptr);
    if (!name) return 0;
    gzFile input = gzopen(name, "rb");
    env->ReleaseStringUTFChars(path, name);
    if (!input) return 0;
    std::unique_ptr<uint8_t[]> model(new (std::nothrow) uint8_t[size]);
    uint8_t extra;
    bool ok = model && !gzdirect(input) && gzread(input, model.get(), size) == size &&
              gzread(input, &extra, 1) == 0 && gzeof(input);
    if (gzclose(input) != Z_OK || !ok) return 0;
    jsize n = env->GetArrayLength(vad);
    jbyte *data = env->GetByteArrayElements(vad, nullptr);
    if (!data) return 0;
    char error[256]{};
    auto *m = tinyasr_load(model.get(), size, reinterpret_cast<uint8_t *>(data), n, error, sizeof(error));
    env->ReleaseByteArrayElements(vad, data, JNI_ABORT);
    if (m) tinyasr_set_threads(m, 2);
    return reinterpret_cast<jlong>(m);
}

extern "C" JNIEXPORT void TINY_JNI(release)(JNIEnv *, jobject, jlong model) {
    tinyasr_free(reinterpret_cast<tinyasr_models *>(model));
}

extern "C" JNIEXPORT jlong TINY_JNI(begin)(JNIEnv *env, jobject, jlong model, jfloatArray samples, jstring language, jint beam) {
    if (!model || !samples || !language || beam < 1) return 0;
    const char *lang = env->GetStringUTFChars(language, nullptr);
    if (!lang) return 0;
    jsize n = env->GetArrayLength(samples);
    jfloat *pcm = env->GetFloatArrayElements(samples, nullptr);
    char error[512]{};
    auto *f = pcm ? tinyasr_file_new(reinterpret_cast<tinyasr_models *>(model), lang, beam, error, sizeof(error)) : nullptr;
    if (f) {
        // This is a finished recording. Drain only after all audio has been
        // supplied; v10 incremental drain can drop speech at chunk onset.
        tinyasr_file_push(f, pcm, n);
        tinyasr_file_finish(f);
    }
    if (pcm) env->ReleaseFloatArrayElements(samples, pcm, JNI_ABORT);
    if (f) {
        const auto *actual = tinyasr_file_lang(f);
        if (!actual || std::strcmp(actual, lang) != 0) {
            tinyasr_file_free(f);
            f = nullptr;
        }
    }
    env->ReleaseStringUTFChars(language, lang);
    return reinterpret_cast<jlong>(f);
}

extern "C" JNIEXPORT jbyteArray TINY_JNI(next)(JNIEnv *env, jobject, jlong file) {
    const char *block = tinyasr_file_next(reinterpret_cast<tinyasr_file *>(file));
    if (!block) return nullptr;
    // The Rust response is UTF-8 rather than Java's modified UTF-8.
    const size_t n = std::strlen(block);
    if (n > INT32_MAX) {
        env->ThrowNew(env->FindClass("java/lang/IllegalStateException"), "ASR block too large");
        return nullptr;
    }
    jbyteArray bytes = env->NewByteArray(static_cast<jsize>(n));
    if (bytes) env->SetByteArrayRegion(bytes, 0, static_cast<jsize>(n), reinterpret_cast<const jbyte *>(block));
    return bytes;
}

extern "C" JNIEXPORT void TINY_JNI(end)(JNIEnv *, jobject, jlong file) {
    tinyasr_file_free(reinterpret_cast<tinyasr_file *>(file));
}
