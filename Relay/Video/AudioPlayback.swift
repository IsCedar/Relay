import AVFoundation

final class AudioPlayback {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
    private let slots = DispatchSemaphore(value: 5)

    init() throws {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        try engine.start()
        player.play()
    }

    deinit {
        player.stop()
        engine.stop()
    }

    static func decode(_ data: Data, format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        guard !data.isEmpty, data.count.isMultiple(of: 4), data.count <= 65536,
              format.channelCount == 2, !format.isInterleaved,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(data.count / 4)),
              let channels = buffer.floatChannelData else { throw Bridge.Failure("音频数据无效。") }
        buffer.frameLength = buffer.frameCapacity
        data.withUnsafeBytes { bytes in
            for i in 0..<Int(buffer.frameLength) {
                channels[0][i] = Float(bytes.loadUnaligned(fromByteOffset: i * 4, as: Int16.self)) / 32768
                channels[1][i] = Float(bytes.loadUnaligned(fromByteOffset: i * 4 + 2, as: Int16.self)) / 32768
            }
        }
        return buffer
    }

    func play(_ data: Data) throws {
        let buffer = try Self.decode(data, format: format)
        // Drop late audio instead of accumulating latency after a network stall.
        guard slots.wait(timeout: .now()) == .success else { return }
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [slots] _ in
            slots.signal()
        }
    }
}
