enum PhysicalDisplay: Equatable, Sendable {
    case off, on, dozing, unknown

    // This is a snapshot. Android can wake the panel immediately after the query.
    static func read(device: String, using bridge: Bridge) async -> PhysicalDisplay {
        let query = """
        set -o pipefail
        dumpsys SurfaceFlinger --displays | awk '
            /^Display / { print; next }
            /^[^[:space:]]/ { print "SECTION"; next }
            /^[[:space:]]+powerMode=/ { print $1 }
        '
        """
        guard !device.isEmpty, !Task.isCancelled,
              let report = try? await bridge.run(["-s", device, "shell", query]),
              !Task.isCancelled else { return .unknown }
        return parse(report)
    }

    private static func parse(_ report: String) -> PhysicalDisplay {
        // Virtual displays also report a power mode, often On while the panel is Off.
        let lines = report.split(whereSeparator: \.isNewline)
        let headers = lines.indices.filter { lines[$0].hasPrefix("Display ") }
        guard headers.count == 1, let header = headers.first,
              UInt64(lines[header].dropFirst("Display ".count)) != nil else { return .unknown }
        let section = lines.dropFirst(header + 1).prefix { $0 != "SECTION" }
        guard section.count == 1 else { return .unknown }
        switch section.first {
        case "powerMode=Off": return .off
        case "powerMode=On": return .on
        case "powerMode=Doze", "powerMode=DozeSuspend": return .dozing
        default: return .unknown
        }
    }
}
