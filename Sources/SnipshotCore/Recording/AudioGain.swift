// Part of Snipshot, a macOS app based on ShareX. Licensed under the GNU GPL v3; see LICENSE.txt.
// ShareX's recording volume, applied to sound as it arrives.

import AVFoundation
import CoreMedia

public enum AudioGain {
    /// A copy of the sound with every sample multiplied by `gain` and kept within range. Returns
    /// the sound itself when there is nothing to change, and nil if it cannot be read.
    public static func apply(_ gain: Float, to sample: CMSampleBuffer) -> CMSampleBuffer? {
        if gain == 1 { return sample }
        guard let description = CMSampleBufferGetFormatDescription(sample) else { return nil }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        let frames = CMSampleBufferGetNumSamples(sample)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else {
            return nil
        }
        buffer.frameLength = AVAudioFrameCount(frames)
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(frames),
                                                           into: buffer.mutableAudioBufferList) == noErr else { return nil }

        for channel in UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList) {
            guard let data = channel.mData else { continue }
            let bytes = Int(channel.mDataByteSize)
            switch format.commonFormat {
            case .pcmFormatFloat32:
                let values = data.bindMemory(to: Float.self, capacity: bytes / 4)
                for i in 0..<bytes / 4 { values[i] = min(max(values[i] * gain, -1), 1) }
            case .pcmFormatInt16:
                let values = data.bindMemory(to: Int16.self, capacity: bytes / 2)
                for i in 0..<bytes / 2 { values[i] = Int16(min(max(Float(values[i]) * gain, -32768), 32767)) }
            case .pcmFormatInt32:
                let values = data.bindMemory(to: Int32.self, capacity: bytes / 4)
                for i in 0..<bytes / 4 {
                    values[i] = Int32(min(max(Double(values[i]) * Double(gain), -2147483648), 2147483647))
                }
            default:
                return nil
            }
        }

        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(format.sampleRate)),
                                        presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(sample),
                                        decodeTimeStamp: .invalid)
        var result: CMSampleBuffer?
        CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
                             formatDescription: description, sampleCount: frames, sampleTimingEntryCount: 1,
                             sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil,
                             sampleBufferOut: &result)
        guard let result, CMSampleBufferSetDataBufferFromAudioBufferList(
            result, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0,
            bufferList: buffer.audioBufferList) == noErr else { return nil }
        return result
    }
}
