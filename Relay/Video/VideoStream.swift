import Foundation
import CryptoKit

enum VideoStream {
    static let server = URL.applicationSupportDirectory.appending(path: "Relay/scrcpy-server-v4.0")
    static let digest = "84924bd564a1eb6089c872c7521f968058977f91f5ff02514a8c74aff3210f3a"

    static func install() async throws {
        let url = URL(string: "https://github.com/Genymobile/scrcpy/releases/download/v4.0/scrcpy-server-v4.0")!
        let (data, _) = try await URLSession.shared.data(from: url)
        try validate(data)
        try FileManager.default.createDirectory(at: server.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: server, options: .atomic)
    }

    private static func validate(_ data: Data) throws {
        guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest else {
            throw Bridge.Failure(String(localized: "scrcpy-server 4.0 failed verification."))
        }
    }

    struct Options: Sendable {
        var audio = false
        var clipboard = false
        /// Longest video edge in pixels; 0 keeps the phone's own resolution.
        var maxSize = 1920
        var maxFps = 60
    }

    static func mirror(device: String, serial: String, options: Options,
                       receive: @Sendable (Packet) async throws -> Void) async throws {
        try validate(Data(contentsOf: server))
        let adb = Bridge()
        var target: String? = device
        if device == serial {
            // A saved USB serial may now be reachable only through a wireless transport.
            try Task.checkCancellation()
            target = (try? await adb.rediscover(serial: serial)) ?? device
        }
        var failures = 0
        var lastFailure: ContinuousClock.Instant?
        while true {
            try Task.checkCancellation()
            do {
                if target == nil {
                    try await Task.sleep(for: .seconds(min(failures, 5)))
                    target = try await adb.rediscover(serial: serial)
                }
                guard let target else { throw Bridge.Failure(String(localized: "Phone not found. Check USB or wireless debugging.")) }
                try await run(device: target, serial: serial, options: options, receive: receive)
            } catch {
                if error is CancellationError { throw error }
                try Task.checkCancellation()
                if !FileManager.default.fileExists(atPath: server.path) { throw error }
                if let lastFailure, lastFailure.duration(to: .now) > .seconds(90) { failures = 0 }
                lastFailure = .now
                failures += 1
                if failures >= 7 { throw error }
                try await receive(.reconnecting)
                target = nil
            }
        }
    }

    static func run(device: String, serial: String, options: Options = Options(),
                    receive: @Sendable (Packet) async throws -> Void) async throws {
        let adb = Bridge()
        let target = ["-s", device]
        try Task.checkCancellation()
        guard !serial.isEmpty, try await adb.run(target + ["shell", "getprop", "ro.serialno"]) == serial else {
            throw Bridge.Failure(String(localized: "Couldn't verify the phone. Reconnect it and try again."))
        }
        try validate(Data(contentsOf: server))
        let id = String(format: "%08x", Int32.random(in: 1...Int32.max))
        let remote = "/data/local/tmp/relay-\(id).jar"
        let socket = "localabstract:scrcpy_\(id)"
        try Task.checkCancellation()
        let port = try await adb.run(target + ["forward", "tcp:0", socket])
        do {
            try Task.checkCancellation()
            _ = try await adb.run(target + ["push", server.path, remote])
            try Task.checkCancellation()
            try await stream(device: device, remote: remote, id: id, port: port, options: options, receive: receive)
        } catch {
            _ = try? await adb.run(target + ["forward", "--remove", "tcp:" + port])
            _ = try? await adb.run(target + ["shell", "rm", "-f", remote])
            throw error
        }
    }

