#include <jni.h>
#include "voxnexus-mt.h"
#include <cstdlib>
#include <cstring>
#include <memory>
#include <string>
#include <stdexcept>

extern "C" voxnexus_mt_context *kat_vox_load(const char *, int);
extern "C" void kat_vox_free(voxnexus_mt_context *);
extern "C" void kat_vox_cancel(voxnexus_mt_context *);
extern "C" int kat_vox_translate(voxnexus_mt_context *, const char *, const char *, const char *, char **, double *);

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
extern "C" JNIEXPORT jbyteArray JNICALL JNI(run)(JNIEnv *env, jobject, jlong handle, jbyteArray text,
        jbyteArray from, jbyteArray to, jdoubleArray metrics) {
    if (!handle || env->GetArrayLength(metrics) < 2) return nullptr;
    try {
        char *raw = nullptr;
        double first = 0;
        int code = kat_vox_translate(reinterpret_cast<voxnexus_mt_context *>(handle), utf8(env, text).c_str(),
                                    utf8(env, from).c_str(), utf8(env, to).c_str(), &raw, &first);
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
