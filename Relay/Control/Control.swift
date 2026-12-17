import Foundation

struct VideoPoint: Equatable {
    let x: UInt32
    let y: UInt32
    let width: UInt16
    let height: UInt16

    // The view uses a top-left origin. Letterboxing must not receive new touches.
    init?(_ point: CGPoint, bounds: CGRect, video: CGSize, dragging: Bool = false) {
        guard video.width >= 1, video.height >= 1, video.width <= 65535, video.height <= 65535,
              bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = min(bounds.width / video.width, bounds.height / video.height)
        let u = (point.x - bounds.midX) / scale + video.width / 2
        let v = (point.y - bounds.midY) / scale + video.height / 2
        guard u.isFinite, v.isFinite, dragging || (u >= 0 && v >= 0 && u < video.width && v < video.height) else { return nil }
        x = UInt32(max(0, min(video.width - 1, u)))
        y = UInt32(max(0, min(video.height - 1, v)))
        width = UInt16(video.width)
        height = UInt16(video.height)
    }
}

enum AndroidKey: UInt32 {
    case home = 3, back = 4, up = 19, down = 20, left = 21, right = 22
    case tab = 61, enter = 66, backspace = 67, delete = 112, recent = 187, wakeUp = 224
}

enum Control {
    enum Touch: UInt8 { case down, up, move, cancel }

    static let copySelection = Data([8, 1])

    static func displayPower(on: Bool) -> Data {
        Data([10, on ? 1 : 0])
    }

    static func key(_ key: AndroidKey) -> Data {
        var packet = Data()
        for action: UInt8 in [0, 1] {
            packet.append(contentsOf: [0, action])
            packet.write(key.rawValue)
            packet.write(UInt64(0))
        }
        return packet
    }

    /// The pointer is scrcpy's generic finger; extra fingers down at the same time need ids of their own.
    static func touch(_ action: Touch, at point: VideoPoint, pointer: Int64 = -2) -> Data {
        var packet = Data([2, action.rawValue])
        packet.write(pointer)
        packet.position(point)
        packet.write(action == .up || action == .cancel ? UInt16(0) : UInt16.max)
        packet.write(UInt64(0))
        return packet
    }

    static func scroll(at point: VideoPoint, x: CGFloat, y: CGFloat) -> Data {
        var packet = Data([3])
        packet.position(point)
        for delta in [x, y] {
            packet.write(Int16(clamping: Int((max(-16, min(16, delta)) * 2048).rounded())))
        }
        packet.write(UInt32(0))
        return packet
    }

    static func text(_ text: String, paste: Bool = false) -> Data? {
        let bytes = Data(text.utf8)
        guard !bytes.isEmpty, bytes.count <= 262144 - 14 else { return nil }
        // Android's virtual keyboard cannot synthesize arbitrary Unicode key events.
        if paste || bytes.count > 300 || !bytes.allSatisfy({ (32...126).contains($0) }) {
            var packet = Data([9])
            packet.write(UInt64(0))
            packet.append(1)
            packet.write(UInt32(bytes.count))
            packet.append(bytes)
            return packet
        }
        var packet = Data([1])
        packet.write(UInt32(bytes.count))
        packet.append(bytes)
        return packet
    }
}

private extension Data {
    mutating func write<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }

    mutating func position(_ point: VideoPoint) {
        write(point.x)
        write(point.y)
        write(point.width)
        write(point.height)
    }
}
