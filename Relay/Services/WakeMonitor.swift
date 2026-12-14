import Foundation

enum WakeMonitor {
    enum Event: String, Sendable {
        case wake, displayOn, doze, disconnected, cancelled
    }

    // Only device timestamps and event names may leave the phone.
    private static let command = """
    start=$(date +%s.%N) || exit 1
    printf 'start %s\\n' "$start"
    timeout -k 1 30 logcat -T 1 -v epoch -e 'Waking up|[sS]etting power mode (On|Doze|DozeSuspend).* on physical display' -s PowerManagerService:I SurfaceFlinger:I |
    while read -r stamp line; do
        case "$line" in
            *PowerManagerService*'Waking up'*) event=wake ;;
            *SurfaceFlinger*'etting power mode On('*' on physical display '*) event=displayOn ;;
            *SurfaceFlinger*'etting power mode Doze'*' on physical display '*) event=doze ;;
            *) continue ;;
        esac
        printf '%s %s\\n' "$event" "$stamp"
    done
    """

    static func firstEvent(
        device: String,
        makeProcess: @Sendable ([String]) throws -> Process = Bridge.process
    ) async -> Event {
        guard !Task.isCancelled else { return .cancelled }
        guard !device.isEmpty else { return .disconnected }
        do {
            let process = try makeProcess(["-s", device, "shell", command])
            let output = Pipe()
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            defer { if process.isRunning { process.terminate() } }
            return try await withTaskCancellationHandler {
                var start: Double?
                for try await line in output.fileHandleForReading.bytes.lines {
                    try Task.checkCancellation()
                    let fields = line.split(separator: " ")
                    guard fields.count == 2, let time = Double(fields[1]), time.isFinite else {
                        return .disconnected
                    }
                    guard let baseline = start else {
                        guard fields[0] == "start" else { return .disconnected }
                        start = time
                        continue
                    }
                    // -T 1 may replay the last record. The phone and Mac clocks need not agree.
                    if time < baseline { continue }
                    switch fields[0] {
                    case "wake": return .wake
                    case "displayOn": return .displayOn
                    case "doze": return .doze
                    default: return .disconnected
                    }
                }
                return Task.isCancelled ? .cancelled : .disconnected
            } onCancel: {
                if process.isRunning { process.terminate() }
            }
        } catch {
            return Task.isCancelled ? .cancelled : .disconnected
        }
    }
}
