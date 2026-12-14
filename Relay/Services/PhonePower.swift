enum PhonePower: Equatable, Sendable {
    case awake, asleep, unknown

    struct Snapshot: Sendable {
        var power: PhonePower = .unknown
        var keyguardLocked = false
    }

    static func read(device: String, using bridge: Bridge) async -> Snapshot {
        // scrcpy can turn off the physical panel while Android stays interactive.
        let query = """
        state=$(dumpsys power | grep '^[[:space:]]*mWakefulness=' | head -n 1)
        echo "$state"
        case "$state" in
            *mWakefulness=Awake|*mWakefulness=Dreaming)
                dumpsys window policy | grep -E '^[[:space:]]*(showing|occluded|secure)=(true|false)$' || true ;;
        esac
        """
        guard !device.isEmpty, !Task.isCancelled,
              let state = try? await bridge.run(["-s", device, "shell", query]),
              !Task.isCancelled else { return Snapshot() }
        let fields = state.split(whereSeparator: \.isWhitespace)
        var snapshot = Snapshot()
        switch fields.first {
        case "mWakefulness=Awake", "mWakefulness=Dreaming": snapshot.power = .awake
        case "mWakefulness=Asleep", "mWakefulness=Dozing": snapshot.power = .asleep
        default: break
        }
        snapshot.keyguardLocked = fields.contains("showing=true") && fields.contains("secure=true")
            && !fields.contains("occluded=true")
        return snapshot
    }
}
