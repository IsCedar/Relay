import Foundation

actor Bridge {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    nonisolated static func process(_ arguments: [String]) throws -> Process {
        let paths = ["/opt/homebrew/bin/adb", "/usr/local/bin/adb",
                     NSHomeDirectory() + "/Library/Android/sdk/platform-tools/adb"]
        guard let path = paths.first(where: FileManager.default.isExecutableFile) else {
            throw Failure("未找到 adb，请安装 Android SDK Platform-Tools。")
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = arguments
        return task
    }

    /// A nil `timeout` lets long transfers such as `push` run to completion.
    func run(_ arguments: [String], input: String? = nil, timeout seconds: Double? = 12) throws -> String {
        let task = try Self.process(arguments)
        let output = Pipe()
        task.standardOutput = output
        task.standardError = output
        let pipe = Pipe()
        task.standardInput = pipe
        try task.run()
        let timeout = DispatchWorkItem {
            if task.isRunning { task.terminate() }
        }
        if let seconds { DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: timeout) }
        defer { timeout.cancel() }
        if let input {
            try pipe.fileHandleForWriting.write(contentsOf: Data((input + "\n").utf8))
        }
        try pipe.fileHandleForWriting.close()
        let result = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        task.waitUntilExit()
        if result.contains("No route to host") {
            throw Failure("无法访问手机，请检查本地网络权限、无线调试端口和路由器隔离设置。")
        }
        guard task.terminationStatus == 0 else {
            throw Failure(result.isEmpty ? "ADB 请求超时或已中断。" : result)
        }
        return result
    }

    func rediscover(serial: String) throws -> String? {
        let devices = Device.parse(try run(["devices", "-l"]))
        if devices.contains(where: { $0.usb && $0.id == serial && $0.state == "device" }) {
            return serial
        }
        if let id = wirelessID(serial: serial, devices: devices) { return id }
        let services = try run(["mdns", "services"])
        for target in Device.services(services, serial: serial).reversed() {
            try Task.checkCancellation()
            guard let result = try? run(["connect", target]), result.contains("connected to") else { continue }
            if (try? run(["-s", target, "shell", "getprop", "ro.serialno"])) == serial { return target }
        }
        return nil
    }

    func wirelessID(serial: String, devices: [Device]) -> String? {
        for device in devices where !device.usb && device.state == "device" {
            if (try? run(["-s", device.id, "shell", "getprop", "ro.serialno"])) == serial {
                return device.id
            }
        }
        return nil
    }
}
