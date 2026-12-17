import Foundation

enum FilePush {
    struct Item: Sendable, Equatable {
        let source: URL
        let remote: String
        let folder: Bool
    }

    /// Gives each source a name in `target` that clashes neither with `existing` nor with an earlier
    /// source, numbering it the way Finder does: `photo.png`, `photo (1).png`, `photo (2).png`.
    /// Shared storage on Android ignores case, so names are compared case-insensitively.
    static func plan(_ sources: [URL], into target: String, existing: [String]) -> [Item] {
        var taken = Set(existing.map { $0.lowercased() })
        return sources.map { source in
            let folder = (try? source.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            let name = available(source.lastPathComponent, folder: folder, taken: taken)
            taken.insert(name.lowercased())
            return Item(source: source, remote: target + "/" + name, folder: folder)
        }
    }

    /// `name`, or the first Finder-style numbered variant of it not in `taken`, which holds lowercased names.
    static func available(_ name: String, folder: Bool, taken: Set<String>) -> String {
        let stem = folder ? name : (name as NSString).deletingPathExtension
        let suffix = folder || (name as NSString).pathExtension.isEmpty ? "" : "." + (name as NSString).pathExtension
        var candidate = name
        var number = 1
        while taken.contains(candidate.lowercased()) {
            candidate = "\(stem) (\(number))\(suffix)"
            number += 1
        }
        return candidate
    }

    /// How far adb is through `item`, from one of its progress lines. For a file adb prints
    /// `[ 64%] <remote file>`; for a folder the leading figure covers the whole folder:
    /// `[ 38%] <remote folder>/<file>: 64%`.
    static func fraction(_ line: String, of item: Item) -> Double? {
        guard let match = line.firstMatch(of: /^\[\s*(\d+)%\] (.+)$/), let percent = Double(match.1) else { return nil }
        let path = String(match.2)
        guard item.folder ? path.hasPrefix(item.remote + "/") : path == item.remote else { return nil }
        return percent / 100
    }

    static func size(of url: URL) -> Int64 {
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])
        var sum = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        while let file = files?.nextObject() as? URL {
            sum += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return sum
    }

    /// Pushes each item to its remote path in turn and yields adb's output line by line. One push per
    /// item, because a single `adb push` into a folder cannot rename what it copies.
    static func run(_ items: [Item], device: String) -> AsyncThrowingStream<String, Error> {
        adb(items.map { ["push", $0.source.path, $0.remote] }, device: device)
    }

