// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// Writes screen frames and sound to an MP4 with the system's hardware encoders.

import AVFoundation
import CoreMedia
import VideoToolbox

public enum VideoCodec: String, Titled {
    case h264, hevc
    public var title: String { self == .h264 ? "H.264" : "HEVC (H.265)" }

    /// H.264 cannot hold pictures much beyond 4K, so larger ones are written as HEVC.
    public func usable(width: Int, height: Int) -> VideoCodec {
        self == .h264 && (max(width, height) > 4096 || width * height > 4096 * 2304) ? .hevc : self
    }
}

/// Removes paused stretches from a recording's timestamps.
public struct RecordingTimeline {
    private var pauses: [(start: CMTime, end: CMTime?)] = []

    public init() {}

    public var isPaused: Bool { pauses.last.map { $0.end == nil } ?? false }

    public mutating func pause(at time: CMTime) {
        if !isPaused { pauses.append((time, nil)) }
    }

    public mutating func resume(at time: CMTime) {
        if isPaused { pauses[pauses.count - 1].end = time }
    }

    /// The time in the finished file, or nil for a moment that was paused.
    public func adjusted(_ time: CMTime) -> CMTime? {
        var removed = CMTime.zero
        for pause in pauses {
            if time < pause.start { break }
            guard let end = pause.end, time >= end else { return nil }
            removed = removed + (end - pause.start)
        }
        return time - removed
    }

    /// Where the file ends when recording stops at `time`, even while paused.
    public func end(_ time: CMTime) -> CMTime {
        if let last = pauses.last, last.end == nil { return adjusted(last.start - CMTime(value: 1, timescale: 1_000_000)) ?? last.start }
        return adjusted(time) ?? time
    }
}

/// Not safe to call from several threads at once: the recorder calls it from one queue.
public final class VideoWriter {
    public struct Options {
        public var width: Int
        public var height: Int
        public var framesPerSecond: Int
        public var codec: VideoCodec
        /// Kilobits per second.
        public var bitrate: Int
        public var audioTracks: Int
        public var requireHardware: Bool

        public init(width: Int, height: Int, framesPerSecond: Int, codec: VideoCodec, bitrate: Int, audioTracks: Int = 0,
                    requireHardware: Bool = false) {
            self.requireHardware = requireHardware
            self.width = width
            self.height = height
            self.framesPerSecond = framesPerSecond
            self.codec = codec
            self.bitrate = bitrate
            self.audioTracks = audioTracks
        }
    }

    public let url: URL
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var audio: [AVAssetWriterInput] = []
    private let frameDuration: CMTime
    public var timeline = RecordingTimeline()
    private var started = false
    private var lastTime = CMTime.invalid
    private var latest: CVPixelBuffer?
    public private(set) var framesWritten = 0
    public private(set) var framesDropped = 0