    private static func stream(device: String, remote: String, id: String, port: String, options: Options,
                               receive: @Sendable (Packet) async throws -> Void) async throws -> Never {
        let process = try Bridge.process(["-s", device,
            "shell", "CLASSPATH=" + remote, "app_process", "/", "com.genymobile.scrcpy.Server", "4.0",
            "scid=" + id, "tunnel_forward=true", "audio=\(options.audio)", "audio_codec=raw", "control=true",
            "clipboard_autosync=\(options.clipboard)", "power_on=false", "video_codec=h264",
            "max_size=\(options.maxSize)", "max_fps=\(options.maxFps)", "send_device_meta=false"
        ])
        process.standardInput = FileHandle.nullDevice
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        guard let number = UInt16(port) else { throw Bridge.Failure(String(localized: "Invalid ADB port.")) }
        let fd = try connectSocket(port: number, video: true)
        defer { close(fd) }
        let audio = options.audio ? try connectSocket(port: number, video: false) : nil
        defer { if let audio { close(audio) } }
        let channel = try ControlChannel(socket: connectSocket(port: number, video: false), device: device)
        defer { channel.stop() }
        try await receive(.control(channel))
        async let _: Void = playAudio(audio, receive: receive)
        async let _: Void = listen(channel, receive: receive)
        guard try read(fd, count: 4) == Data("h264".utf8) else { throw Bridge.Failure(String(localized: "The phone couldn't start its H.264 encoder.")) }
        while true {
            let header = try read(fd, count: 12)
            if header[0] & 0x80 != 0 {
                try await receive(.size(header.integer(4), header.integer(8)))
            } else {
                let count = header.integer(8)
                guard (1...16_777_216).contains(count) else { throw Bridge.Failure(String(localized: "Invalid video frame length.")) }
                let bytes = try read(fd, count: count)
                try await receive(header[0] & 0x40 != 0 ? .configuration(bytes) : .frame(bytes))
            }
        }
    }

    enum Packet {
        case reconnecting
        case audioAvailable(Bool)
        case clipboard(String)
        case control(ControlChannel)
        case size(Int, Int)
        case configuration(Data)
        case frame(Data)
    }

    private static func playAudio(_ fd: Int32?, receive: @Sendable (Packet) async throws -> Void) async {
        guard let fd else { return }
        do {
            guard try read(fd, count: 4).integer(0) == 0x726177 else { throw Bridge.Failure(String(localized: "Audio is unavailable.")) }
            let playback = try AudioPlayback()
            var started = false
            while true {
                let count = try read(fd, count: 12).integer(8)
                guard (1...65536).contains(count) else { throw Bridge.Failure(String(localized: "Invalid audio length.")) }
                try playback.play(read(fd, count: count))
                if !started {
                    try await receive(.audioAvailable(true))
                    started = true
                }
            }
        } catch {
            if !Task.isCancelled { try? await receive(.audioAvailable(false)) }
        }
    }

    private static func listen(_ channel: ControlChannel, receive: @Sendable (Packet) async throws -> Void) async {
        do {
            while true {
                if let text = try clipboardMessage(from: channel.socket) {
                    try await receive(.clipboard(text))
                }
            }
        } catch {
            if !Task.isCancelled { channel.stop() }
        }
    }

    static func clipboardMessage(from fd: Int32) throws -> String? {
        switch try read(fd, count: 1)[0] {
        case 0:
            let count = try read(fd, count: 4).integer(0)
            guard count <= 262144 - 5 else { throw Bridge.Failure(String(localized: "The clipboard text is too long.")) }
            return count == 0 ? nil : String(data: try read(fd, count: count), encoding: .utf8)
        case 1:
            _ = try read(fd, count: 8)
            return nil
        default:
            throw Bridge.Failure(String(localized: "Unknown control message."))
        }
    }

    private static func connectSocket(port: UInt16, video: Bool) throws -> Int32 {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        for _ in 0..<80 {
            try Task.checkCancellation()
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { throw Bridge.Failure(String(localized: "Couldn't open the video connection.")) }
            let result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            if result == 0 && !video { return fd }
            // ADB accepts connections before the Android server starts listening.
            if result == 0, (try? read(fd, count: 1, startup: true)) == Data([0]) { return fd }
            close(fd)
            usleep(75_000)
        }
        throw Bridge.Failure(String(localized: "The phone didn't start the video service. Unlock it and try again."))
    }

    private static func read(_ fd: Int32, count: Int, startup: Bool = false) throws -> Data {
        var data = Data(count: count)
        try data.withUnsafeMutableBytes { buffer in
            var offset = 0
            while offset < count {
                try Task.checkCancellation()
                var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let ready = poll(&descriptor, 1, 200)
                if ready == 0 && !startup { continue }
                guard ready > 0 else { throw Bridge.Failure(String(localized: "The video connection timed out.")) }
                let length = recv(fd, buffer.baseAddress!.advanced(by: offset), count - offset, 0)
                guard length > 0 else { throw Bridge.Failure(String(localized: "The video connection was lost.")) }
                offset += length
            }
        }
        return data
    }
}

private extension Data {
    func integer(_ offset: Int) -> Int {
        self[offset..<(offset + 4)].reduce(0) { ($0 << 8) | Int($1) }
    }
}
