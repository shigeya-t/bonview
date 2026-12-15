#ifndef BONVIEW_JNI_H
#define BONVIEW_JNI_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// ---- Implemented in Swift (BonViewJNI, @_cdecl). Strings are UTF-8; returned buffers are
// malloc'ed and freed by the caller with free().

int64_t bv_session_create(void);
void bv_session_destroy(int64_t session);
/// Connects (asynchronously) with a JSON server description (see Session.swift).
void bv_session_connect(int64_t session, const char *json, size_t length);
void bv_session_disconnect(int64_t session);
/// service < 0: the last one watched on that channel, or the first.
void bv_session_tune(int64_t session, int32_t space, int32_t channel, int32_t service);
void bv_session_select_service(int64_t session, int32_t service);
void bv_session_select_audio(int64_t session, int32_t index);
void bv_session_set_volume(int64_t session, float volume, bool muted);
/// The session state as JSON if its version is newer than `since_version`, else NULL.
char *bv_session_state(int64_t session, int64_t since_version, size_t *length);
/// GL thread: the GL context is new (or was lost); objects are created again on the next draw.
void bv_session_gl_reset(int64_t session);
/// GL thread: draws the picture due now into a `width` × `height` surface.
void bv_session_gl_draw(int64_t session, int32_t width, int32_t height);
/// The FFmpeg release in use (static string).
const char *bv_ffmpeg_version(void);

// ---- The renderer (C, OpenGL ES 3.0). One per GL context; GL thread only.

typedef struct BVRenderer BVRenderer;

enum {
    BV_MATRIX_BT601 = 0,
    BV_MATRIX_BT709 = 1,
    BV_MATRIX_BT2020 = 2,
};

BVRenderer *bvgl_create(void);
void bvgl_destroy(BVRenderer *r);
/// Uploads an I420 picture. `display_width` × `height` is its shape on screen.
void bvgl_upload(BVRenderer *r, const uint8_t *y, int y_stride, const uint8_t *u, int u_stride,
                 const uint8_t *v, int v_stride, int width, int height, int display_width,
                 int matrix, bool full_range);
/// Clears to black and draws the last picture uploaded, letterboxed into the surface.
void bvgl_draw(BVRenderer *r, int surface_width, int surface_height);

#endif
