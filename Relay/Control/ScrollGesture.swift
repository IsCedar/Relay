import AppKit

struct ScrollGesture {
    private var origin: CGPoint?
    private var position: CGPoint = .zero
    private var video: CGSize = .zero
    private var scale: CGFloat = 1
    private var previous: VideoPoint?

    mutating func update(phase: NSEvent.Phase, momentum: Bool, cursor: CGPoint, bounds: CGRect,
                         video: CGSize, delta: CGSize) -> Data {
        if phase.contains(.cancelled) { return finish(.cancel) }
        // Android derives its own fling velocity from the last touch samples.
        if momentum { return finish(.up) }

        var packet = Data()
        if phase.contains(.began) {
            packet = finish(.cancel)
            guard let start = VideoPoint(cursor, bounds: bounds, video: video) else { return packet }
            self.video = video
            scale = max(video.width / bounds.width, video.height / bounds.height)
            // Leave room for a drag even if the pointer starts on the bezel.
            position = CGPoint(x: min(max(CGFloat(start.x), video.width * 0.1), video.width * 0.9),
                               y: min(max(CGFloat(start.y), video.height * 0.1), video.height * 0.9))
            origin = position
        }
        guard let origin else { return packet }
        guard self.video == video else { return finish(.cancel) }

        position.x = min(max(0, position.x + delta.width * scale), video.width - 1)
        position.y = min(max(0, position.y + delta.height * scale), video.height - 1)
        let screen = CGRect(origin: .zero, size: video)
        let threshold = max(6 * scale, 0.035 * min(video.width, video.height))
        if previous == nil, max(abs(position.x - origin.x), abs(position.y - origin.y)) >= threshold,
           let start = VideoPoint(origin, bounds: screen, video: video) {
            // Never turn two fingers resting on the trackpad into a tap or long press.
            packet.append(Control.touch(.down, at: start))
            previous = start
        }
        if previous != nil, let next = VideoPoint(position, bounds: screen, video: video), next != previous {
            packet.append(Control.touch(.move, at: next))
            previous = next
        }
        if phase.contains(.ended) { packet.append(finish(.up)) }
        return packet
    }

    mutating func finish(_ action: Control.Touch) -> Data {
        defer { self = ScrollGesture() }
        guard let previous else { return Data() }
        return Control.touch(action, at: previous)
    }
}
