// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.

import AVFoundation
import Foundation
import ImageIO
import Testing
@testable import SnipshotCore

private func temporary(_ ext: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("sharex-rec-\(UUID().uuidString).\(ext)")
}

/// BGRA pixels from a function of x and y returning 0xRRGGBB.
private func pixels(_ width: Int, _ height: Int, _ color: (Int, Int) -> UInt32) -> [UInt32] {
    var result = [UInt32](repeating: 0, count: width * height)
    for y in 0..<height { for x in 0..<width { result[y * width + x] = 0xFF00_0000 | color(x, y) } }
    return result
}

private func add(_ encoder: GIFEncoder, _ frame: [UInt32], _ time: Double) throws {
    try frame.withUnsafeBytes { try encoder.add(bgra: $0, bytesPerRow: encoder.width * 4, time: time) }
}

/// The composed picture of each frame as RGB, and its delay.
private func decode(_ url: URL) -> [(pixels: [UInt32], delay: Double)] {
    let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
    return (0..<CGImageSourceGetCount(source)).map { index in
        let image = CGImageSourceCreateImageAtIndex(source, index, nil)!
        var data = [UInt32](repeating: 0, count: image.width * image.height)
        data.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                    bytesPerRow: image.width * 4, space: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as! [CFString: Any]
        let gif = properties[kCGImagePropertyGIFDictionary] as! [CFString: Any]
        return (data.map { $0 & 0xFFFFFF }, gif[kCGImagePropertyGIFUnclampedDelayTime] as! Double)
    }
}

private func worstError(_ a: [UInt32], _ b: [UInt32]) -> Int {
    zip(a, b).map { x, y in
        [16, 8, 0].map { abs(Int(x >> $0 & 255) - Int(y >> $0 & 255)) }.max()!
    }.max()!
}

@Suite struct GIFTests {
    @Test func fewColorsAreExactAndOnlyChangesAreStored() throws {
        let url = temporary("gif")
        defer { try? FileManager.default.removeItem(at: url) }
        let first = pixels(120, 80) { x, y in (x / 10 + y / 10) % 2 == 0 ? 0x102030 : 0xF0E0D0 }
        var second = first
        for y in 20..<30 { for x in 40..<60 { second[y * 120 + x] = 0xFFFF0000 } }
        var third = second
        third[79 * 120 + 119] = 0xFF00FF00
        third[0] = 0xFF0000FF
        let encoder = try GIFEncoder(url: url, width: 120, height: 80)
        try add(encoder, first, 10)
        try add(encoder, second, 10.5)
        try add(encoder, second, 10.7)
        try add(encoder, third, 11.25)
        try encoder.finish(time: 12)
        let frames = decode(url)
        #expect(frames.count == 3)
        #expect(frames[0].pixels == first.map { $0 & 0xFFFFFF })
        #expect(frames[1].pixels == second.map { $0 & 0xFFFFFF })
        #expect(frames[2].pixels == third.map { $0 & 0xFFFFFF })
        #expect(abs(frames[0].delay - 0.5) < 0.001)
        #expect(abs(frames[1].delay - 0.75) < 0.001)
        #expect(abs(frames[2].delay - 0.75) < 0.001)
    }

    @Test func manyColorsStayClose() throws {
        let url = temporary("gif")
        defer { try? FileManager.default.removeItem(at: url) }
        let gradient = pixels(256, 256) { x, y in UInt32(x) << 16 | UInt32(y) << 8 | UInt32((x + y) / 2) }
        let encoder = try GIFEncoder(url: url, width: 256, height: 256)
        try add(encoder, gradient, 0)
        try encoder.finish(time: 1)
        let frames = decode(url)
        #expect(frames.count == 1)
        let error = worstError(frames[0].pixels, gradient.map { $0 & 0xFFFFFF })
        #expect(error < 48, "worst channel error \(error)")
    }

