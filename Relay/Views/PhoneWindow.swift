import SwiftUI

struct PhoneLayout {
    static let bezel: CGFloat = 6
    static let controls: CGFloat = 42
    let video: CGSize

    func size(in available: CGSize, longEdge: CGFloat = .infinity) -> CGSize {
        let border = 2 * Self.bezel
        let scale = min((available.width - border) / video.width,
                        (available.height - border - Self.controls) / video.height,
                        longEdge / max(video.width, video.height))
        return CGSize(width: (video.width * scale).rounded() + border,
                      height: (video.height * scale).rounded() + border + Self.controls)
    }

    func resize(from current: CGSize, to proposed: CGSize, in available: CGSize) -> CGSize {
        let widthDriven = abs(proposed.width - current.width) >= abs(proposed.height - current.height)
        let scale = widthDriven ? (proposed.width - 2 * Self.bezel) / video.width
            : (proposed.height - 2 * Self.bezel - Self.controls) / video.height
        let minimum = 228 / min(video.width, video.height)
        return size(in: available, longEdge: max(minimum, scale) * max(video.width, video.height))
    }

    func frame(centeredAt center: CGPoint, in area: CGRect, longEdge: CGFloat) -> CGRect {
        let size = size(in: area.size, longEdge: longEdge)
        return CGRect(x: max(area.minX, min(area.maxX - size.width, (center.x - size.width / 2).rounded())),
                      y: max(area.minY, min(area.maxY - size.height, (center.y - size.height / 2).rounded())),
                      width: size.width, height: size.height)
    }
}

final class PhoneWindow: NSWindow, NSWindowDelegate {
    private weak var connection: NSWindow?
    private var onStop: (() -> Void)?
    private var layout = PhoneLayout(video: CGSize(width: 9, height: 20))
    private var restoredFrame: CGRect?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    init(connection: NSWindow?, device: String, serial: String, model: String,
         options: VideoStream.Options, onStop: @escaping () -> Void) {
        self.connection = connection
        self.onStop = onStop
        let area = connection?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1024, height: 768)
        let center = CGPoint(x: connection?.frame.midX ?? area.midX, y: connection?.frame.midY ?? area.midY)
        let initial = layout.frame(centeredAt: center, in: area, longEdge: 800)
        super.init(contentRect: initial, styleMask: [.borderless, .resizable, .miniaturizable, .closable],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        title = model == "24117RK2CC" ? "REDMI K80" : model.replacingOccurrences(of: "_", with: " ")
        delegate = self
        let view = MirrorView(device: device, serial: serial, options: options, phone: PhoneActions(window: self))
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        contentView = host
        setFrame(initial, display: false)
    }

    func present() {
        connection?.orderOut(nil)
        makeKeyAndOrderFront(nil)
    }

    private var area: CGRect { screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? frame }

    func fit(video: CGSize) {
        guard layout.video != video else { return }
        let edge = max(frame.width, frame.height - PhoneLayout.controls) - 2 * PhoneLayout.bezel
        layout = PhoneLayout(video: video)
        apply(center: CGPoint(x: frame.midX, y: frame.midY), edge: restoredFrame == nil ? edge : .infinity)
    }

    private func apply(center: CGPoint, edge: CGFloat) {
        setFrame(layout.frame(centeredAt: center, in: area, longEdge: edge), display: true)
        invalidateShadow()
    }

    override func zoom(_ sender: Any?) {
        if let saved = restoredFrame {
            restoredFrame = nil
            apply(center: CGPoint(x: saved.midX, y: saved.midY),
                  edge: max(saved.width, saved.height - PhoneLayout.controls) - 2 * PhoneLayout.bezel)
        } else {
            restoredFrame = frame
            apply(center: CGPoint(x: frame.midX, y: frame.midY), edge: .infinity)
        }
    }

    func windowWillResize(_ sender: NSWindow, to proposed: NSSize) -> NSSize {
        restoredFrame = nil
        return layout.resize(from: frame.size, to: proposed, in: area.size)
    }

    func windowWillClose(_ notification: Notification) {
        contentView = nil
        connection?.makeKeyAndOrderFront(nil)
        onStop?()
        onStop = nil
    }
}

struct PhoneActions {
    weak var window: PhoneWindow?
}

struct WindowHandle: NSViewRepresentable {
    final class Handle: NSView {
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { window?.zoom(nil) }
            else { window?.performDrag(with: event) }
        }
    }

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}
}
