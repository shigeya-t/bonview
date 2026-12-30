#include "tvffmpeg.h"

#include <limits.h>
#include <libavcodec/avcodec.h>
#include <libavfilter/avfilter.h>
#include <libavfilter/buffersink.h>
#include <libavfilter/buffersrc.h>
#include <libavutil/hwcontext.h>
#include <libavutil/opt.h>
#include <libavutil/pixdesc.h>
#include <libswresample/swresample.h>
#include <libswscale/swscale.h>
#include <stdio.h>
#include <string.h>

static const AVRational kTB90k = {1, 90000};
/// Largest audio frame converted, in samples per channel (about 1.4 s at 48 kHz).
static const int kMaxAudioSamples = 1 << 16;

#ifdef __APPLE__
// Redeclared weak so the NULL checks below are meaningful (the dylibs are weak-linked; a missing
// library leaves its symbols NULL instead of aborting at launch).
extern unsigned avcodec_version(void) __attribute__((weak_import));
extern unsigned avutil_version(void) __attribute__((weak_import));
extern unsigned avfilter_version(void) __attribute__((weak_import));
extern unsigned swresample_version(void) __attribute__((weak_import));
extern unsigned swscale_version(void) __attribute__((weak_import));
extern const char *av_version_info(void) __attribute__((weak_import));

const char *tv_ffmpeg_missing_libraries(void) {
    static char buf[128];
    buf[0] = 0;
    struct { const void *sym; const char *name; } libs[] = {
        {(const void *)avcodec_version, "libavcodec"},
        {(const void *)avutil_version, "libavutil"},
        {(const void *)avfilter_version, "libavfilter"},
        {(const void *)swresample_version, "libswresample"},
        {(const void *)swscale_version, "libswscale"},
    };
    for (size_t i = 0; i < sizeof(libs) / sizeof(libs[0]); i++) {
        if (libs[i].sym) continue;
        if (buf[0]) strlcat(buf, ", ", sizeof(buf));
        strlcat(buf, libs[i].name, sizeof(buf));
    }
    return buf[0] ? buf : NULL;
}

const char *tv_ffmpeg_version(void) {
    return av_version_info ? av_version_info() : NULL;
}
#else
// Android: the libraries are part of the app and linked normally.
const char *tv_ffmpeg_missing_libraries(void) { return NULL; }
const char *tv_ffmpeg_version(void) { return av_version_info(); }
#endif

struct TVDecoder {
    int streamType;
    int isVideo;
    const AVCodec *codec;
    AVCodecContext *ctx;
    AVCodecParserContext *parser;
    AVPacket *pkt;
    AVFrame *frame;
    AVFrame *filtFrame;

    // Video
    int wantHW, hwActive;
    int deinterlace; // TV_DEINTERLACE_*
    AVFilterGraph *graph;
    AVFilterContext *src, *sink;
    // Frame properties the filter graph was configured for (buffersrc rejects frames that differ).
    int gW, gH, gFmt, gSarN, gSarD, gCs, gRange;
    struct SwsContext *sws;
    int sW, sH, sFmt;
#ifdef __APPLE__
    CVPixelBufferPoolRef pool;
    int poolW, poolH;
#endif

    // Audio
    SwrContext *swr;
    int swrRate, swrFmt;
    AVChannelLayout swrLayout;
    int dualMono;
    int64_t nextAudioPts; // 90 kHz; expected PTS of the next audio frame
    float *abuf;
    int abufCap;

    // Parser input: a copy of each fed chunk followed by AV_INPUT_BUFFER_PADDING_SIZE zero bytes
    // (av_parser_parse2 and the decoders may read that far past the end).
    uint8_t *inBuf;
    int inCap;

    tv_video_callback vcb;
    void *vctx;
    tv_audio_callback acb;
    void *actx;
    char desc[96];
};

static int64_t to90k(int64_t ts, AVRational tb) {
    if (ts == AV_NOPTS_VALUE) return TV_NOPTS;
    return av_rescale_q(ts, tb, kTB90k);
}