    /// Noise fills the code table many times over, exercising code widening and resets.
    @Test func noiseSurvivesCompression() throws {
        let url = temporary("gif")
        defer { try? FileManager.default.removeItem(at: url) }
        var generator = SystemRandomNumberGenerator()
        let palette: [UInt32] = (0..<200).map { _ in UInt32.random(in: 0...0xFFFFFF, using: &generator) }
        let noise = pixels(300, 200) { _, _ in palette.randomElement()! }
        let encoder = try GIFEncoder(url: url, width: 300, height: 200)
        try add(encoder, noise, 0)
        try encoder.finish(time: 0.1)
        #expect(decode(url)[0].pixels == noise.map { $0 & 0xFFFFFF })
    }

    /// Every length around the points where codes grow wider must decode.
    @Test func everyShortLengthDecodes() throws {
        for length in Array(1...40) + Array(250...262) + Array(760...780) {
            let url = temporary("gif")
            defer { try? FileManager.default.removeItem(at: url) }
            let frame = pixels(length, 1) { x, _ in UInt32((x * 7919) % 251) * 0x010203 }
            let encoder = try GIFEncoder(url: url, width: length, height: 1)
            try add(encoder, frame, 0)
            try encoder.finish(time: 0.1)
            #expect(decode(url)[0].pixels == frame.map { $0 & 0xFFFFFF }, "length \(length)")
        }
    }

    @Test func paddedRowsAreRead() throws {
        let url = temporary("gif")
        defer { try? FileManager.default.removeItem(at: url) }
        let width = 10, height = 6, stride = 64
        var data = [UInt8](repeating: 77, count: stride * height)
        for y in 0..<height { for x in 0..<width { data.replaceSubrange(y * stride + x * 4..<y * stride + x * 4 + 4, with: [UInt8(x * 20), UInt8(y * 30), 200, 255]) } }
        let encoder = try GIFEncoder(url: url, width: width, height: height)
        try data.withUnsafeBytes { try encoder.add(bgra: $0, bytesPerRow: stride, time: 0) }
        try encoder.finish(time: 1)
        let result = decode(url)[0].pixels
        #expect(result[1 * width + 2] == 200 << 16 | 30 << 8 | 40)
    }
}

private func videoFrame(_ width: Int, _ height: Int, _ shade: UInt8) -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &buffer)
    CVPixelBufferLockBaseAddress(buffer!, [])
    memset(CVPixelBufferGetBaseAddress(buffer!)!, Int32(shade), CVPixelBufferGetBytesPerRow(buffer!) * height)
    CVPixelBufferUnlockBaseAddress(buffer!, [])
    return buffer!
}

/// A tenth of a second of a tone, as the screen sends it: 48 kHz float, one buffer per channel.
private func tone(at time: CMTime, channels: Int) -> CMSampleBuffer {
    let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: AVAudioChannelCount(channels))!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800)!
    buffer.frameLength = 4800
    for channel in 0..<channels {
        for i in 0..<4800 { buffer.floatChannelData![channel][i] = Float(sin(Double(i) * 0.06)) * 0.3 }
    }
    var description: CMAudioFormatDescription?
    CMAudioFormatDescriptionCreate(allocator: nil, asbd: format.streamDescription, layoutSize: 0, layout: nil,
                                   magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &description)
    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48000), presentationTimeStamp: time, decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?
    CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
                         formatDescription: description, sampleCount: 4800, sampleTimingEntryCount: 1,
                         sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample)
    CMSampleBufferSetDataBufferFromAudioBufferList(sample!, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
                                                   flags: 0, bufferList: buffer.audioBufferList)
    return sample!
}

private func info(_ url: URL) async throws -> (duration: Double, size: CGSize, audio: Int, audioSeconds: [Double]) {
    let asset = AVURLAsset(url: url)
    let video = try await asset.loadTracks(withMediaType: .video)
    let audio = try await asset.loadTracks(withMediaType: .audio)
    var seconds: [Double] = []
    for track in audio { seconds.append(try await track.load(.timeRange).duration.seconds) }
    return (try await asset.load(.duration).seconds, try await video[0].load(.naturalSize), audio.count, seconds)
}

