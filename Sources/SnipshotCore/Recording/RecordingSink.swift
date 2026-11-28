// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// Takes frames and sound as the screen delivers them and writes a video or a GIF.

import AVFoundation
import CoreMedia

/// Every call except `finish` and `cancel` must come from `queue`.
public final class RecordingSink: @unchecked Sendable {
    public enum Format {
        case video(VideoWriter.Options)
        case gif(width: Int, height: Int)
    }

    public let url: URL
    public let queue = DispatchQueue(label: "sharex.recording", qos: .userInteractive)
    /// The recording volume of each sound track, where it is not 1.
    public var gains: [Int: Float] = [:]
    /// Called once, on `queue`, if the file can no longer be written.
    public var onFailure: ((Error) -> Void)?

    private let video: VideoWriter?
    private let gif: GIFEncoder?
    private var timeline = RecordingTimeline()
    /// The newest picture, kept even while paused: the screen only sends changes, so it has to be
    /// shown again after resuming.
    private var latest: CVPixelBuffer?
    private var closed = false
    private var failed = false

    /// GIF frames are compressed away from `queue`. Only the newest waiting one is kept, so a slow
    /// encoder lowers the frame rate instead of falling behind.
    private let encoder = DispatchQueue(label: "sharex.recording.gif", qos: .userInitiated)
    private let lock = NSLock()
    private var waiting: (data: Data, bytesPerRow: Int, time: Double)?
    private var encodingError: Error?

    public init(url: URL, format: Format) throws {
        self.url = url
        switch format {
        case .video(let options):
            video = try VideoWriter(url: url, options: options)
            gif = nil
        case .gif(let width, let height):
            video = nil
            gif = try GIFEncoder(url: url, width: width, height: height)
        }
    }

    public var isPaused: Bool { queue.sync { timeline.isPaused } }

    public func picture(_ buffer: CVPixelBuffer, at time: CMTime) {
        guard !closed else { return }
        latest = buffer
        write(buffer, at: time)
    }

    public func sound(_ sample: CMSampleBuffer, track: Int) {
        guard !closed, !timeline.isPaused else { return }
        video?.appendAudio(AudioGain.apply(gains[track] ?? 1, to: sample) ?? sample, track: track)
        checkFailure()
    }

    public func pause(at time: CMTime) {
        guard !closed else { return }
        timeline.pause(at: time)
        video?.timeline.pause(at: time)
    }

    public func resume(at time: CMTime) {
        guard !closed, timeline.isPaused else { return }
        timeline.resume(at: time)
        video?.timeline.resume(at: time)
        if let latest { write(latest, at: time) }
    }

    private func write(_ buffer: CVPixelBuffer, at time: CMTime) {
        if let video {
            video.appendVideo(buffer, at: time)
            checkFailure()
        } else if let gif, let adjusted = timeline.adjusted(time) {
            guard CVPixelBufferGetWidth(buffer) == gif.width, CVPixelBufferGetHeight(buffer) == gif.height,
                  CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA else { return }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
            let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
            // Copied, so that the screen gets its buffer back at once.
            let data = Data(bytes: base, count: bytesPerRow * gif.height)
            let idle = lock.withLock {
                let idle = waiting == nil
                waiting = (data, bytesPerRow, adjusted.seconds)
                return idle
            }
            if idle { encoder.async { [self] in encodeWaiting() } }
        }
    }

    private func encodeWaiting() {
        let next = lock.withLock {
            let next = waiting
            waiting = nil
            return next
        }
        guard let gif, let next else { return }
        do {
            try next.data.withUnsafeBytes { try gif.add(bgra: $0, bytesPerRow: next.bytesPerRow, time: next.time) }
        } catch {
            lock.withLock { encodingError = error }
            queue.async { [self] in report(error) }
        }
    }

    private func checkFailure() {
        if let error = video?.failure { report(error) }
    }

    private func report(_ error: Error) {
        guard !failed, !closed else { return }
        failed = true
        onFailure?(error)
    }

    /// Stops taking input and returns where the file ends.
    private func close(at time: CMTime) -> CMTime {
        queue.sync {
            closed = true
            latest = nil
            return timeline.end(time)
        }
    }

    /// Writes the file out, with the last picture lasting until `time`.
    public func finish(at time: CMTime) async throws {
        let end = close(at: time)
        if let video {
            try await video.finish(at: time)
        } else if let gif {
            // Waits for the frames still being compressed.
            let result: Result<Void, Error> = await withCheckedContinuation { continuation in
                encoder.async { [self] in
                    continuation.resume(returning: Result {
                        if let error = lock.withLock({ encodingError }) { throw error }
                        try gif.finish(time: end.seconds)
                        if gif.frameCount == 0 { throw UploadError("Nothing was recorded.") }
                    })
                }
            }
            try result.get()
        }
    }

    /// Throws the recording away.
    public func cancel() {
        _ = close(at: .zero)
        video?.cancel()
        if let gif {
            encoder.sync { try? gif.finish(time: 0) }
            try? FileManager.default.removeItem(at: url)
        }
    }
}