static enum AVPixelFormat get_format(AVCodecContext *c, const enum AVPixelFormat *fmts) {
    TVDecoder *d = (TVDecoder *)c->opaque;
    const enum AVPixelFormat *p;
    if (d->hwActive) {
        for (p = fmts; *p != AV_PIX_FMT_NONE; p++)
            if (*p == AV_PIX_FMT_VIDEOTOOLBOX) return *p;
        // VideoToolbox cannot take this stream (profile / size): libavcodec decodes in software.
        d->hwActive = 0;
        snprintf(d->desc, sizeof d->desc, "%s (software)", d->codec->name);
    }
    for (p = fmts; *p != AV_PIX_FMT_NONE; p++) {
        const AVPixFmtDescriptor *desc = av_pix_fmt_desc_get(*p);
        if (desc && !(desc->flags & AV_PIX_FMT_FLAG_HWACCEL)) return *p;
    }
    return AV_PIX_FMT_NONE;
}

static int open_codec(TVDecoder *d) {
    enum AVCodecID id;
    switch (d->streamType) {
    case TV_STREAM_MPEG2_VIDEO: id = AV_CODEC_ID_MPEG2VIDEO; d->isVideo = 1; break;
    case TV_STREAM_H264:        id = AV_CODEC_ID_H264;       d->isVideo = 1; break;
    case TV_STREAM_HEVC:        id = AV_CODEC_ID_HEVC;       d->isVideo = 1; break;
    case TV_STREAM_AAC_ADTS:    id = AV_CODEC_ID_AAC;        d->isVideo = 0; break;
    case TV_STREAM_AAC_LATM:    id = AV_CODEC_ID_AAC_LATM;   d->isVideo = 0; break;
    default: return AVERROR_DECODER_NOT_FOUND;
    }
    d->codec = avcodec_find_decoder(id);
    if (!d->codec) return AVERROR_DECODER_NOT_FOUND;
    d->ctx = avcodec_alloc_context3(d->codec);
    if (!d->ctx) return AVERROR(ENOMEM);
    d->ctx->opaque = d;
    d->ctx->pkt_timebase = kTB90k;

    d->hwActive = 0;
#ifdef __APPLE__
    if (d->isVideo && d->wantHW && (id == AV_CODEC_ID_H264 || id == AV_CODEC_ID_HEVC)) {
        AVBufferRef *hw = NULL;
        if (av_hwdevice_ctx_create(&hw, AV_HWDEVICE_TYPE_VIDEOTOOLBOX, NULL, NULL, 0) == 0) {
            d->ctx->hw_device_ctx = hw; // ownership transferred
            d->hwActive = 1;
        }
    }
#endif
    if (d->isVideo) {
        d->ctx->get_format = get_format;
        if (!d->hwActive) d->ctx->thread_count = 0; // auto
    }
    int ret = avcodec_open2(d->ctx, d->codec, NULL);
    if (ret < 0) return ret;
    d->parser = av_parser_init(id);
    if (!d->parser) return AVERROR_DECODER_NOT_FOUND;
    snprintf(d->desc, sizeof d->desc, "%s (%s)", d->codec->name, d->hwActive ? "VideoToolbox" : "software");
    return 0;
}

TVDecoder *tv_decoder_create(int streamType, int useHardware, int deinterlace) {
    TVDecoder *d = (TVDecoder *)calloc(1, sizeof(TVDecoder));
    if (!d) return NULL;
    d->streamType = streamType;
    d->wantHW = useHardware;
    d->deinterlace = (deinterlace == TV_DEINTERLACE_FIELD_RATE || deinterlace == TV_DEINTERLACE_FRAME_RATE) ? deinterlace : TV_DEINTERLACE_OFF;
    d->nextAudioPts = TV_NOPTS;
    d->pkt = av_packet_alloc();
    d->frame = av_frame_alloc();
    d->filtFrame = av_frame_alloc();
    if (!d->pkt || !d->frame || !d->filtFrame || open_codec(d) < 0) {
        tv_decoder_destroy(d);
        return NULL;
    }
    return d;
}

static void free_graph(TVDecoder *d) {
    if (d->graph) avfilter_graph_free(&d->graph);
    d->src = d->sink = NULL;
    d->gW = d->gH = 0;
    d->gFmt = -1;
}

static AVRational graph_sar(const AVFrame *f) {
    AVRational sar = f->sample_aspect_ratio;
    return (sar.num <= 0 || sar.den <= 0) ? (AVRational){1, 1} : sar;
}