@Suite(.serialized) struct VideoTests {
    @Test func timelineRemovesPauses() {
        func t(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }
        var line = RecordingTimeline()
        #expect(line.adjusted(t(5)) == t(5))
        line.pause(at: t(10))
        #expect(line.isPaused && line.adjusted(t(11)) == nil)
        #expect(line.adjusted(t(9)) == t(9))
        #expect(abs(line.end(t(30)).seconds - 10) < 0.01)
        line.resume(at: t(15))
        #expect(line.adjusted(t(12)) == nil)
        #expect(line.adjusted(t(16)) == t(11))
        line.pause(at: t(20))
        line.resume(at: t(21))
        #expect(line.adjusted(t(25)) == t(19))
    }

    @Test func largePicturesUseHEVC() {
        #expect(VideoCodec.h264.usable(width: 1920, height: 1080) == .h264)
        #expect(VideoCodec.h264.usable(width: 5120, height: 2880) == .hevc)
    }

    private func record(_ url: URL, codec: VideoCodec, audio: Int, pause: Bool) async throws -> VideoWriter {
        let writer = try VideoWriter(url: url, options: .init(width: 320, height: 240, framesPerSecond: 30, codec: codec,
                                                              bitrate: 2000, audioTracks: audio))
        // Times as the system clock would give them.
        let start = 5000.0
        func t(_ s: Double) -> CMTime { CMTime(seconds: start + s, preferredTimescale: 1_000_000) }
        for step in 0..<30 {
            let seconds = Double(step) / 10
            if pause && step == 10 { writer.timeline.pause(at: t(seconds)) }
            if pause && step == 20 { writer.timeline.resume(at: t(seconds)) }
            // The picture stops changing after two seconds.
            if step < 22 { writer.appendVideo(videoFrame(320, 240, UInt8(step * 8)), at: t(seconds)) }
            for track in 0..<audio { writer.appendAudio(tone(at: t(seconds), channels: track == 0 ? 2 : 1), track: track) }
            try await Task.sleep(for: .milliseconds(30))
        }
        try await writer.finish(at: t(3))
        return writer
    }

    @Test(arguments: [VideoCodec.h264, VideoCodec.hevc]) func writesVideoToTheEnd(_ codec: VideoCodec) async throws {
        let url = temporary("mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try await record(url, codec: codec, audio: 0, pause: false)
        let result = try await info(url)
        #expect(writer.framesWritten >= 20)
        #expect(result.size == CGSize(width: 320, height: 240))
        // Three seconds even though the last second had no new frames.
        #expect(abs(result.duration - 3) < 0.1, "duration \(result.duration)")
    }

    @Test func pausesAreCutFromPictureAndSound() async throws {
        let url = temporary("mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try await record(url, codec: .h264, audio: 1, pause: true)
        let result = try await info(url)
        #expect(result.audio == 1)
        #expect(abs(result.duration - 2) < 0.15, "duration \(result.duration)")
        #expect(abs(result.audioSeconds[0] - 2) < 0.15, "sound \(result.audioSeconds)")
    }

    @Test func twoSoundTracksAreMixedIntoOne() async throws {
        let url = temporary("mp4"), mixed = temporary("mp4")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: mixed)
        }
        _ = try await record(url, codec: .h264, audio: 2, pause: false)
        let both = try await info(url)
        #expect(both.audio == 2)
        #expect(both.audioSeconds.allSatisfy { $0 > 2.7 }, "sound \(both.audioSeconds)")
        try await VideoWriter.mixAudio(from: url, to: mixed)
        let result = try await info(mixed)
        #expect(result.audio == 1 && result.size == CGSize(width: 320, height: 240))
        #expect(abs(result.duration - both.duration) < 0.1)
    }

