import Foundation

struct Device: Equatable {
    let id: String
    let model: String
    let usb: Bool
    let state: String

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
}
