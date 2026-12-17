import AppKit

final class InputView: NSView, @MainActor NSTextInputClient {
    var channel: ControlChannel? {
        willSet { if channel !== newValue { cancelTouch() } }
    }
    var video = CGSize.zero {
        willSet { if video != newValue { cancelTouch() } }
    }
    var dropping: ((Bool) -> Void)?
    var drop: ((NSPasteboard) -> Bool)?
    /// Whether the right button touches and holds instead of going back.
    var rightClickPresses = false
    private var presses = 0
    private var rightPressStart = Date.distantPast
    private var gesture = ScrollGesture()
    private var pinch = PinchGesture()
    private var touch: VideoPoint?
    private var insertionPoint = CGPoint.zero
    private var marked = NSAttributedString()
    private var selection = NSRange(location: 0, length: 0)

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

    // Dropping is handled here rather than in SwiftUI, whose drop handling cannot receive the file
    // promises that Photos and similar apps drag instead of file URLs.
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard drop != nil else { return [] }
        dropping?(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { dropping?(false) }

    override func draggingEnded(_ sender: NSDraggingInfo) { dropping?(false) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropping?(false)
        return drop?(sender.draggingPasteboard) ?? false
    }

    @objc private func cancelTouch() {
        if let touch { channel?.send(Control.touch(.cancel, at: touch)) }
        touch = nil
        var cancellation = gesture.finish(.cancel)
        cancellation.append(pinch.finish())
        if !cancellation.isEmpty { channel?.send(cancellation) }
    }

    private func point(_ event: NSEvent) -> VideoPoint? {
        VideoPoint(convert(event.locationInWindow, from: nil), bounds: bounds, video: video, dragging: touch != nil)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        cancelTouch()
        guard let position = point(event) else { return }
        insertionPoint = convert(event.locationInWindow, from: nil)
        presses += 1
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
        guard rightClickPresses else {
            cancelTouch()
            if point(event) != nil { channel?.send(Control.key(.back)) }
            return
        }
        mouseDown(with: event)
        rightPressStart = .now
    }

    override func rightMouseDragged(with event: NSEvent) {
        if rightClickPresses { mouseDragged(with: event) }
    }

    override func rightMouseUp(with event: NSEvent) {
        guard rightClickPresses, touch != nil else { return }
        // A quick click would only tap, so the finger stays down past Android's default 400 ms
        // long-press timeout. A newer press in the meantime owns the touch and is left alone.
        let remaining = 0.6 - Date.now.timeIntervalSince(rightPressStart)
        guard remaining > 0 else { mouseUp(with: event); return }
        let press = presses
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining) { [weak self] in
            guard let self, self.presses == press else { return }
            self.mouseUp(with: event)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard touch == nil, !pinch.active, let channel else { return }
        let x = event.scrollingDeltaX
        let y = event.scrollingDeltaY
        let momentum = !event.momentumPhase.isEmpty
        guard event.hasPreciseScrollingDeltas && (!event.phase.isEmpty || momentum) else {
            if let position = point(event) {
                channel.send(Control.scroll(at: position, x: x, y: y))
            }
            return
        }

        // With natural scrolling the deltas follow the fingers; otherwise they are reversed. The touch
        // always follows the fingers, leaving direction to the phone as if a finger were on its screen.
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        let delta = CGSize(width: x * sign, height: y * sign)
        let packet = gesture.update(phase: event.phase, momentum: momentum,
                                    cursor: convert(event.locationInWindow, from: nil),
                                    bounds: bounds, video: video, delta: delta)
        if !packet.isEmpty { channel.send(packet) }
    }

    override func magnify(with event: NSEvent) {
        guard touch == nil, let channel else { return }
        var packet = event.phase.contains(.began) ? gesture.finish(.cancel) : Data()
        packet.append(pinch.update(phase: event.phase, magnification: event.magnification,
                                   cursor: convert(event.locationInWindow, from: nil),
                                   bounds: bounds, video: video))
        if !packet.isEmpty { channel.send(packet) }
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
        case "c": channel.send(Control.copySelection)
        case "v":
            if let text = NSPasteboard.general.string(forType: .string),
               let packet = Control.text(text, paste: true) {
                channel.send(packet)
            } else { NSSound.beep() }
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard !event.modifierFlags.contains(.command) else { super.keyDown(with: event); return }
        if !hasMarkedText() {
            let keys: [UInt16: AndroidKey] = [
                36: .enter, 76: .enter, 48: .tab, 51: .backspace, 53: .back, 117: .delete,
                123: .left, 124: .right, 125: .down, 126: .up
            ]
            if let key = keys[event.keyCode] {
                channel?.send(Control.key(key))
                return
            }
        }
        interpretKeyEvents([event])
    }

    private func attributed(_ value: Any) -> NSAttributedString {
        value as? NSAttributedString ?? NSAttributedString(string: value as? String ?? "")
    }

    func insertText(_ string: Any, replacementRange: NSRange) {
        unmarkText()
        if let packet = Control.text(attributed(string).string) { channel?.send(packet) }
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        marked = attributed(string)
        selection = selectedRange
    }

    func unmarkText() {
        marked = NSAttributedString()
        selection = NSRange(location: 0, length: 0)
    }

    func hasMarkedText() -> Bool { marked.length > 0 }
    func markedRange() -> NSRange { NSRange(location: hasMarkedText() ? 0 : NSNotFound, length: marked.length) }
    func selectedRange() -> NSRange { selection }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func characterIndex(for point: NSPoint) -> Int { NSNotFound }

    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        guard range.location != NSNotFound, NSMaxRange(range) <= marked.length else { return nil }
        actualRange?.pointee = range
        return marked.attributedSubstring(from: range)
    }

    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        let caret = CGRect(origin: insertionPoint, size: CGSize(width: 1, height: 18))
        return window?.convertToScreen(convert(caret, to: nil)) ?? .zero
    }
}
