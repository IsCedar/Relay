import AppKit

final class InputView: NSView {
    var channel: ControlChannel? {
        willSet { if channel !== newValue { cancelTouch() } }
    }
    var video = CGSize.zero {
        willSet { if video != newValue { cancelTouch() } }
    }
    private var touch: VideoPoint?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        if let window {
            window.makeFirstResponder(self)
            NotificationCenter.default.addObserver(self, selector: #selector(cancelTouch),
                                                  name: NSWindow.didResignKeyNotification, object: window)
        } else {
            cancelTouch()
        }
    }

    @objc private func cancelTouch() {
        if let touch { channel?.send(Control.touch(.cancel, at: touch)) }
        touch = nil
    }

    private func point(_ event: NSEvent) -> VideoPoint? {
        VideoPoint(convert(event.locationInWindow, from: nil), bounds: bounds, video: video, dragging: touch != nil)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        cancelTouch()
        guard let position = point(event) else { return }
        touch = position
        channel?.send(Control.touch(.down, at: position))
    }

    override func mouseDragged(with event: NSEvent) {
        guard touch != nil, let position = point(event), position != touch else { return }
        touch = position
        channel?.send(Control.touch(.move, at: position))
    }

    override func mouseUp(with event: NSEvent) {
        guard let touch else { return }
        channel?.send(Control.touch(.up, at: point(event) ?? touch))
        self.touch = nil
    }

    override func rightMouseDown(with event: NSEvent) {
        if point(event) != nil { channel?.send(Control.key(.back)) }
    }

    override func scrollWheel(with event: NSEvent) {
        guard touch == nil, let position = point(event) else { return }
        let scale: CGFloat = event.hasPreciseScrollingDeltas ? 48 : 1
        channel?.send(Control.scroll(at: position, x: event.scrollingDeltaX / scale, y: event.scrollingDeltaY / scale))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.isKeyWindow == true, let channel,
              event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers {
        case "1": channel.send(Control.key(.home))
        case "2": channel.send(Control.key(.recent))
        case "3": channel.send(Control.key(.back))
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}
