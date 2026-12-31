#ifndef BONVIEW_JNI_H
#define BONVIEW_JNI_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// ---- Implemented in Swift (BonViewJNI, @_cdecl). Strings are UTF-8; returned buffers are
// malloc'ed and freed by the caller with free().

/// `storage`: the app's files directory (UTF-8), where the programme guide is saved.
int64_t bv_session_create(const char *storage, size_t length);
void bv_session_destroy(int64_t session);
/// Connects (asynchronously) with a JSON server description (see Session.swift).
void bv_session_connect(int64_t session, const char *json, size_t length);
void bv_session_disconnect(int64_t session);
/// Plays a recorded TS from `fd`, which the session owns (and closes) from now on; `name` is shown.
void bv_session_play_file(int64_t session, int32_t fd, const char *name, size_t length);
/// service < 0: the last one watched on that channel, or the first.
void bv_session_tune(int64_t session, int32_t space, int32_t channel, int32_t service);
void bv_session_select_service(int64_t session, int32_t service);
void bv_session_select_audio(int64_t session, int32_t index);
void bv_session_set_volume(int64_t session, float volume, bool muted);
void bv_session_select_caption_language(int64_t session, int32_t index);
/// 0 main + sub, 1 main, 2 sub (DualMonoMode).
void bv_session_set_dual_mono(int64_t session, int32_t mode);
/// 0 off, 1 29.97p, 2 59.94p (software-decoded interlaced video; the renderer deinterlaces).
void bv_session_set_deinterlace(int64_t session, int32_t mode);
/// Decode video or not (audio and captions continue); resuming waits for a key frame.
void bv_session_set_video_enabled(int64_t session, bool on);
/// Pause, seek … in the recorded TS that is open (FilePlayback.swift `FileCommand`).
void bv_session_file_control(int64_t session, int32_t command, double value);
/// The caption and superimpose planes shown now (JSON, malloc'd).
char *bv_session_captions(int64_t session, size_t *length);
/// PNG of a service's broadcaster logo (malloc'd), or NULL; onid < 0: any network.
char *bv_session_logo(int64_t session, int32_t onid, int32_t sid, size_t *length);
/// The session state as JSON if its version is newer than `since_version`, else NULL.
char *bv_session_state(int64_t session, int64_t since_version, size_t *length);

/// Channel scan of the given tuning spaces; progress and result in the state's `scan`.
void bv_session_start_scan(int64_t session, const int32_t *spaces, size_t count);
void bv_session_cancel_scan(int64_t session);
/// The saved scan and the channel list: {"scan": [ScannedChannel], "visible": ["space-ch-sid", ...]}.
void bv_session_set_channels(int64_t session, const char *json, size_t length);
/// Programme guide grab on a second connection; progress in the state's `grab`.
void bv_session_start_epg_grab(int64_t session, const char *json, size_t length);
void bv_session_cancel_epg_grab(int64_t session);
void bv_session_clear_epg(int64_t session);
/// Guide lookup (see Guide.swift for the request and reply); the reply is malloc'd JSON.
char *bv_session_epg_query(int64_t session, const char *json, size_t length, size_t *out_length);
/// GL thread: the GL context is new (or was lost); objects are created again on the next draw.
void bv_session_gl_reset(int64_t session);
/// GL thread: draws the picture due now into a `width` × `height` surface.
void bv_session_gl_draw(int64_t session, int32_t width, int32_t height);
/// A BonDriver_Proxy.ini / .conf or BonDriver_Tunnel ini: {text, fileName} → {kind, proxy | tunnel} or {error}
/// (JSON, malloc'd).
char *bv_parse_server_config(const char *json, size_t length, size_t *out_length);
/// A service name (UTF-8) → {homepage?, search?} (JSON, malloc'd): the broadcaster's homepage from the
/// built-in table and a web search.
char *bv_station_links(const char *name, size_t length, size_t *out_length);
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
/// Deletes the renderer's GL objects (its context must be current) and frees it.
void bvgl_destroy(BVRenderer *r);
/// Frees the renderer without GL calls: its context is gone (or not current on this thread), and
/// its objects with it.
void bvgl_forget(BVRenderer *r);
/// An I420 frame. `id` identifies it (never 0, never reused): one already uploaded is not uploaded again.
typedef struct {
    int64_t id;
    const uint8_t *plane[3];
    int stride[3];
    int width, height;
} BVFrame;

enum {
    BV_FIELD_NONE = -1, ///< the whole frame, as it is
    BV_FIELD_TOP = 0,
    BV_FIELD_BOTTOM = 1,
};

/// Makes `frame` the picture bvgl_draw draws, or one of its fields (BV_FIELD_*), completed with the
/// lines of the fields around it: `previous` and `next` are the adjacent frames (NULL when unknown),
/// `second` tells that the field is the later one of its frame. `display_width` × `frame->height` is
/// the shape on screen. Ignored when a
/// stride is shorter than its plane's rows.
void bvgl_show(BVRenderer *r, const BVFrame *frame, const BVFrame *previous, const BVFrame *next, int field,
               bool second, int display_width, int matrix, bool full_range);
/// Clears to black and draws the last picture shown, letterboxed into the surface.
void bvgl_draw(BVRenderer *r, int surface_width, int surface_height);

#endif
