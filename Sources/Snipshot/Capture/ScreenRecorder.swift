// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// Records part of a display with ScreenCaptureKit. ShareX for Windows drives FFmpeg instead; here
// the system captures on the GPU and its hardware encoders write the video.

import AVFoundation
import ScreenCaptureKit
import SnipshotCore

/// One recording, from `start` to `finish` or `cancel`.
final class ScreenRecorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    struct Setup {
        /// The area to record, in global points, within one display.
        var area: CGRect
        var gif: Bool
        var options: RecordingOptions
        var url: URL
        /// ShareX's own recording controls, left out of the picture.
        var excludedWindows: [CGWindowID]
        var microphone: Bool
    }

    private let setup: Setup
    private var stream: SCStream?
    private var sink: RecordingSink?
    private var microphoneTrack = 0
    private var soundTracks = 0
    private var configuration = SCStreamConfiguration()
    /// The area being recorded.
    private(set) var area = CGRect.zero
    private var displayID: CGDirectDisplayID = 0

    /// Called on the main thread if recording ends by itself: with nil when the user stopped it from
    /// the system's menu bar, otherwise with the reason.
    var onInterrupted: ((Error?) -> Void)?

    init(setup: Setup) {
        self.setup = setup
    }

    static var microphoneSupported: Bool {
        if #available(macOS 15, *) { return true }
        return false
    }

    private static var now: CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

    func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let index = CaptureGeometry.recordingArea(setup.area, displays: content.displays.map(\.frame))?.display else {
            throw CaptureError.noDisplay
        }
        let display = content.displays[index]
        let excluded = content.windows.filter { setup.excludedWindows.contains($0.windowID) }
        let filter = SCContentFilter(display: display, excludingWindows: excluded)
        let displayScale = CGFloat(filter.pointPixelScale)
        let options = setup.options

        // A GIF has one pixel per point, as the screen looks, which keeps its size reasonable.
        let scale = setup.gif ? 1 : displayScale
        let size = CaptureGeometry.recordingPixels(setup.area.size, scale: scale, even: !setup.gif)
        let fps = setup.gif ? min(max(options.gifFramesPerSecond, 1), 50) : min(max(options.framesPerSecond, 1), 120)

        let configuration = SCStreamConfiguration()
        self.configuration = configuration
        area = setup.area
        displayID = display.displayID
        var source = setup.area.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        // Rounding to whole pixels must not stretch the picture.
        source.size = CGSize(width: CGFloat(size.width) / scale, height: CGFloat(size.height) / scale)
        configuration.sourceRect = source
        configuration.width = size.width
        configuration.height = size.height
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        configuration.queueDepth = 8
        configuration.showsCursor = options.showCursor
        configuration.colorSpaceName = CGColorSpace.sRGB
        if setup.gif {
            configuration.pixelFormat = kCVPixelFormatType_32BGRA
        } else {
            configuration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            configuration.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        }

        let systemAudio = !setup.gif && options.systemAudio
        let microphone = !setup.gif && setup.microphone && Self.microphoneSupported
        soundTracks = (systemAudio ? 1 : 0) + (microphone ? 1 : 0)
        microphoneTrack = systemAudio ? 1 : 0
        if systemAudio {
            configuration.capturesAudio = true
            configuration.excludesCurrentProcessAudio = true
            configuration.sampleRate = 48000
            configuration.channelCount = 2
        }
        if #available(macOS 15, *), microphone {
            configuration.captureMicrophone = true
            if !options.microphoneDevice.isEmpty { configuration.microphoneCaptureDeviceID = options.microphoneDevice }
        }

        let format: RecordingSink.Format = setup.gif ? .gif(width: size.width, height: size.height)
            : .video(.init(width: size.width, height: size.height, framesPerSecond: fps,
                           codec: VideoCodec.h264.usable(width: size.width, height: size.height), bitrate: options.bitrate,
                           audioTracks: soundTracks, requireHardware: options.requireHardwareEncoder))
        let sink = try RecordingSink(url: setup.url, format: format)
        sink.onFailure = { [weak self] error in self?.interrupted(error) }
        if systemAudio { sink.gains[0] = Float(options.systemAudioGain) }
        if microphone { sink.gains[microphoneTrack] = Float(options.microphoneGain) }
        self.sink = sink

        do {
            let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sink.queue)
            if systemAudio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sink.queue) }
            if #available(macOS 15, *), microphone {
                try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: sink.queue)
            }
            try await stream.startCapture()
            self.stream = stream
        } catch {
            sink.cancel()
            self.sink = nil
            throw error
        }
    }

    func pause() {
        let time = Self.now
        sink?.queue.async { [sink] in sink?.pause(at: time) }
    }

    func resume() {
        let time = Self.now
        sink?.queue.async { [sink] in sink?.resume(at: time) }
    }

    /// Records another area of the same size from now on, after it was dragged while paused.
    func move(to new: CGRect) async throws {
        guard let stream, new.origin != area.origin else { return }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let index = CaptureGeometry.recordingArea(new, displays: content.displays.map(\.frame))?.display else {
            throw CaptureError.noDisplay
        }
        let display = content.displays[index]
        if display.displayID != displayID {
            let excluded = content.windows.filter { setup.excludedWindows.contains($0.windowID) }
            try await stream.updateContentFilter(SCContentFilter(display: display, excludingWindows: excluded))
            displayID = display.displayID
        }
        configuration.sourceRect.origin = CGPoint(x: new.minX - display.frame.minX, y: new.minY - display.frame.minY)
        try await stream.updateConfiguration(configuration)
        area = new
    }

    /// Stops recording and writes the file.
    func finish() async throws {
        guard let sink else { throw UploadError("Nothing was recorded.") }
        let end = Self.now
        try? await stream?.stopCapture()
        stream = nil
        self.sink = nil
        try await sink.finish(at: end)
        // Players usually play only the first sound track.
        if soundTracks > 1 {
            let mixed = setup.url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).mp4")
            do {
                try await VideoWriter.mixAudio(from: setup.url, to: mixed)
                _ = try FileManager.default.replaceItemAt(setup.url, withItemAt: mixed)
            } catch {
                // Both tracks stay in the file, which is still a good recording.
                try? FileManager.default.removeItem(at: mixed)
                DebugLog.write("The sound tracks were not mixed: \(error.localizedDescription)")
            }
        }
    }

    /// Stops recording and deletes what was written.
    func cancel() async {
        try? await stream?.stopCapture()
        stream = nil
        sink?.cancel()
        sink = nil
    }

    private func interrupted(_ error: Error?) {
        DispatchQueue.main.async { [weak self] in self?.onInterrupted?(error) }
    }

    // MARK: Stream

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sample.isValid, let sink else { return }
        switch type {
        case .screen:
            // Frames that report no change carry no picture.
            guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                    as? [[SCStreamFrameInfo: Any]],
                  let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
                  let buffer = sample.imageBuffer else { return }
            sink.picture(buffer, at: sample.presentationTimeStamp)
        case .audio:
            sink.sound(sample, track: 0)
        default:
            sink.sound(sample, track: microphoneTrack)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let stoppedByUser = (error as NSError).domain == SCStreamErrorDomain
            && (error as NSError).code == SCStreamError.Code.userStopped.rawValue
        interrupted(stoppedByUser ? nil : error)
    }
}
