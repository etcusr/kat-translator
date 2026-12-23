#include <jni.h>
#include "voxnexus-mt.h"
#include <cstdlib>
#include <chrono>
#include <cstring>
#include <memory>
#include <string>
#include <stdexcept>

extern "C" voxnexus_mt_context *kat_vox_load(const char *, int);
extern "C" void kat_vox_free(voxnexus_mt_context *);
extern "C" void kat_vox_cancel(voxnexus_mt_context *);
extern "C" int kat_vox_translate(voxnexus_mt_context *, const char *, const char *, const char *, char **, double *);
extern "C" int kat_vox_translate_stream(voxnexus_mt_context *, const char *, const char *, const char *,
                                         char **, double *, voxnexus_mt_progress_callback, void *);

static std::string utf8(JNIEnv *env, jbyteArray value) {
    std::string s(env->GetArrayLength(value), '\0');
    env->GetByteArrayRegion(value, 0, s.size(), reinterpret_cast<jbyte *>(s.data()));
    if (env->ExceptionCheck() || s.find('\0') != std::string::npos) throw std::invalid_argument("Invalid input");
    return s;
}

#define JNI(name) Java_org_openoffline_translator_inference_VoxNative_##name
extern "C" JNIEXPORT jlong JNICALL JNI(open)(JNIEnv *env, jobject, jbyteArray path) {
    try { return reinterpret_cast<jlong>(kat_vox_load(utf8(env, path).c_str(), 0)); }
    catch (...) { return 0; }
}
extern "C" JNIEXPORT void JNICALL JNI(close)(JNIEnv *, jobject, jlong handle) {
    if (handle) kat_vox_free(reinterpret_cast<voxnexus_mt_context *>(handle));
}
extern "C" JNIEXPORT void JNICALL JNI(cancel)(JNIEnv *, jobject, jlong handle) {
    if (handle) kat_vox_cancel(reinterpret_cast<voxnexus_mt_context *>(handle));
}
struct PrefixBridge {
    JNIEnv *env;
    jobject callback;
    jmethodID method;
    std::chrono::steady_clock::time_point last{};
    static bool receive(const char *text, void *data) {
        auto &bridge = *static_cast<PrefixBridge *>(data);
        auto *env = bridge.env;
        const auto now = std::chrono::steady_clock::now();
        if (bridge.last.time_since_epoch().count() && now-bridge.last < std::chrono::milliseconds(100)) return true;
        bridge.last = now;
        const auto size = std::strlen(text);
        auto bytes = env->NewByteArray(size);
        if (!bytes || env->ExceptionCheck()) return false;
        env->SetByteArrayRegion(bytes, 0, size, reinterpret_cast<const jbyte *>(text));
        bool keep = !env->ExceptionCheck() && env->CallBooleanMethod(bridge.callback, bridge.method, bytes);
        env->DeleteLocalRef(bytes);
        return keep && !env->ExceptionCheck();
    }
};

static jbyteArray run(JNIEnv *env, jlong handle, jbyteArray text,
        jbyteArray from, jbyteArray to, jdoubleArray metrics, PrefixBridge *preview) {
    if (!handle || env->GetArrayLength(metrics) < 2) return nullptr;
    try {
        char *raw = nullptr;
        double first = 0;
        auto ctx = reinterpret_cast<voxnexus_mt_context *>(handle);
        const auto input = utf8(env, text), source = utf8(env, from), target = utf8(env, to);
        int code = preview
            ? kat_vox_translate_stream(ctx, input.c_str(), source.c_str(), target.c_str(), &raw, &first,
                                       PrefixBridge::receive, preview)
            : kat_vox_translate(ctx, input.c_str(), source.c_str(), target.c_str(), &raw, &first);
        std::unique_ptr<char, decltype(&std::free)> output(raw, std::free);
        double data[] = {static_cast<double>(code), first};
        env->SetDoubleArrayRegion(metrics, 0, 2, data);
        if (!raw || code != 0 || env->ExceptionCheck()) return nullptr;
        const auto size = std::strlen(raw);
        jbyteArray bytes = env->NewByteArray(size);
        if (bytes) env->SetByteArrayRegion(bytes, 0, size, reinterpret_cast<jbyte *>(raw));
        return bytes;
    } catch (...) { return nullptr; }
}

extern "C" JNIEXPORT jbyteArray JNICALL JNI(run)(JNIEnv *env, jobject, jlong handle, jbyteArray text,
        jbyteArray from, jbyteArray to, jdoubleArray metrics) {
    return run(env, handle, text, from, to, metrics, nullptr);
}
extern "C" JNIEXPORT jbyteArray JNICALL JNI(runStream)(JNIEnv *env, jobject, jlong handle, jbyteArray text,
        jbyteArray from, jbyteArray to, jdoubleArray metrics, jobject callback) {
    if (!callback) return nullptr;
    auto cls = env->GetObjectClass(callback);
    if (!cls) return nullptr;
    auto method = env->GetMethodID(cls, "onPrefix", "([B)Z");
    env->DeleteLocalRef(cls);
    if (!method || env->ExceptionCheck()) return nullptr;
    PrefixBridge preview{env, callback, method};
    return run(env, handle, text, from, to, metrics, &preview);
}