static int graph_matches(const TVDecoder *d, const AVFrame *f) {
    AVRational sar = graph_sar(f);
    return d->graph && d->gW == f->width && d->gH == f->height && d->gFmt == f->format &&
           d->gSarN == sar.num && d->gSarD == sar.den && d->gCs == f->colorspace && d->gRange == f->color_range;
}

void tv_decoder_destroy(TVDecoder *d) {
    if (!d) return;
    free_graph(d);
    if (d->sws) sws_freeContext(d->sws);
#ifdef __APPLE__
    if (d->pool) CVPixelBufferPoolRelease(d->pool);
#endif
    if (d->swr) swr_free(&d->swr);
    av_channel_layout_uninit(&d->swrLayout);
    if (d->parser) av_parser_close(d->parser);
    if (d->ctx) avcodec_free_context(&d->ctx);
    av_packet_free(&d->pkt);
    av_frame_free(&d->frame);
    av_frame_free(&d->filtFrame);
    free(d->abuf);
    av_free(d->inBuf);
    free(d);
}

void tv_decoder_set_video_callback(TVDecoder *d, tv_video_callback cb, void *ctx) { d->vcb = cb; d->vctx = ctx; }
void tv_decoder_set_audio_callback(TVDecoder *d, tv_audio_callback cb, void *ctx) { d->acb = cb; d->actx = ctx; }
void tv_decoder_set_dual_mono_mode(TVDecoder *d, int mode) { d->dualMono = mode; }
const char *tv_decoder_description(TVDecoder *d) { return d->desc; }

// ---------------------------------------------------------------- video

