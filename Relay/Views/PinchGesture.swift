import AppKit

/// Turns a trackpad pinch into two fingers on the phone, along the screen's long side around the pointer,
/// moving apart or together as the fingers on the trackpad do.
struct PinchGesture {
    private var center: CGPoint?
    private var span: CGFloat = 0
    private var video: CGSize = .zero
    private var fingers: [VideoPoint] = []
    /// The first finger reuses the generic finger's id, so a single touch scrcpy still remembers is
    /// taken over rather than left behind as a third finger.
    private static let pointers: [Int64] = [-2, 1]

    var active: Bool { center != nil }
    private var portrait: Bool { video.height >= video.width }

    mutating func update(phase: NSEvent.Phase, magnification: CGFloat, cursor: CGPoint, bounds: CGRect,
                         video: CGSize) -> Data {
        if phase.contains(.cancelled) { return finish() }

        var packet = Data()
        if phase.contains(.began) {
            packet = finish()
            guard let start = VideoPoint(cursor, bounds: bounds, video: video) else { return packet }
            self.video = video
            center = CGPoint(x: CGFloat(start.x), y: CGFloat(start.y))
            span = min(video.width, video.height)
        }
        guard var center else { return packet }
        guard self.video == video else { return finish() }

        // Android's scale detector ignores fingers closer than about 27 mm, close to half a phone's
        // width, so the fingers stay above that and run along the screen's long side for room to spread.
        let long = max(video.width, video.height)
        span = min(max(span * (1 + magnification), min(video.width, video.height) * 0.45), long - 1)
        // Shift the pair rather than clip one finger, which would distort the scale.
        let (low, high) = (span / 2, long - 1 - span / 2)
        if portrait { center.y = min(max(center.y, low), high) } else { center.x = min(max(center.x, low), high) }
        self.center = center
        let next = positions()
        if fingers.isEmpty {
            for (index, point) in next.enumerated() {
                packet.append(Control.touch(.down, at: point, pointer: Self.pointers[index]))
            }
        } else if next != fingers {
            for (index, point) in next.enumerated() where point != fingers[index] {
                packet.append(Control.touch(.move, at: point, pointer: Self.pointers[index]))
            }
        }
        fingers = next
        if phase.contains(.ended) { packet.append(finish()) }
        return packet
    }

    /// Lifts the fingers rather than cancelling them: scrcpy forgets a pointer only once it is up, and a
    /// pointer it remembers would join every later touch as a stuck finger.
    mutating func finish() -> Data {
        defer { self = PinchGesture() }
        var packet = Data()
        for (index, point) in fingers.enumerated().reversed() {
            packet.append(Control.touch(.up, at: point, pointer: Self.pointers[index]))
        }
        return packet
    }

    private func positions() -> [VideoPoint] {
        guard let center else { return [] }
        let screen = CGRect(origin: .zero, size: video)
        return [-span / 2, span / 2].compactMap {
            let point = portrait ? CGPoint(x: center.x, y: center.y + $0) : CGPoint(x: center.x + $0, y: center.y)
            return VideoPoint(point, bounds: screen, video: video)
        }
    }
}
