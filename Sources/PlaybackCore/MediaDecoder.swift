import CFFmpeg
#if canImport(Darwin)
import CoreVideo
import Foundation

/// A decoded picture: an NV12 pixel buffer on Apple platforms.
public typealias DecodedPicture = CVPixelBuffer
#else
import FoundationEssentials

/// A decoded picture on Android: a reference-counted I420 frame, or one field of it to deinterlace.
public typealias DecodedPicture = VideoPicture
#endif

/// Swift wrapper over the C decoder (libavcodec + VideoToolbox and bwdif on Apple platforms + swresample).
/// On Android the renderer deinterlaces: bwdif has no NEON code for 32-bit ARM and is too slow there.
package final class MediaDecoder {
    private let raw: OpaquePointer
    package let streamType: UInt8
    package let pid: UInt16
    #if !canImport(Darwin)
    private var fields: FieldSequencer<VideoFrame>
    #endif

    /// Decoded picture and its PTS (90 kHz, 33-bit). Called synchronously from `feed`.
    package var onVideo: ((DecodedPicture, Int64?) -> Void)?
    /// Interleaved float32 stereo PCM: samples, frames, channels, sampleRate, PTS.
    package var onAudio: ((UnsafePointer<Float>, Int, Int, Int, Int64?) -> Void)?

    package init?(streamType: UInt8, pid: UInt16, hardware: Bool, deinterlace: DeinterlaceMode) {
        // The FFmpeg dylibs are weak-linked on Apple platforms: calling into a missing one would crash.
        guard tv_ffmpeg_missing_libraries() == nil,
              let d = tv_decoder_create(Int32(streamType), hardware ? 1 : 0, Self.filter(deinterlace).cValue) else { return nil }
        #if !canImport(Darwin)
        fields = FieldSequencer(mode: deinterlace)
        #endif
        raw = d
        self.streamType = streamType
        self.pid = pid
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        #if canImport(Darwin)
        tv_decoder_set_video_callback(raw, { ctx, pb, pts, _, _ in
            guard let ctx, let pb else { return }
            let me = Unmanaged<MediaDecoder>.fromOpaque(ctx).takeUnretainedValue()
            me.onVideo?(pb, pts == Int64.min ? nil : pts)
        }, ctx)
        #else
        tv_decoder_set_video_callback(raw, { ctx, frame, pts, sarNum, sarDen in
            guard let frame else { return }
            // Owned from here: released when the VideoFrame goes away.
            let decoded = VideoFrame(owning: frame, sampleAspectRatio: (Int(sarNum), Int(sarDen)))
            guard let ctx else { return }
            let me = Unmanaged<MediaDecoder>.fromOpaque(ctx).takeUnretainedValue()
            for picture in me.fields.push(decoded, firstField: decoded.firstField, pts: pts == Int64.min ? nil : pts) {
                me.onVideo?(VideoPicture(picture), picture.pts)
            }
        }, ctx)
        #endif
        tv_decoder_set_audio_callback(raw, { ctx, samples, frames, channels, rate, pts in
            guard let ctx, let samples else { return }
            let me = Unmanaged<MediaDecoder>.fromOpaque(ctx).takeUnretainedValue()
            me.onAudio?(samples, Int(frames), Int(channels), Int(rate), pts == Int64.min ? nil : pts)
        }, ctx)
    }

    deinit { tv_decoder_destroy(raw) }

    /// The deinterlacing left to the C decoder.
    private static func filter(_ mode: DeinterlaceMode) -> DeinterlaceMode {
        #if canImport(Darwin)
        mode
        #else
        .off
        #endif
    }

    package var description: String { String(cString: tv_decoder_description(raw)) }

    package func setDualMonoMode(_ mode: DualMonoMode) { tv_decoder_set_dual_mono_mode(raw, mode.rawValue) }

    package func feed(_ data: Data, pts: Int64?, dts: Int64?) {
        data.withUnsafeBytes { buf in
            guard let base = buf.bindMemory(to: UInt8.self).baseAddress else { return }
            _ = tv_decoder_feed(raw, base, Int32(buf.count), pts ?? Int64.min, dts ?? Int64.min)
        }
    }
}