#ifdef __APPLE__
static void attach_color(CVPixelBufferRef pb, const AVFrame *f) {
    int sd = f->height <= 576;
    CFStringRef matrix = sd ? kCVImageBufferYCbCrMatrix_ITU_R_601_4 : kCVImageBufferYCbCrMatrix_ITU_R_709_2;
    if (f->colorspace == AVCOL_SPC_BT709) matrix = kCVImageBufferYCbCrMatrix_ITU_R_709_2;
    else if (f->colorspace == AVCOL_SPC_BT2020_NCL) matrix = kCVImageBufferYCbCrMatrix_ITU_R_2020;
    else if (f->colorspace == AVCOL_SPC_SMPTE170M || f->colorspace == AVCOL_SPC_BT470BG)
        matrix = kCVImageBufferYCbCrMatrix_ITU_R_601_4;
    CFStringRef primaries = sd ? kCVImageBufferColorPrimaries_SMPTE_C : kCVImageBufferColorPrimaries_ITU_R_709_2;
    switch (f->color_primaries) {
    case AVCOL_PRI_BT709:     primaries = kCVImageBufferColorPrimaries_ITU_R_709_2; break;
    case AVCOL_PRI_BT2020:    primaries = kCVImageBufferColorPrimaries_ITU_R_2020; break;
    case AVCOL_PRI_SMPTE170M:
    case AVCOL_PRI_SMPTE240M: primaries = kCVImageBufferColorPrimaries_SMPTE_C; break;
    case AVCOL_PRI_BT470BG:   primaries = kCVImageBufferColorPrimaries_EBU_3213; break;
    default: break;
    }
    // ARIB STD-B67 (HLG) is what 4K/8K broadcasting uses; PQ is listed for completeness.
    CFStringRef transfer = kCVImageBufferTransferFunction_ITU_R_709_2;
    switch (f->color_trc) {
    case AVCOL_TRC_ARIB_STD_B67: transfer = kCVImageBufferTransferFunction_ITU_R_2100_HLG; break;
    case AVCOL_TRC_SMPTE2084:    transfer = kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ; break;
    case AVCOL_TRC_BT2020_10:
    case AVCOL_TRC_BT2020_12:    transfer = kCVImageBufferTransferFunction_ITU_R_2020; break;
    default: break;
    }
    CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey, matrix, kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(pb, kCVImageBufferColorPrimariesKey, primaries, kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(pb, kCVImageBufferTransferFunctionKey, transfer, kCVAttachmentMode_ShouldPropagate);
}

static void attach_par(CVPixelBufferRef pb, AVRational sar) {
    if (sar.num <= 0 || sar.den <= 0) {
        // Pool buffers are reused: don't leave the aspect ratio of an earlier picture on this one.
        CVBufferRemoveAttachment(pb, kCVImageBufferPixelAspectRatioKey);
        return;
    }
    int h = sar.num, v = sar.den;
    CFNumberRef hn = CFNumberCreate(NULL, kCFNumberIntType, &h);
    CFNumberRef vn = CFNumberCreate(NULL, kCFNumberIntType, &v);
    const void *keys[] = {kCVImageBufferPixelAspectRatioHorizontalSpacingKey, kCVImageBufferPixelAspectRatioVerticalSpacingKey};
    const void *vals[] = {hn, vn};
    CFDictionaryRef dict = CFDictionaryCreate(NULL, keys, vals, 2, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CVBufferSetAttachment(pb, kCVImageBufferPixelAspectRatioKey, dict, kCVAttachmentMode_ShouldPropagate);
    CFRelease(dict);
    CFRelease(hn);
    CFRelease(vn);
}

static int ensure_pool(TVDecoder *d, int w, int h) {
    if (d->pool && d->poolW == w && d->poolH == h) return 0;
    if (d->pool) CVPixelBufferPoolRelease(d->pool);
    d->pool = NULL;
    int fmt = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    CFNumberRef wn = CFNumberCreate(NULL, kCFNumberIntType, &w);
    CFNumberRef hn = CFNumberCreate(NULL, kCFNumberIntType, &h);
    CFNumberRef fn = CFNumberCreate(NULL, kCFNumberIntType, &fmt);
    CFDictionaryRef ios = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    const void *keys[] = {kCVPixelBufferWidthKey, kCVPixelBufferHeightKey, kCVPixelBufferPixelFormatTypeKey, kCVPixelBufferIOSurfacePropertiesKey};
    const void *vals[] = {wn, hn, fn, ios};
    CFDictionaryRef attrs = CFDictionaryCreate(NULL, keys, vals, 4, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CVReturn r = CVPixelBufferPoolCreate(NULL, NULL, attrs, &d->pool);
    CFRelease(attrs); CFRelease(ios); CFRelease(fn); CFRelease(hn); CFRelease(wn);
    if (r != kCVReturnSuccess) { d->pool = NULL; return -1; }
    d->poolW = w;
    d->poolH = h;
    return 0;
}

static void emit_software_frame(TVDecoder *d, AVFrame *f, int64_t pts) {
    if (!d->vcb) return;
    int w = f->width, h = f->height;
    if (ensure_pool(d, w, h) < 0) return;
    if (!d->sws || d->sW != w || d->sH != h || d->sFmt != f->format) {
        if (d->sws) sws_freeContext(d->sws);
        d->sws = sws_getContext(w, h, (enum AVPixelFormat)f->format, w, h, AV_PIX_FMT_NV12, SWS_BILINEAR, NULL, NULL, NULL);
        d->sW = w; d->sH = h; d->sFmt = f->format;
        if (!d->sws) return;
    }
    CVPixelBufferRef pb = NULL;
    if (CVPixelBufferPoolCreatePixelBuffer(NULL, d->pool, &pb) != kCVReturnSuccess) return;
    CVPixelBufferLockBaseAddress(pb, 0);
    uint8_t *dst[4] = {CVPixelBufferGetBaseAddressOfPlane(pb, 0), CVPixelBufferGetBaseAddressOfPlane(pb, 1), NULL, NULL};
    int dstStride[4] = {(int)CVPixelBufferGetBytesPerRowOfPlane(pb, 0), (int)CVPixelBufferGetBytesPerRowOfPlane(pb, 1), 0, 0};
    sws_scale(d->sws, (const uint8_t *const *)f->data, f->linesize, 0, h, dst, dstStride);
    CVPixelBufferUnlockBaseAddress(pb, 0);
    attach_color(pb, f);
    attach_par(pb, f->sample_aspect_ratio);
    d->vcb(d->vctx, pb, pts, f->sample_aspect_ratio.num, f->sample_aspect_ratio.den);
    CVPixelBufferRelease(pb);
}
#else
// Android: hand over a reference to the frame (I420), converting only other formats (10-bit HEVC).
static void emit_software_frame(TVDecoder *d, AVFrame *f, int64_t pts) {
    if (!d->vcb) return;
    AVFrame *out = NULL;
    if (f->format == AV_PIX_FMT_YUV420P || f->format == AV_PIX_FMT_YUVJ420P) {
        out = av_frame_clone(f);
    } else {
        int w = f->width, h = f->height;
        if (!d->sws || d->sW != w || d->sH != h || d->sFmt != f->format) {
            if (d->sws) sws_freeContext(d->sws);
            d->sws = sws_getContext(w, h, (enum AVPixelFormat)f->format, w, h, AV_PIX_FMT_YUV420P, SWS_BILINEAR, NULL, NULL, NULL);
            d->sW = w; d->sH = h; d->sFmt = f->format;
            if (!d->sws) return;
        }
        out = av_frame_alloc();
        if (!out) return;
        out->format = AV_PIX_FMT_YUV420P;
        out->width = w;
        out->height = h;
        if (av_frame_get_buffer(out, 0) < 0 || av_frame_copy_props(out, f) < 0) { av_frame_free(&out); return; }
        sws_scale(d->sws, (const uint8_t *const *)f->data, f->linesize, 0, h, out->data, out->linesize);
    }
    if (!out) return;
    d->vcb(d->vctx, (TVFrame *)out, pts, f->sample_aspect_ratio.num, f->sample_aspect_ratio.den);
}

int tv_frame_width(const TVFrame *t) { return ((const AVFrame *)t)->width; }
int tv_frame_height(const TVFrame *t) { return ((const AVFrame *)t)->height; }
const uint8_t *tv_frame_plane(const TVFrame *t, int i) { return (i >= 0 && i < 3) ? ((const AVFrame *)t)->data[i] : NULL; }
int tv_frame_stride(const TVFrame *t, int i) { return (i >= 0 && i < 3) ? ((const AVFrame *)t)->linesize[i] : 0; }

int tv_frame_matrix(const TVFrame *t) {
    const AVFrame *f = (const AVFrame *)t;
    switch (f->colorspace) {
    case AVCOL_SPC_BT709: return TV_MATRIX_BT709;
    case AVCOL_SPC_BT2020_NCL: return TV_MATRIX_BT2020;
    case AVCOL_SPC_SMPTE170M:
    case AVCOL_SPC_BT470BG: return TV_MATRIX_BT601;
    default: return f->height <= 576 ? TV_MATRIX_BT601 : TV_MATRIX_BT709;
    }
}

int tv_frame_fields(const TVFrame *t) {
    const AVFrame *f = (const AVFrame *)t;
    if (!(f->flags & AV_FRAME_FLAG_INTERLACED)) return TV_FIELDS_PROGRESSIVE;
    return (f->flags & AV_FRAME_FLAG_TOP_FIELD_FIRST) ? TV_FIELDS_TOP_FIRST : TV_FIELDS_BOTTOM_FIRST;
}

int tv_frame_full_range(const TVFrame *t) {
    const AVFrame *f = (const AVFrame *)t;
    return f->color_range == AVCOL_RANGE_JPEG || f->format == AV_PIX_FMT_YUVJ420P;
}

void tv_frame_release(TVFrame *t) {
    AVFrame *f = (AVFrame *)t;
    av_frame_free(&f);
}
#endif

static int build_graph(TVDecoder *d, const AVFrame *f) {
    free_graph(d);
    d->graph = avfilter_graph_alloc();
    if (!d->graph) return AVERROR(ENOMEM);
    AVRational sar = graph_sar(f);
    char args[256];
    snprintf(args, sizeof args, "video_size=%dx%d:pix_fmt=%d:time_base=1/90000:pixel_aspect=%d/%d:colorspace=%d:range=%d",
             f->width, f->height, f->format, sar.num, sar.den, f->colorspace, f->color_range);
    int ret = avfilter_graph_create_filter(&d->src, avfilter_get_by_name("buffer"), "in", args, NULL, d->graph);
    if (ret < 0) goto fail;
    ret = avfilter_graph_create_filter(&d->sink, avfilter_get_by_name("buffersink"), "out", NULL, NULL, d->graph);
    if (ret < 0) goto fail;
    AVFilterInOut *outputs = avfilter_inout_alloc();
    AVFilterInOut *inputs = avfilter_inout_alloc();
    if (!outputs || !inputs) {
        avfilter_inout_free(&inputs);
        avfilter_inout_free(&outputs);
        ret = AVERROR(ENOMEM);
        goto fail;
    }
    outputs->name = av_strdup("in");
    outputs->filter_ctx = d->src;
    outputs->pad_idx = 0;
    outputs->next = NULL;
    inputs->name = av_strdup("out");
    inputs->filter_ctx = d->sink;
    inputs->pad_idx = 0;
    inputs->next = NULL;
    if (!outputs->name || !inputs->name) {
        avfilter_inout_free(&inputs);
        avfilter_inout_free(&outputs);
        ret = AVERROR(ENOMEM);
        goto fail;
    }
    const char *spec = d->deinterlace == TV_DEINTERLACE_FRAME_RATE
        ? "bwdif=mode=send_frame:parity=auto:deint=interlaced"
        : "bwdif=mode=send_field:parity=auto:deint=interlaced";
    ret = avfilter_graph_parse_ptr(d->graph, spec, &inputs, &outputs, NULL);
    avfilter_inout_free(&inputs);
    avfilter_inout_free(&outputs);
    if (ret < 0) goto fail;
    ret = avfilter_graph_config(d->graph, NULL);
    if (ret < 0) goto fail;
    d->gW = f->width;
    d->gH = f->height;
    d->gFmt = f->format;
    d->gSarN = sar.num;
    d->gSarD = sar.den;
    d->gCs = f->colorspace;
    d->gRange = f->color_range;
    return 0;
fail:
    free_graph(d);
    return ret;
}

static void handle_video(TVDecoder *d, AVFrame *f) {
#ifdef __APPLE__
    if (f->format == AV_PIX_FMT_VIDEOTOOLBOX) {
        CVPixelBufferRef pb = (CVPixelBufferRef)f->data[3];
        if (pb && d->vcb) {
            attach_par(pb, f->sample_aspect_ratio);
            d->vcb(d->vctx, pb, to90k(f->best_effort_timestamp, kTB90k), f->sample_aspect_ratio.num, f->sample_aspect_ratio.den);
        }
        return;
    }
#endif
    if (d->deinterlace == TV_DEINTERLACE_OFF) {
        emit_software_frame(d, f, to90k(f->best_effort_timestamp, kTB90k));
        return;
    }
    // A change of size, format, aspect ratio, colour space or range needs a new graph (buffersrc
    // refuses such frames, which used to stop the picture).
    if (!graph_matches(d, f) && build_graph(d, f) < 0) {
        emit_software_frame(d, f, to90k(f->best_effort_timestamp, kTB90k));
        return;
    }
    f->pts = f->best_effort_timestamp;
    if (av_buffersrc_add_frame_flags(d->src, f, AV_BUFFERSRC_FLAG_KEEP_REF) < 0) {
        // Refused for a reason not covered above: rebuild for the next frame, show this one as is.
        free_graph(d);
        emit_software_frame(d, f, to90k(f->best_effort_timestamp, kTB90k));
        return;
    }
    AVRational tb = av_buffersink_get_time_base(d->sink);
    while (av_buffersink_get_frame(d->sink, d->filtFrame) >= 0) {
        emit_software_frame(d, d->filtFrame, to90k(d->filtFrame->pts, tb));
        av_frame_unref(d->filtFrame);
    }
}

// ---------------------------------------------------------------- audio

static void handle_audio(TVDecoder *d, AVFrame *f) {
    if (!d->acb || f->nb_samples <= 0) return;
    if (!d->swr || d->swrRate != f->sample_rate || d->swrFmt != f->format ||
        av_channel_layout_compare(&d->swrLayout, &f->ch_layout) != 0) {
        if (d->swr) swr_free(&d->swr);
        AVChannelLayout stereo = AV_CHANNEL_LAYOUT_STEREO;
        if (swr_alloc_set_opts2(&d->swr, &stereo, AV_SAMPLE_FMT_FLT, f->sample_rate,
                                &f->ch_layout, (enum AVSampleFormat)f->format, f->sample_rate, 0, NULL) < 0 ||
            swr_init(d->swr) < 0) {
            if (d->swr) swr_free(&d->swr);
            return;
        }
        d->swrRate = f->sample_rate;
        d->swrFmt = f->format;
        av_channel_layout_uninit(&d->swrLayout);
        av_channel_layout_copy(&d->swrLayout, &f->ch_layout);
    }
    int cap = swr_get_out_samples(d->swr, f->nb_samples);
    // AAC frames are 1024–2048 samples (plus what the resampler holds back); anything far larger
    // is a broken or hostile stream, not worth a buffer of that size.
    if (cap <= 0 || cap > kMaxAudioSamples) return;
    if (cap * 2 > d->abufCap) {
        free(d->abuf);
        d->abufCap = cap * 2;
        d->abuf = (float *)malloc(sizeof(float) * d->abufCap);
        if (!d->abuf) { d->abufCap = 0; return; }
    }
    uint8_t *out[1] = {(uint8_t *)d->abuf};
    int n = swr_convert(d->swr, out, cap, (const uint8_t *const *)f->extended_data, f->nb_samples);
    if (n <= 0) return;
    // Dual-mono (二重音声): ISDB carries two mono programs as a 2-channel AAC stream.
    if (d->dualMono && f->ch_layout.nb_channels == 2) {
        for (int i = 0; i < n; i++) {
            float v = d->dualMono == 1 ? d->abuf[i * 2] : d->abuf[i * 2 + 1];
            d->abuf[i * 2] = d->abuf[i * 2 + 1] = v;
        }
    }
    // A PES often carries several AAC frames (ISDB-T: typically 2–4) but only the first gets a
    // PTS from the parser. Stamp the rest by continuing from the previous frame.
    int64_t pts = to90k(f->best_effort_timestamp, kTB90k);
    if (pts == TV_NOPTS) pts = d->nextAudioPts;
    if (pts != TV_NOPTS) d->nextAudioPts = pts + av_rescale(n, 90000, f->sample_rate);
    d->acb(d->actx, d->abuf, n, 2, f->sample_rate, pts);
}

// ---------------------------------------------------------------- feeding

static void decode_packet(TVDecoder *d, AVPacket *pkt) {
    int ret = avcodec_send_packet(d->ctx, pkt);
    for (;;) {
        int r = avcodec_receive_frame(d->ctx, d->frame);
        if (r < 0) break;
        if (d->isVideo) handle_video(d, d->frame);
        else handle_audio(d, d->frame);
        av_frame_unref(d->frame);
    }
    if (ret == AVERROR(EAGAIN)) {
        // Output drained above; the packet can go in now.
        if (avcodec_send_packet(d->ctx, pkt) == 0) {
            while (avcodec_receive_frame(d->ctx, d->frame) >= 0) {
                if (d->isVideo) handle_video(d, d->frame);
                else handle_audio(d, d->frame);
                av_frame_unref(d->frame);
            }
        }
    }
}

int tv_decoder_feed(TVDecoder *d, const uint8_t *data, int size, int64_t pts, int64_t dts) {
    int64_t p = pts == TV_NOPTS ? AV_NOPTS_VALUE : pts;
    int64_t q = dts == TV_NOPTS ? AV_NOPTS_VALUE : dts;
    if (!d || (!data && size > 0)) return AVERROR(EINVAL);
    if (!d->parser || size <= 0) return size < 0 ? AVERROR(EINVAL) : 0;
    if (size > INT_MAX - AV_INPUT_BUFFER_PADDING_SIZE) return AVERROR(EINVAL);
    if (d->inCap < size + AV_INPUT_BUFFER_PADDING_SIZE) {
        int cap = size + AV_INPUT_BUFFER_PADDING_SIZE;
        if (cap < INT_MAX / 2) cap *= 2;
        uint8_t *buf = av_malloc(cap);
        if (!buf) return AVERROR(ENOMEM);
        av_free(d->inBuf);
        d->inBuf = buf;
        d->inCap = cap;
    }
    memcpy(d->inBuf, data, size);
    memset(d->inBuf + size, 0, AV_INPUT_BUFFER_PADDING_SIZE);
    data = d->inBuf;
    while (size > 0) {
        uint8_t *out = NULL;
        int outSize = 0;
        int len = av_parser_parse2(d->parser, d->ctx, &out, &outSize, data, size, p, q, 0);
        if (len < 0) return len;
        data += len;
        size -= len;
        p = q = AV_NOPTS_VALUE;
        if (outSize > 0) {
            d->pkt->data = out;
            d->pkt->size = outSize;
            d->pkt->pts = d->parser->pts;
            d->pkt->dts = d->parser->dts;
            d->pkt->flags = d->parser->key_frame == 1 ? AV_PKT_FLAG_KEY : 0;
            decode_packet(d, d->pkt);
            d->pkt->data = NULL;
            d->pkt->size = 0;
        }
        if (len == 0 && outSize == 0) break;
    }
    return 0;
}

