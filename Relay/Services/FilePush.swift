import Foundation

enum FilePush {
    /// Overall progress of one `adb push` of several items, from the per-item progress lines adb prints.
    struct Progress {
        private var items: [(remote: String, bytes: Int64, folder: Bool)] = []
        private var total: Int64 = 0

        init(_ urls: [URL], into target: String) {
            for url in urls {
                let folder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                items.append((target + "/" + url.lastPathComponent, Self.bytes(url, folder: folder), folder))
            }
            total = items.reduce(0) { $0 + $1.bytes }
        }

        /// For a file adb prints `[ 64%] <remote file>`; for a folder the leading figure covers the
        /// whole folder: `[ 38%] <remote folder>/<file>: 64%`.
        func fraction(_ line: String) -> Double? {
            guard total > 0, let match = line.firstMatch(of: /^\[\s*(\d+)%\] (.+)$/),
                  let percent = Double(match.1) else { return nil }
            let path = String(match.2)
            guard let index = items.firstIndex(where: {
                $0.folder ? path.hasPrefix($0.remote + "/") : path == $0.remote
            }) else { return nil }
            let done = items[..<index].reduce(0) { $0 + $1.bytes }
            return min(1, (Double(done) + Double(items[index].bytes) * percent / 100) / Double(total))
        }

        private static func bytes(_ url: URL, folder: Bool) -> Int64 {
            guard folder else { return Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
            let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])
            var sum: Int64 = 0
            while let file = files?.nextObject() as? URL {
                sum += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            }
            return sum
        }
    }

    /// Pushes `sources` into the `target` folder and yields adb's output line by line.
    static func run(_ sources: [String], to target: String, device: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            DispatchQueue.global().async {
                do {
                    // adb only prints progress when its output is a terminal.
                    var primary: Int32 = 0, replica: Int32 = 0
                    guard openpty(&primary, &replica, nil, nil, nil) == 0 else {
                        throw Bridge.Failure("无法开始传输。")
                    }
                    let reader = FileHandle(fileDescriptor: primary, closeOnDealloc: true)
                    let writer = FileHandle(fileDescriptor: replica, closeOnDealloc: true)
                    let task = try Bridge.process(["-s", device, "push"] + sources + [target + "/"])
                    task.environment = ProcessInfo.processInfo.environment.merging(["TERM": "xterm"]) { $1 }
                    task.standardInput = FileHandle.nullDevice
                    task.standardOutput = writer
                    task.standardError = writer
                    continuation.onTermination = { _ in if task.isRunning { task.terminate() } }
                    try task.run()
                    try writer.close()
                    var pending = ""
                    var last = ""
                    var buffer = [UInt8](repeating: 0, count: 4096)
                    // Unlike FileHandle.read(upToCount:), read(2) returns each progress line as it
                    // arrives. It fails with EIO once adb exits and closes its end of the terminal.
                    while case let count = read(reader.fileDescriptor, &buffer, buffer.count), count > 0 {
                        pending += String(decoding: buffer[..<count], as: UTF8.self)
                        var lines = pending.components(separatedBy: CharacterSet(charactersIn: "\r\n"))
                        pending = lines.removeLast()
                        for line in lines {
                            let text = line.replacingOccurrences(of: "\u{1B}[K", with: "")
                                .trimmingCharacters(in: .whitespaces)
                            guard !text.isEmpty else { continue }
                            last = text
                            continuation.yield(text)
                        }
                    }
                    task.waitUntilExit()
                    guard task.terminationStatus == 0 else {
                        throw Bridge.Failure(last.isEmpty ? "传输已中断。" : last)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    /// Opens a pushed file with its viewer, or a folder in the system file browser. Android shows its
    /// app chooser when no default handler is set.
    static func open(_ remote: String, folder: Bool, device: String) async throws {
        let bridge = Bridge()
        // MediaStore records shared storage under /storage/emulated/0 rather than the /sdcard link.
        let indexed = remote.replacingOccurrences(of: "/sdcard/", with: "/storage/emulated/0/")
        if !folder {
            let query = "content query --uri content://media/external/file --projection _id:mime_type --where "
                + quoted("_data='" + indexed.replacingOccurrences(of: "'", with: "''") + "'")
            let row = try await bridge.run(["-s", device, "shell", query])
            if let match = row.firstMatch(of: /_id=(\d+), mime_type=(\S+)/) {
                var arguments = ["-s", device, "shell", "am", "start", "-a", "android.intent.action.VIEW",
                                 "-d", "content://media/external/file/\(match.1)", "--grant-read-uri-permission"]
                if match.2 != "NULL" { arguments += ["-t", String(match.2)] }
                _ = try await bridge.run(arguments)
                return
            }
        }
        // Unindexed files fall back to their folder.
        let path = folder ? remote : (remote as NSString).deletingLastPathComponent
        let document = "primary:" + path.replacingOccurrences(of: "/sdcard/", with: "")
        guard let id = document.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return }
        _ = try await bridge.run(["-s", device, "shell", "am", "start", "-a", "android.intent.action.VIEW",
                                  "-d", quoted("content://com.android.externalstorage.documents/document/" + id),
                                  "-t", "vnd.android.document/directory"])
    }

    /// adb joins shell arguments with spaces for the phone's shell to parse again.
    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
