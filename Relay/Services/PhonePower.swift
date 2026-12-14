enum PhonePower: Equatable, Sendable {
    case awake, asleep, unknown

    static func read(device: String, using bridge: Bridge) async -> PhonePower {
        // scrcpy can turn off the physical panel while Android stays interactive.
        let query = "dumpsys power | grep '^[[:space:]]*mWakefulness=' | head -n 1"
        guard !device.isEmpty, !Task.isCancelled,
              let state = try? await bridge.run(["-s", device, "shell", query]),
              !Task.isCancelled else { return .unknown }
        switch state {
        case "mWakefulness=Awake", "mWakefulness=Dreaming": return .awake
        case "mWakefulness=Asleep", "mWakefulness=Dozing": return .asleep
        default: return .unknown
        }
    }
}
