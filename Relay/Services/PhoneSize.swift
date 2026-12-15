import Foundation

enum PhoneSize {
    /// Physical length of the screen's long edge in inches, from a `dumpsys display` line such as
    /// `1440 x 3200, density 600 (526.273 x 526.084) dpi`.
    static func longEdgeInches(_ output: String) -> Double? {
        guard let match = output.firstMatch(of: /(\d+) x (\d+), density \d+ \(([\d.]+) x ([\d.]+)\) dpi/),
              let width = Double(match.1), let height = Double(match.2),
              let xDpi = Double(match.3), let yDpi = Double(match.4),
              xDpi > 1, yDpi > 1 else { return nil }
        return max(width / xDpi, height / yDpi)
    }

    static func read(device: String, using bridge: Bridge) async -> Double? {
        let pattern = "[0-9]* x [0-9]*, density [0-9]* ([0-9.]* x [0-9.]*) dpi"
        let output = try? await bridge.run(["-s", device, "shell", "dumpsys display | grep -m1 -o '\(pattern)'"])
        return output.flatMap(longEdgeInches)
    }
}
