import Foundation
import Darwin

struct Device: Equatable {
    let id: String
    let model: String
    let usb: Bool
    let state: String

    static func displayName(_ model: String) -> String {
        if model == "24117RK2CC" { return "REDMI K80" }
        return model.isEmpty ? "Android" : model.replacingOccurrences(of: "_", with: " ")
    }

    static func parse(_ listing: String) -> [Device] {
        listing.split(separator: "\n").compactMap { line in
            let fields = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard fields.count >= 2, ["device", "unauthorized", "offline"].contains(fields[1]) else { return nil }
            let id = fields[0]
            guard !id.hasPrefix("emulator-") else { return nil }
            let model = fields.first { $0.hasPrefix("model:") }.map { String($0.dropFirst(6)) }
            return Device(id: id, model: model ?? id,
                          usb: fields.contains { $0.hasPrefix("usb:") } || !id.contains(":") && !id.contains("._adb-"),
                          state: fields[1])
        }
    }

    static func endpoint(_ value: String) -> Bool {
        let parts = value.components(separatedBy: ":")
        guard parts.count == 2, let port = UInt16(parts[1]), port > 0 else { return false }
        var address = in_addr()
        return inet_pton(AF_INET, parts[0], &address) == 1
    }

    static func services(_ listing: String, serial: String) -> [String] {
        var targets: [String] = []
        guard !serial.isEmpty else { return [] }
        for line in listing.split(separator: "\n") {
            let fields = line.split(whereSeparator: \.isWhitespace).map(String.init)
            if fields.count >= 3, fields[0].hasPrefix("adb-\(serial)-"),
               fields[fields.count - 2].hasPrefix("_adb-tls-connect._tcp"),
               let address = fields.last, endpoint(address), !targets.contains(address) {
                targets.append(address)
            }
        }
        return targets
    }
}