    @Test func nothingRecordedIsAnError() async throws {
        let url = temporary("mp4")
        let writer = try VideoWriter(url: url, options: .init(width: 64, height: 64, framesPerSecond: 30, codec: .h264, bitrate: 500))
        await #expect(throws: UploadError.self) { try await writer.finish(at: CMTime(seconds: 1, preferredTimescale: 600)) }
    }
}

private func solidFrame(_ width: Int, _ height: Int, _ color: UInt32) -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &buffer)
    CVPixelBufferLockBaseAddress(buffer!, [])
    let base = CVPixelBufferGetBaseAddress(buffer!)!
    let stride = CVPixelBufferGetBytesPerRow(buffer!)
    for y in 0..<height {
        let row = (base + y * stride).assumingMemoryBound(to: UInt32.self)
        for x in 0..<width { row[x] = 0xFF00_0000 | color }
    }
    CVPixelBufferUnlockBaseAddress(buffer!, [])
    return buffer!
}

private func at(_ seconds: Double) -> CMTime { CMTime(seconds: 900 + seconds, preferredTimescale: 1_000_000) }

@Suite(.serialized) struct RecordingSinkTests {
    /// The screen changes while paused and then stays still: the new picture must show after resuming.
    @Test func gifShowsThePictureFromThePauseAfterResuming() async throws {
        let url = temporary("gif")
        defer { try? FileManager.default.removeItem(at: url) }
        let sink = try RecordingSink(url: url, format: .gif(width: 40, height: 30))
        func step(_ body: () -> Void) async throws {
            sink.queue.sync(execute: body)
            // Time for the encoder to take the frame, as there is between real frames.
            try await Task.sleep(for: .milliseconds(40))
        }
        try await step { sink.picture(solidFrame(40, 30, 0xFF0000), at: at(0)) }
        try await step { sink.picture(solidFrame(40, 30, 0x00FF00), at: at(1)) }
        try await step { sink.pause(at: at(2)) }
        try await step { sink.picture(solidFrame(40, 30, 0x0000FF), at: at(3)) }
        #expect(sink.isPaused)
        try await step { sink.resume(at: at(10)) }
        try await sink.finish(at: at(11))
        let frames = decode(url)
        #expect(frames.map { $0.pixels[0] } == [0xFF0000, 0x00FF00, 0x0000FF])
        // One second each: the eight paused seconds are gone.
        #expect(frames.map { ($0.delay * 100).rounded() } == [100, 100, 100], "\(frames.map(\.delay))")
    }

    @Test func videoThroughTheSinkCutsThePause() async throws {
        let url = temporary("mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let sink = try RecordingSink(url: url, format: .video(.init(width: 64, height: 48, framesPerSecond: 30,
                                                                    codec: .h264, bitrate: 500)))
        sink.queue.sync {
            sink.picture(solidFrame(64, 48, 0x112233), at: at(0))
            sink.pause(at: at(1))
            sink.resume(at: at(61))
        }
        try await sink.finish(at: at(62))
        let result = try await info(url)
        #expect(abs(result.duration - 2) < 0.1, "duration \(result.duration)")
    }

    @Test func cancellingRemovesTheFile() throws {
        for ext in ["gif", "mp4"] {
            let url = temporary(ext)
            let sink = try RecordingSink(url: url, format: ext == "gif" ? .gif(width: 16, height: 16)
                : .video(.init(width: 64, height: 48, framesPerSecond: 30, codec: .h264, bitrate: 500)))
            sink.queue.sync { sink.picture(solidFrame(ext == "gif" ? 16 : 64, ext == "gif" ? 16 : 48, 0), at: at(0)) }
            sink.cancel()
            #expect(!FileManager.default.fileExists(atPath: url.path), "\(ext)")
        }
    }

    @Test func emptyRecordingsAreErrors() async throws {
        let url = temporary("gif")
        defer { try? FileManager.default.removeItem(at: url) }
        let sink = try RecordingSink(url: url, format: .gif(width: 16, height: 16))
        await #expect(throws: UploadError.self) { try await sink.finish(at: at(1)) }
    }
}

