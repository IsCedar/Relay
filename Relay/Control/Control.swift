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
    case home = 3, back = 4, recent = 187
}

enum Control {
    enum Touch: UInt8 { case down, up, move, cancel }

    static func key(_ key: AndroidKey) -> Data {
        var packet = Data()
        for action: UInt8 in [0, 1] {
            packet.append(contentsOf: [0, action])
            packet.write(key.rawValue)
            packet.write(UInt64(0))
        }
        return packet
    }

    static func touch(_ action: Touch, at point: VideoPoint) -> Data {
        var packet = Data([2, action.rawValue])
        packet.write(Int64(-2))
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
