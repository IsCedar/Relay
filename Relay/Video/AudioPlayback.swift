import AVFoundation

final class AudioPlayback {
    private let engine = AVAudioEngine()
    private let buffer = AudioBufferQueue()

    init() throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let source = AVAudioSourceNode(format: format) { [buffer] silence, _, count, output in
            let channels = UnsafeMutableAudioBufferListPointer(output)
            guard channels.count == 2, let left = channels[0].mData, let right = channels[1].mData else {
                return kAudio_ParamError
            }
            let frames = buffer.render(left: left.assumingMemoryBound(to: Float.self),
                                       right: right.assumingMemoryBound(to: Float.self), count: Int(count))
            silence.pointee = ObjCBool(frames == 0)
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        try engine.start()
    }

    deinit { engine.stop() }

    func play(_ data: Data) throws {
        try buffer.append(data)
    }
}

// The producer and the real-time render callback share only the lock-protected PCM ring.
final class AudioBufferQueue: @unchecked Sendable {
    private let lock = NSLock()
    private static let prefill = 48 * 60
    private static let capacity = 48 * 240
    private var samples = [Int16](repeating: 0, count: capacity * 2)
    private var head = 0
    private var queued = 0
    private var playing = false

    func append(_ data: Data) throws {
        guard !data.isEmpty, data.count.isMultiple(of: 4), data.count <= 65536 else {
            throw Bridge.Failure(String(localized: "Invalid audio data."))
        }
        let count = min(data.count / 4, Self.capacity)
        data.withUnsafeBytes { bytes in
            lock.lock()
            defer { lock.unlock() }
            let tail = (head + queued) % Self.capacity
            let first = min(count, Self.capacity - tail)
            samples.withUnsafeMutableBytes { storage in
                let input = bytes.baseAddress!.advanced(by: data.count - count * 4)
                let output = storage.baseAddress!
                memcpy(output.advanced(by: tail * 4), input, first * 4)
                if first < count { memcpy(output, input.advanced(by: first * 4), (count - first) * 4) }
            }
            queued += count
            // After a transport stall, retain the newest audio instead of replaying the backlog.
            if queued > Self.capacity {
                head = (head + queued - Self.capacity) % Self.capacity
                queued = Self.capacity
            }
        }
    }

    func render(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, count: Int) -> Int {
        left.update(repeating: 0, count: count)
        right.update(repeating: 0, count: count)
        // A delayed network producer must never block the audio thread.
        guard lock.try() else { return 0 }
        defer { lock.unlock() }
        guard playing || queued >= Self.prefill else { return 0 }
        let frames = min(queued, count)
        samples.withUnsafeBufferPointer { pcm in
            var index = head * 2
            for frame in 0..<frames {
                left[frame] = Float(pcm[index]) / 32768
                right[frame] = Float(pcm[index + 1]) / 32768
                index += 2
                if index == pcm.count { index = 0 }
            }
        }
        head = (head + frames) % Self.capacity
        queued -= frames
        playing = frames == count
        return frames
    }
}