    public init(url: URL, options: Options) throws {
        self.url = url
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let fps = min(max(options.framesPerSecond, 1), 120)
        frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))

        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: max(options.bitrate, 100) * 1000,
            AVVideoExpectedSourceFrameRateKey: fps,
            AVVideoMaxKeyFrameIntervalDurationKey: 2,
            AVVideoAllowFrameReorderingKey: false
        ]
        if options.codec == .h264 { compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
        var settings: [String: Any] = [
            AVVideoCodecKey: options.codec == .h264 ? AVVideoCodecType.h264 : AVVideoCodecType.hevc,
            AVVideoWidthKey: options.width, AVVideoHeightKey: options.height,
            AVVideoCompressionPropertiesKey: compression,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
        ]
        if options.requireHardware {
            settings[AVVideoEncoderSpecificationKey] = [
                kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder as String: true
            ]
        }
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else {
            throw UploadError("This Mac cannot encode video of that size.")
        }
        video = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        video.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        guard writer.canAdd(video) else { throw UploadError("This Mac cannot encode video of that size.") }
        writer.add(video)

        for _ in 0..<options.audioTracks {
            var layout = AudioChannelLayout()
            layout.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 192_000,
                AVChannelLayoutKey: Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)
            ])
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw UploadError("The sound could not be set up.") }
            writer.add(input)
            audio.append(input)
        }
        guard writer.startWriting() else { throw writer.error ?? UploadError("The video file could not be started.") }
    }

    public var failure: Error? { writer.status == .failed ? writer.error : nil }

    public func appendVideo(_ buffer: CVPixelBuffer, at time: CMTime) {
        // The newest picture is remembered even when it cannot be written now, so the end is right.
        guard let adjusted = timeline.adjusted(time), writer.status == .writing else { return }
        latest = buffer
        if !started {
            writer.startSession(atSourceTime: adjusted)
            started = true
        }
        guard !lastTime.isValid || adjusted > lastTime else { return }
        guard video.isReadyForMoreMediaData, adaptor.append(buffer, withPresentationTime: adjusted) else {
            framesDropped += 1
            return
        }
        lastTime = adjusted
        framesWritten += 1
    }

    public func appendAudio(_ sample: CMSampleBuffer, track: Int) {
        let time = CMSampleBufferGetPresentationTimeStamp(sample)
        // Sound starts with the picture.
        guard started, writer.status == .writing, audio.indices.contains(track), audio[track].isReadyForMoreMediaData,
              let adjusted = timeline.adjusted(time) else { return }
        if adjusted == time {
            audio[track].append(sample)
            return
        }
        var timing = CMSampleTimingInfo(duration: CMSampleBufferGetDuration(sample), presentationTimeStamp: adjusted,
                                        decodeTimeStamp: .invalid)
        var count: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        // Sound buffers carry one timing entry giving the length of a single sample.
        if count == 1 {
            CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: 1, arrayToFill: &timing, entriesNeededOut: &count)
            timing.presentationTimeStamp = adjusted
        }
        var copy: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample, sampleTimingEntryCount: 1,
                                              sampleTimingArray: &timing, sampleBufferOut: &copy)
        if let copy { audio[track].append(copy) }
    }

    /// Closes the file with the last picture lasting until `time`.
    public func finish(at time: CMTime) async throws {
        if !started {
            writer.cancelWriting()
            throw UploadError("Nothing was recorded.")
        }
        let end = timeline.end(time)
        // The screen sends frames only when it changes, so a still ending needs one more.
        if let latest, end - frameDuration > lastTime {
            for _ in 0..<100 where !video.isReadyForMoreMediaData { try? await Task.sleep(for: .milliseconds(10)) }
            if video.isReadyForMoreMediaData, adaptor.append(latest, withPresentationTime: end - frameDuration) {
                lastTime = end - frameDuration
                framesWritten += 1
            }
        }
        latest = nil
        video.markAsFinished()
        audio.forEach { $0.markAsFinished() }
        writer.endSession(atSourceTime: max(end, lastTime + CMTime(value: 1, timescale: 600)))
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? UploadError("The video could not be finished.") }
    }

    public func cancel() {
        latest = nil
        writer.cancelWriting()
        try? FileManager.default.removeItem(at: url)
    }

    /// Players usually play one sound track, so two (computer and microphone) are mixed into one.
    /// The picture is copied as it is.
    public static func mixAudio(from source: URL, to destination: URL) async throws {
        let asset = AVURLAsset(url: source)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard let videoTrack = videoTracks.first, !audioTracks.isEmpty else { throw UploadError("There is nothing to mix.") }
        let format = try await videoTrack.load(.formatDescriptions).first
        let transform = try await videoTrack.load(.preferredTransform)

        let reader = try AVAssetReader(asset: asset)
        let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: nil)
        let audioOutput = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        reader.add(videoOutput)
        reader.add(audioOutput)

        let writer = try AVAssetWriter(outputURL: destination, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
        videoInput.transform = transform
        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000
        ])
        writer.add(videoInput)
        writer.add(audioInput)
        guard reader.startReading(), writer.startWriting() else {
            throw reader.error ?? writer.error ?? UploadError("The sound could not be mixed.")
        }
        writer.startSession(atSourceTime: .zero)

        func copy(_ output: AVAssetReaderOutput, to input: AVAssetWriterInput, label: String) async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                var done = false
                input.requestMediaDataWhenReady(on: DispatchQueue(label: label)) {
                    while !done, input.isReadyForMoreMediaData {
                        if let sample = output.copyNextSampleBuffer(), input.append(sample) { continue }
                        done = true
                        input.markAsFinished()
                        continuation.resume()
                    }
                }
            }
        }
        async let pictures: Void = copy(videoOutput, to: videoInput, label: "sharex.mix.video")
        async let sound: Void = copy(audioOutput, to: audioInput, label: "sharex.mix.audio")
        _ = await (pictures, sound)
        await writer.finishWriting()
        if writer.status != .completed || reader.status == .failed {
            try? FileManager.default.removeItem(at: destination)
            throw writer.error ?? reader.error ?? UploadError("The sound could not be mixed.")
        }
    }
}
