import Foundation

/// Detects a double press of the phone's own volume keys while the Mac is mirroring.
/// The touchscreen reports nothing while scrcpy keeps the panel off, so the keys are the only
/// physical input left on the phone that does not lock it.
enum VolumeHandoff {
    static let window = 0.6
    private static let streams = [3, 2]

    /// Returns true after a double press, once the volumes saved before it are restored.
    /// Returns false when the key reader cannot run or stops.
    static func waitForDoublePress(device: String) async -> Bool {
        guard !device.isEmpty, !Task.isCancelled else { return false }
        let bridge = Bridge()
        // shortcut: a single press during Mac use is undone by the next handoff; refresh the snapshot after lone presses if that matters.
        guard let saved = await volumes(device: device, using: bridge) else { return false }
        do {
            // A pty keeps getevent line-buffered and hangs it up when adb exits.
            let process = try Bridge.process(["-s", device, "shell", "-tt", "getevent -lt"])
            let output = Pipe()
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            defer { if process.isRunning { process.terminate() } }
            let pressed = try await withTaskCancellationHandler {
                var first: Double?
                for try await line in output.fileHandleForReading.bytes.lines {
                    guard let time = pressTime(line) else { continue }
                    if let first, time - first <= window { return true }
                    first = time
                }
                return false
            } onCancel: {
                if process.isRunning { process.terminate() }
            }
            guard pressed, !Task.isCancelled else { return false }
            // Let Android apply the second press before overwriting its result.
            try? await Task.sleep(for: .milliseconds(300))
            _ = try? await bridge.run(["-s", device, "shell", restoreCommand(saved)])
            return true
        } catch {
            return false
        }
    }

    /// Kernel timestamp of a volume key going down in `getevent -lt` output.
    static func pressTime(_ line: String) -> Double? {
        let fields = line.split(whereSeparator: { $0.isWhitespace || $0 == "[" || $0 == "]" })
        guard fields.count == 5, fields[2] == "EV_KEY",
              fields[3] == "KEY_VOLUMEUP" || fields[3] == "KEY_VOLUMEDOWN",
              fields[4] == "DOWN" else { return nil }
        return Double(fields[0])
    }

    static func restoreCommand(_ saved: [Int: Int]) -> String {
        saved.sorted { $0.key < $1.key }
            .map { "cmd media_session volume --stream \($0.key) --set \($0.value) >/dev/null" }
            .joined(separator: "; ")
    }

    static func parseVolumes(_ report: String) -> [Int: Int]? {
        let values = report.split(whereSeparator: \.isNewline).compactMap { line -> Int? in
            let words = line.split(separator: " ")
            guard let index = words.firstIndex(of: "is"), words.count > index + 1,
                  line.contains("volume is") else { return nil }
            return Int(words[index + 1])
        }
        guard values.count == streams.count else { return nil }
        return Dictionary(uniqueKeysWithValues: zip(streams, values))
    }

    private static func volumes(device: String, using bridge: Bridge) async -> [Int: Int]? {
        let query = streams.map { "cmd media_session volume --stream \($0) --get" }.joined(separator: "; ")
        guard let report = try? await bridge.run(["-s", device, "shell", query]) else { return nil }
        return parseVolumes(report)
    }
}