@Suite struct RecordingSetupTests {
    private let displays = [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: 1440, y: 0, width: 1920, height: 1080)]

    @Test func areaStaysOnOneDisplay() throws {
        let inside = try #require(CaptureGeometry.recordingArea(CGRect(x: 10, y: 10, width: 100, height: 50), displays: displays))
        #expect(inside.display == 0 && inside.rect == CGRect(x: 10, y: 10, width: 100, height: 50))
        let across = try #require(CaptureGeometry.recordingArea(CGRect(x: 1400, y: 100, width: 400, height: 100), displays: displays))
        #expect(across.display == 1 && across.rect == CGRect(x: 1440, y: 100, width: 360, height: 100))
        #expect(CaptureGeometry.recordingArea(CGRect(x: 0, y: 0, width: 15, height: 200), displays: displays) == nil)
        #expect(CaptureGeometry.recordingArea(CGRect(x: 9000, y: 0, width: 200, height: 200), displays: displays) == nil)
        #expect(CaptureGeometry.recordingArea(.zero, displays: []) == nil)
    }

    @Test func videoSidesAreEven() {
        let video = CaptureGeometry.recordingPixels(CGSize(width: 101.5, height: 51), scale: 2, even: true)
        #expect(video.width == 202 && video.height == 102)
        let odd = CaptureGeometry.recordingPixels(CGSize(width: 101, height: 51), scale: 1, even: true)
        #expect(odd.width == 100 && odd.height == 50)
        let gif = CaptureGeometry.recordingPixels(CGSize(width: 101, height: 51), scale: 1, even: false)
        #expect(gif.width == 101 && gif.height == 51)
    }

    @Test func recordingHotkeysAreAddedOnceToOldLists() {
        var old = HotkeysConfig()
        old.hotkeys.removeAll { $0.task.job.isRecording }
        let count = old.hotkeys.count
        old.addRecordingDefaults()
        #expect(old.hotkeys.count == count + 2)
        old.addRecordingDefaults()
        #expect(old.hotkeys.count == count + 2)
        // A combination already in use is left to its owner.
        var taken = HotkeysConfig()
        taken.hotkeys = [HotkeyEntry(keys: HotkeysConfig.recordingDefaults[0].keys, task: TaskSettings(job: .openHistory))]
        taken.addRecordingDefaults()
        #expect(taken.hotkeys.map(\.task.job) == [.openHistory, .screenRecorderGIF])
    }

    @Test func settingsSavedBeforeRecordingStillLoad() throws {
        let old = Data(#"{"hotkeys":[{"keys":{"keyCode":21,"modifiers":6144},"task":{"job":"rectangleRegion","capture":{"showCursor":false}}}]}"#.utf8)
        let hotkeys = try JSONFile.decode(old, default: HotkeysConfig())
        #expect(hotkeys.hotkeys[0].task.capture.recording == RecordingOptions())
        #expect(!hotkeys.hotkeys[0].task.capture.showCursor)
        let tasks = try JSONFile.decode(Data(#"{"capture":{"recording":{"framesPerSecond":60}}}"#.utf8), default: TaskSettings())
        #expect(tasks.capture.recording.framesPerSecond == 60 && tasks.capture.recording.bitrate == 10000)
    }

    @Test func everyRecordingJobIsListed() {
        let listed = Job.categories.flatMap(\.jobs)
        #expect(Set(listed).count == listed.count)
        #expect(Set(listed + [.none]) == Set(Job.allCases))
    }

    @Test func scanningListsVideosButNotOnesBeingWritten() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sharex-scan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HistoryStore(historyURL: folder.appendingPathComponent("history.json"), screenshotsFolder: folder)
        try Data("x".utf8).write(to: folder.appendingPathComponent("done.mp4"))
        try Data("x".utf8).write(to: folder.appendingPathComponent("busy.mp4"))
        store.unfinished = [HistoryStore.normalized(folder.path) + "/busy.mp4"]
        store.rescan()
        #expect(store.items.map(\.name) == ["done.mp4"])
        #expect(store.items.first?.type == .file)
        store.unfinished = []
        store.rescan()
        #expect(store.items.count == 2)
    }
}

@Suite struct RecordingVolumeTests {
    private func values(_ sample: CMSampleBuffer) -> [Float] {
        let format = AVAudioFormat(cmAudioFormatDescription: CMSampleBufferGetFormatDescription(sample)!)
        let count = CMSampleBufferGetNumSamples(sample)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(count), into: buffer.mutableAudioBufferList)
        return (0..<Int(format.channelCount)).flatMap { channel in
            (0..<count).map { buffer.floatChannelData![channel][$0] }
        }
    }

    @Test func volumeScalesAndClips() throws {
        let time = CMTime(value: 7, timescale: 10)
        let original = tone(at: time, channels: 2)
        let before = values(original)
        let half = try #require(AudioGain.apply(0.5, to: original))
        #expect(zip(values(half), before).allSatisfy { abs($0 - $1 * 0.5) < 0.0001 })
        #expect(CMSampleBufferGetPresentationTimeStamp(half) == time)
        #expect(CMSampleBufferGetNumSamples(half) == 4800)
        #expect(abs(CMSampleBufferGetDuration(half).seconds - 0.1) < 0.0001)
        // The original is left alone.
        #expect(values(original) == before)
        let loud = try #require(AudioGain.apply(4, to: original))
        let peak = values(loud).map(abs).max()!
        #expect(peak == 1)
        #expect(AudioGain.apply(1, to: original) === original)
        let silent = try #require(AudioGain.apply(0, to: original))
        let quiet = values(silent)
        #expect(quiet.count == 9600 && quiet.max() == 0)
    }

    @Test func recordsWithVolumeAndRequiredHardware() async throws {
        let url = temporary("mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let sink = try RecordingSink(url: url, format: .video(.init(width: 640, height: 480, framesPerSecond: 30, codec: .h264,
                                                                    bitrate: 2000, audioTracks: 1, requireHardware: true)))
        sink.gains[0] = 2
        for step in 0..<10 {
            let time = at(Double(step) / 10)
            sink.queue.sync {
                sink.picture(solidFrame(640, 480, UInt32(step * 20)), at: time)
                sink.sound(tone(at: time, channels: 2), track: 0)
            }
            try await Task.sleep(for: .milliseconds(30))
        }
        try await sink.finish(at: at(1))
        let result = try await info(url)
        #expect(result.audio == 1 && abs(result.duration - 1) < 0.15, "\(result)")
    }
}

/// The smallest areas ShareX users record, and shapes at the limits, with the default settings.
@Suite(.serialized) struct RecordingSizeTests {
    @Test(arguments: [(16, 16), (16, 900), (900, 16), (50, 34), (2880, 1800), (5120, 2880)])
    func everyAreaSizeEncodesInHardware(_ width: Int, _ height: Int) async throws {
        let url = temporary("mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let sink = try RecordingSink(url: url, format: .video(.init(
            width: width, height: height, framesPerSecond: 30,
            codec: VideoCodec.h264.usable(width: width, height: height), bitrate: 10000, requireHardware: true)))
        for step in 0..<4 {
            sink.queue.sync { sink.picture(solidFrame(width, height, UInt32(step * 60)), at: at(Double(step) / 10)) }
            try await Task.sleep(for: .milliseconds(60))
        }
        try await sink.finish(at: at(0.5))
        let result = try await info(url)
        #expect(result.size == CGSize(width: width, height: height), "\(result.size)")
        #expect(abs(result.duration - 0.5) < 0.1, "\(result.duration)")
    }
}
