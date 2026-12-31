// JNI side of the native library: registers NativeCore's methods and converts between Java
// and the Swift functions in bonview_jni.h. Strings cross as UTF-8 byte arrays, because JNI's
// "modified UTF-8" mangles characters outside the BMP (ARIB symbols such as U+1F14A).
#include <jni.h>
#include <stdlib.h>
#include "bonview_jni.h"

/// Calls `body` with the bytes of a Java byte array (not copied back).
#define WITH_BYTES(array, body)                                              \
    do {                                                                     \
        jsize n = (*env)->GetArrayLength(env, array);                        \
        jbyte *bytes = (*env)->GetByteArrayElements(env, array, NULL);       \
        if (!bytes) break;                                                   \
        body;                                                                \
        (*env)->ReleaseByteArrayElements(env, array, bytes, JNI_ABORT);      \
    } while (0)

/// A malloc'd buffer from Swift → a new Java byte array (NULL stays NULL).
static jbyteArray take_bytes(JNIEnv *env, char *data, size_t n) {
    if (!data) return NULL;
    jbyteArray out = (*env)->NewByteArray(env, (jsize)n);
    if (out) (*env)->SetByteArrayRegion(env, out, 0, (jsize)n, (const jbyte *)data);
    free(data);
    return out;
}

static jlong j_create(JNIEnv *env, jclass cls, jbyteArray storage) {
    jlong s = 0;
    WITH_BYTES(storage, s = bv_session_create((const char *)bytes, (size_t)n));
    return s;
}
static void j_destroy(JNIEnv *env, jclass cls, jlong s) { bv_session_destroy(s); }

static void j_connect(JNIEnv *env, jclass cls, jlong s, jbyteArray json) {
    WITH_BYTES(json, bv_session_connect(s, (const char *)bytes, (size_t)n));
}

static void j_disconnect(JNIEnv *env, jclass cls, jlong s) { bv_session_disconnect(s); }

static void j_play_file(JNIEnv *env, jclass cls, jlong s, jint fd, jbyteArray name) {
    // The session owns the descriptor either way: without the name it plays unnamed.
    jsize n = (*env)->GetArrayLength(env, name);
    jbyte *bytes = (*env)->GetByteArrayElements(env, name, NULL);
    bv_session_play_file(s, fd, bytes ? (const char *)bytes : "", bytes ? (size_t)n : 0);
    if (bytes) (*env)->ReleaseByteArrayElements(env, name, bytes, JNI_ABORT);
}
static void j_tune(JNIEnv *env, jclass cls, jlong s, jint space, jint ch, jint service) { bv_session_tune(s, space, ch, service); }
static void j_select_service(JNIEnv *env, jclass cls, jlong s, jint service) { bv_session_select_service(s, service); }
static void j_select_audio(JNIEnv *env, jclass cls, jlong s, jint index) { bv_session_select_audio(s, index); }
static void j_set_volume(JNIEnv *env, jclass cls, jlong s, jfloat v, jboolean muted) { bv_session_set_volume(s, v, muted); }
static void j_select_caption_language(JNIEnv *env, jclass cls, jlong s, jint index) { bv_session_select_caption_language(s, index); }
static void j_set_dual_mono(JNIEnv *env, jclass cls, jlong s, jint mode) { bv_session_set_dual_mono(s, mode); }
static void j_set_deinterlace(JNIEnv *env, jclass cls, jlong s, jint mode) { bv_session_set_deinterlace(s, mode); }
static void j_set_video_enabled(JNIEnv *env, jclass cls, jlong s, jboolean on) { bv_session_set_video_enabled(s, on); }
static void j_file_control(JNIEnv *env, jclass cls, jlong s, jint command, jdouble value) { bv_session_file_control(s, command, value); }

static jbyteArray j_captions(JNIEnv *env, jclass cls, jlong s) {
    size_t n = 0;
    char *json = bv_session_captions(s, &n);
    return take_bytes(env, json, n);
}

static jbyteArray j_logo(JNIEnv *env, jclass cls, jlong s, jint onid, jint sid) {
    size_t n = 0;
    char *png = bv_session_logo(s, onid, sid, &n);
    return take_bytes(env, png, n);
}

static jbyteArray j_state(JNIEnv *env, jclass cls, jlong s, jlong since) {
    size_t n = 0;
    char *json = bv_session_state(s, since, &n);
    return take_bytes(env, json, n);
}

