import AppKit

struct ScrollGesture {
    private enum Axis { case pending, horizontal, vertical }
    private var axis = Axis.pending
    private var accumulated = CGSize.zero
    private var lastTime: TimeInterval?

    static func verticalDelta(_ delta: CGFloat, natural: Bool, followsFingers: Bool, sensitivity: CGFloat) -> CGFloat {
        // With natural scrolling enabled, upward finger motion already produces Android's negative wheel delta.
        let direction: CGFloat = natural == followsFingers ? 1 : -1
        return delta * direction * sensitivity / 48
    }

    // Horizontal output is one wheel step. Vertical output retains the trackpad delta.
    mutating func update(x: CGFloat, y: CGFloat, phase: NSEvent.Phase,
                         momentum: Bool, time: TimeInterval) -> CGSize? {
        if momentum {
            return axis == .vertical && y != 0 ? CGSize(width: 0, height: y) : nil
        }
        if phase.contains(.cancelled) {
            self = ScrollGesture()
            return nil
        }
        // Some precision devices omit phases. Only those use a gap to delimit gestures.
        if phase.contains(.began) || (phase.isEmpty && time - (lastTime ?? time) > 0.2) {
            self = ScrollGesture()
        }
        lastTime = time
        switch axis {
        case .horizontal:
            return nil
        case .vertical:
            return y == 0 ? nil : CGSize(width: 0, height: y)
        case .pending:
            accumulated.width += x
            accumulated.height += y
            if abs(accumulated.width) > abs(accumulated.height) {
                guard abs(accumulated.width) >= 8 else { return nil }
                axis = .horizontal
                return CGSize(width: accumulated.width > 0 ? 1 : -1, height: 0)
            }
            guard abs(accumulated.height) >= 3 else { return nil }
            axis = .vertical
            return CGSize(width: 0, height: accumulated.height)
        }
    }
}
