#ifndef TVFFMPEG_H
#define TVFFMPEG_H

#include <stdint.h>
#ifdef __APPLE__
#include <CoreVideo/CoreVideo.h>
#endif

#ifdef __cplusplus
extern "C" {
#endif

/// MPEG-2 TS stream_type values handled by the decoder.
enum {
    TV_STREAM_MPEG2_VIDEO = 0x02,
    TV_STREAM_AAC_ADTS    = 0x0F,
    TV_STREAM_AAC_LATM    = 0x11,
    TV_STREAM_H264        = 0x1B,
    TV_STREAM_HEVC        = 0x24,
};

#define TV_NOPTS INT64_MIN

#ifdef __APPLE__
/// Called for each decoded picture. `pixelBuffer` is +0 (retain it if you keep it).
/// `pts` is in 90 kHz units (TV_NOPTS if unknown).
typedef void (*tv_video_callback)(void *ctx, CVPixelBufferRef pixelBuffer, int64_t pts,
                                  int sarNum, int sarDen);
#else
/// A decoded picture in planar 8-bit YUV 4:2:0 (I420): a reference to the decoder's frame, not a
/// copy. The receiver of the video callback owns it and must call tv_frame_release.
typedef struct TVFrame TVFrame;

/// Called for each decoded picture with a frame the callee owns. `pts` is in 90 kHz units
/// (TV_NOPTS if unknown).
typedef void (*tv_video_callback)(void *ctx, TVFrame *frame, int64_t pts, int sarNum, int sarDen);

/// Colour matrix of a frame's YUV values.
enum {
    TV_MATRIX_BT601 = 0,
    TV_MATRIX_BT709 = 1,
    TV_MATRIX_BT2020 = 2,
};

enum {
    TV_FIELDS_PROGRESSIVE = 0,
    TV_FIELDS_TOP_FIRST = 1,
    TV_FIELDS_BOTTOM_FIRST = 2,
};

int tv_frame_width(const TVFrame *frame);
int tv_frame_height(const TVFrame *frame);
/// Plane 0 = Y (width × height), 1 = U, 2 = V (each (width+1)/2 × (height+1)/2).
const uint8_t *tv_frame_plane(const TVFrame *frame, int plane);
/// Bytes per row of a plane (at least its width; may be larger).
int tv_frame_stride(const TVFrame *frame, int plane);
/// TV_MATRIX_*: from the stream, else BT.601 up to 576 lines and BT.709 above.
int tv_frame_matrix(const TVFrame *frame);
/// TV_FIELDS_*: whether the frame is interlaced, and which field comes first.
int tv_frame_fields(const TVFrame *frame);
/// 1 when the values use the full 0–255 range (JPEG), 0 for video range (16–235).
int tv_frame_full_range(const TVFrame *frame);
void tv_frame_release(TVFrame *frame);
#endif

/// Called with interleaved float32 PCM. `pts` in 90 kHz units.
typedef void (*tv_audio_callback)(void *ctx, const float *samples, int frames, int channels,
                                  int sampleRate, int64_t pts);

typedef struct TVDecoder TVDecoder;

/// On Apple platforms the FFmpeg libraries are weak-linked (on Android they come with the app).
/// Returns a comma-separated list of the ones that could not be loaded (e.g. "libavcodec, libavutil"),
/// or NULL when everything is present. Nothing else in this
/// header except tv_ffmpeg_version may be called unless this returns NULL.
const char *tv_ffmpeg_missing_libraries(void);

/// FFmpeg release of the loaded libavutil (e.g. "9.0.2"), or NULL when it is missing. Safe to call
/// without FFmpeg.
const char *tv_ffmpeg_version(void);

/// Create a decoder for the given TS stream_type. Returns NULL if unsupported.
/// Deinterlacing of interlaced (software-decoded) video with bwdif.
enum {
    TV_DEINTERLACE_OFF = 0,
    TV_DEINTERLACE_FIELD_RATE = 1, ///< one frame per field (59.94p for 1080i)
    TV_DEINTERLACE_FRAME_RATE = 2, ///< one frame per frame (29.97p): about half the filter/conversion work
};

/// Create a decoder for the given TS stream_type. Returns NULL if unsupported.
/// `useHardware`: try VideoToolbox for H.264/HEVC (Apple only). `deinterlace`: a TV_DEINTERLACE_* mode.
TVDecoder *tv_decoder_create(int streamType, int useHardware, int deinterlace);
void tv_decoder_destroy(TVDecoder *dec);

void tv_decoder_set_video_callback(TVDecoder *dec, tv_video_callback cb, void *ctx);
void tv_decoder_set_audio_callback(TVDecoder *dec, tv_audio_callback cb, void *ctx);

/// Audio: 0 = as is (downmix to stereo), 1 = left/main only, 2 = right/sub only (dual-mono).
void tv_decoder_set_dual_mono_mode(TVDecoder *dec, int mode);

/// Feed one PES payload (elementary stream bytes). Decoded output is delivered through callbacks
/// synchronously from this call. Returns 0 or a negative AVERROR.
int tv_decoder_feed(TVDecoder *dec, const uint8_t *data, int size, int64_t pts, int64_t dts);

/// Human-readable codec name, e.g. "mpeg2video (sw)" / "h264 (VideoToolbox)".
const char *tv_decoder_description(TVDecoder *dec);

#ifdef __cplusplus
}
#endif

#endif