static void j_start_scan(JNIEnv *env, jclass cls, jlong s, jintArray spaces) {
    jsize n = (*env)->GetArrayLength(env, spaces);
    jint *v = (*env)->GetIntArrayElements(env, spaces, NULL);
    if (!v) return;
    bv_session_start_scan(s, (const int32_t *)v, (size_t)n);
    (*env)->ReleaseIntArrayElements(env, spaces, v, JNI_ABORT);
}

static void j_cancel_scan(JNIEnv *env, jclass cls, jlong s) { bv_session_cancel_scan(s); }

static void j_set_channels(JNIEnv *env, jclass cls, jlong s, jbyteArray json) {
    WITH_BYTES(json, bv_session_set_channels(s, (const char *)bytes, (size_t)n));
}

static void j_start_epg_grab(JNIEnv *env, jclass cls, jlong s, jbyteArray json) {
    WITH_BYTES(json, bv_session_start_epg_grab(s, (const char *)bytes, (size_t)n));
}
static void j_cancel_epg_grab(JNIEnv *env, jclass cls, jlong s) { bv_session_cancel_epg_grab(s); }
static void j_clear_epg(JNIEnv *env, jclass cls, jlong s) { bv_session_clear_epg(s); }

static jbyteArray j_epg_query(JNIEnv *env, jclass cls, jlong s, jbyteArray json) {
    char *out = NULL;
    size_t len = 0;
    WITH_BYTES(json, out = bv_session_epg_query(s, (const char *)bytes, (size_t)n, &len));
    return take_bytes(env, out, len);
}

static void j_gl_reset(JNIEnv *env, jclass cls, jlong s) { bv_session_gl_reset(s); }
static void j_gl_draw(JNIEnv *env, jclass cls, jlong s, jint w, jint h) { bv_session_gl_draw(s, w, h); }

static jbyteArray j_parse_server_config(JNIEnv *env, jclass cls, jbyteArray json) {
    char *out = NULL;
    size_t len = 0;
    WITH_BYTES(json, out = bv_parse_server_config((const char *)bytes, (size_t)n, &len));
    return take_bytes(env, out, len);
}

static jbyteArray j_station_links(JNIEnv *env, jclass cls, jbyteArray name) {
    char *out = NULL;
    size_t len = 0;
    WITH_BYTES(name, out = bv_station_links((const char *)bytes, (size_t)n, &len));
    return take_bytes(env, out, len);
}

static jstring j_ffmpeg_version(JNIEnv *env, jclass cls) {
    const char *v = bv_ffmpeg_version();
    return (*env)->NewStringUTF(env, v ? v : "");
}

static const JNINativeMethod methods[] = {
    {"create", "([B)J", (void *)j_create},
    {"destroy", "(J)V", (void *)j_destroy},
    {"connect", "(J[B)V", (void *)j_connect},
    {"disconnect", "(J)V", (void *)j_disconnect},
    {"playFile", "(JI[B)V", (void *)j_play_file},
    {"tune", "(JIII)V", (void *)j_tune},
    {"selectService", "(JI)V", (void *)j_select_service},
    {"selectAudio", "(JI)V", (void *)j_select_audio},
    {"setVolume", "(JFZ)V", (void *)j_set_volume},
    {"selectCaptionLanguage", "(JI)V", (void *)j_select_caption_language},
    {"setDualMono", "(JI)V", (void *)j_set_dual_mono},
    {"setDeinterlace", "(JI)V", (void *)j_set_deinterlace},
    {"setVideoEnabled", "(JZ)V", (void *)j_set_video_enabled},
    {"fileControl", "(JID)V", (void *)j_file_control},
    {"captions", "(J)[B", (void *)j_captions},
    {"logo", "(JII)[B", (void *)j_logo},
    {"state", "(JJ)[B", (void *)j_state},
    {"startScan", "(J[I)V", (void *)j_start_scan},
    {"cancelScan", "(J)V", (void *)j_cancel_scan},
    {"setChannels", "(J[B)V", (void *)j_set_channels},
    {"startEpgGrab", "(J[B)V", (void *)j_start_epg_grab},
    {"cancelEpgGrab", "(J)V", (void *)j_cancel_epg_grab},
    {"clearEpg", "(J)V", (void *)j_clear_epg},
    {"epgQuery", "(J[B)[B", (void *)j_epg_query},
    {"glReset", "(J)V", (void *)j_gl_reset},
    {"glDraw", "(JII)V", (void *)j_gl_draw},
    {"parseServerConfig", "([B)[B", (void *)j_parse_server_config},
    {"stationLinks", "([B)[B", (void *)j_station_links},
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
