// JNI side of the native library: registers NativeCore's methods and converts between Java
// and the Swift functions in bonview_jni.h. Strings cross as UTF-8 byte arrays, because JNI's
// "modified UTF-8" mangles characters outside the BMP (ARIB symbols such as U+1F14A).
#include <jni.h>
#include <stdlib.h>
#include "bonview_jni.h"

static jlong j_create(JNIEnv *env, jclass cls) { return bv_session_create(); }
static void j_destroy(JNIEnv *env, jclass cls, jlong s) { bv_session_destroy(s); }

static void j_connect(JNIEnv *env, jclass cls, jlong s, jbyteArray json) {
    jsize n = (*env)->GetArrayLength(env, json);
    jbyte *bytes = (*env)->GetByteArrayElements(env, json, NULL);
    if (!bytes) return;
    bv_session_connect(s, (const char *)bytes, (size_t)n);
    (*env)->ReleaseByteArrayElements(env, json, bytes, JNI_ABORT);
}

static void j_disconnect(JNIEnv *env, jclass cls, jlong s) { bv_session_disconnect(s); }
static void j_tune(JNIEnv *env, jclass cls, jlong s, jint space, jint ch, jint service) { bv_session_tune(s, space, ch, service); }
static void j_select_service(JNIEnv *env, jclass cls, jlong s, jint service) { bv_session_select_service(s, service); }
static void j_select_audio(JNIEnv *env, jclass cls, jlong s, jint index) { bv_session_select_audio(s, index); }
static void j_set_volume(JNIEnv *env, jclass cls, jlong s, jfloat v, jboolean muted) { bv_session_set_volume(s, v, muted); }

static jbyteArray j_state(JNIEnv *env, jclass cls, jlong s, jlong since) {
    size_t n = 0;
    char *json = bv_session_state(s, since, &n);
    if (!json) return NULL;
    jbyteArray out = (*env)->NewByteArray(env, (jsize)n);
    if (out) (*env)->SetByteArrayRegion(env, out, 0, (jsize)n, (const jbyte *)json);
    free(json);
    return out;
}

static void j_gl_reset(JNIEnv *env, jclass cls, jlong s) { bv_session_gl_reset(s); }
static void j_gl_draw(JNIEnv *env, jclass cls, jlong s, jint w, jint h) { bv_session_gl_draw(s, w, h); }

static jstring j_ffmpeg_version(JNIEnv *env, jclass cls) {
    const char *v = bv_ffmpeg_version();
    return (*env)->NewStringUTF(env, v ? v : "");
}

static const JNINativeMethod methods[] = {
    {"create", "()J", (void *)j_create},
    {"destroy", "(J)V", (void *)j_destroy},
    {"connect", "(J[B)V", (void *)j_connect},
    {"disconnect", "(J)V", (void *)j_disconnect},
    {"tune", "(JIII)V", (void *)j_tune},
    {"selectService", "(JI)V", (void *)j_select_service},
    {"selectAudio", "(JI)V", (void *)j_select_audio},
    {"setVolume", "(JFZ)V", (void *)j_set_volume},
    {"state", "(JJ)[B", (void *)j_state},
    {"glReset", "(J)V", (void *)j_gl_reset},
    {"glDraw", "(JII)V", (void *)j_gl_draw},
    {"ffmpegVersion", "()Ljava/lang/String;", (void *)j_ffmpeg_version},
};

JNIEXPORT jint JNI_OnLoad(JavaVM *vm, void *reserved) {
    JNIEnv *env;
    if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return JNI_ERR;
    jclass cls = (*env)->FindClass(env, "io/github/shigeya_t/bonview/NativeCore");
    if (!cls) return JNI_ERR;
    if ((*env)->RegisterNatives(env, cls, methods, sizeof(methods) / sizeof(methods[0])) != JNI_OK) return JNI_ERR;
    return JNI_VERSION_1_6;
}