    /// Runs adb commands in turn on a terminal and yields their output line by line, stopping the one
    /// running when the stream ends.
    static func adb(_ commands: [[String]], device: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let running = Running()
            continuation.onTermination = { _ in running.stop() }
            DispatchQueue.global().async {
                do {
                    for command in commands {
                        try execute(command, device: device, running: running) { continuation.yield($0) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    private static func execute(_ command: [String], device: String, running: Running,
                             output: (String) -> Void) throws {
        // adb only prints progress when its output is a terminal.
        var primary: Int32 = 0, replica: Int32 = 0
        guard openpty(&primary, &replica, nil, nil, nil) == 0 else {
            throw Bridge.Failure(String(localized: "Couldn't start the transfer."))
        }
        let reader = FileHandle(fileDescriptor: primary, closeOnDealloc: true)
        let writer = FileHandle(fileDescriptor: replica, closeOnDealloc: true)
        let task = try Bridge.process(["-s", device] + command)
        task.environment = ProcessInfo.processInfo.environment.merging(["TERM": "xterm"]) { $1 }
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = writer
        task.standardError = writer
        try running.start(task)
        try writer.close()
        var pending = ""
        var last = ""
        var buffer = [UInt8](repeating: 0, count: 4096)
        // Unlike FileHandle.read(upToCount:), read(2) returns each progress line as it arrives. It
        // fails with EIO once adb exits and closes its end of the terminal.
        while case let count = read(reader.fileDescriptor, &buffer, buffer.count), count > 0 {
            pending += String(decoding: buffer[..<count], as: UTF8.self)
            var lines = pending.components(separatedBy: CharacterSet(charactersIn: "\r\n"))
            pending = lines.removeLast()
            for line in lines {
                let text = line.replacingOccurrences(of: "\u{1B}[K", with: "")
                    .trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { continue }
                last = text
                output(text)
            }
        }
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
            throw Bridge.Failure(last.isEmpty ? String(localized: "The transfer was interrupted.") : last)
        }
    }

    /// The adb process of the item being pushed, so ending the stream can stop it.
    private final class Running: @unchecked Sendable {
        private let lock = NSLock()
        private var task: Process?
        private var stopped = false

        func start(_ task: Process) throws {
            try lock.withLock {
                guard !stopped else { throw CancellationError() }
                self.task = task
                try task.run()
            }
        }

        func stop() {
            lock.withLock {
                stopped = true
                if task?.isRunning == true { task?.terminate() }
            }
        }
    }

    /// Opens `path` in the system file browser, the only one that honours a starting folder; others,
    /// such as MIUI's, open at the storage root. Its package name differs between Google and AOSP builds.
    /// The folder is created first, since the browser shows an error for a missing one.
    static func openFolder(_ path: String, device: String) async throws {
        let document = "primary:" + path.replacingOccurrences(of: "/sdcard/", with: "")
        guard let id = document.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return }
        let browser = "$(pm list packages documentsui | head -1 | sed 's/^package:/-p /')"
        _ = try await Bridge().run(["-s", device, "shell", "mkdir -p \(quoted(path)) && am start \(browser) -a android.intent.action.VIEW -d "
                                    + quoted("content://com.android.externalstorage.documents/document/" + id)
                                    + " -t vnd.android.document/directory"])
    }

    /// Folder on the phone whose files are moved to the Mac while mirroring.
    static let outbox = "/sdcard/Download/Relay/" + outboxName
    /// Phone folder names stay the same in every language, so switching languages keeps the same outbox.
    static let outboxName = "Send to Mac"
    /// Where files from the outbox land on the Mac unless another folder is chosen in settings.
    static let defaultReceived = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Relay")
    static let receivedKey = "transfer.folder"
    /// Whether a received file is deleted from the phone rather than moved to `sent`.
    static let removeKey = "transfer.removeFromPhone"
    /// Outbox subfolder for files already on the Mac. The watch and its listing only see the outbox
    /// itself, so files kept here are not received again.
    static let sent = outbox + "/" + sentName
    static let sentName = "Sent to Mac"

    static var received: URL {
        UserDefaults.standard.string(forKey: receivedKey).map { URL(fileURLWithPath: $0) } ?? defaultReceived
    }

    static let defaultReceivedLabel = String(localized: "Downloads/Relay")

    static var receivedLabel: String {
        received == defaultReceived ? defaultReceivedLabel : FileManager.default.displayName(atPath: received.path)
    }

    /// Watches the outbox and reports each file in it as an event line for `outboxFile(_:)`: the files
    /// already there, then each one written or moved in. The listing waits for inotifyd to start so
    /// nothing slips between them. A file changed in the last 3 seconds may still be open, so the listing
    /// leaves it to its close event and repeats once for any that closed in between. inotifyd replaces the
    /// shell so it ends with the adb connection; a background one would outlive it.
    static func watchOutbox(device: String) -> AsyncThrowingStream<String, Error> {
        let folder = quoted(outbox)
        let list = #"now=$(date +%s); for f in *; do [ -f "$f" ] && [ $((now - $(stat -c %Y "$f"))) -ge 3 ] && printf 'y\t.\t%s\n' "$f"; done"#
        return adb([["shell", "mkdir -p \(folder) && cd \(folder) && { { sleep 0.3; \(list); sleep 3; \(list); } & exec inotifyd - .:wy; }"]],
                   device: device)
    }

    /// The file an inotifyd line reports as written (`w`) or moved in (`y`). Hidden names are skipped:
    /// apps use them for files still being written.
    static func outboxFile(_ line: String) -> String? {
        let fields = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
        guard fields.count == 3, fields[0] == "w" || fields[0] == "y", !fields[2].hasPrefix("."),
              !fields[2].isEmpty else { return nil }
        return String(fields[2])
    }

    /// Where items promised by apps such as Photos are exported before their push; each is removed
    /// once pushed or abandoned.
    static let exports = FileManager.default.temporaryDirectory.appendingPathComponent("Relay Exports")

    /// Removes `url` if it is an export, with its drop's folder once that is empty. Dropped originals
    /// are never touched.
    static func discardExport(_ url: URL) {
        let folder = url.deletingLastPathComponent()
        guard folder.deletingLastPathComponent().standardizedFileURL == exports.standardizedFileURL else { return }
        try? FileManager.default.removeItem(at: url)
        if (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// adb joins shell arguments with spaces for the phone's shell to parse again.
    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
