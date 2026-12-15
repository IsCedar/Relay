import SwiftUI

/// The phone-shaped window for onboarding and connection setup.
/// Mirroring opens a `PhoneWindow` over the same frame, so the app reads as one window.
final class SetupWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    init() {
        let area = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1024, height: 768)
        let height = min(780, area.height - 40)
        let size = CGSize(width: (height * 0.46).rounded(), height: height)
        super.init(contentRect: CGRect(origin: .zero, size: size),
                   styleMask: [.borderless, .closable, .miniaturizable],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        title = "Relay"
        let host = NSHostingView(rootView: PhoneFrame { ConnectionView() })
        host.sizingOptions = []
        contentView = host
        let serial = UserDefaults.standard.string(forKey: "phone") ?? ""
        let saved = UserDefaults.standard.string(forKey: "phone.frame." + serial).map(NSRectFromString) ?? .zero
        if saved.isEmpty { center() } else { center(on: saved) }
    }

    func center(on frame: CGRect) {
        let area = screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? frame
        setFrameOrigin(CGPoint(
            x: max(area.minX, min(area.maxX - self.frame.width, (frame.midX - self.frame.width / 2).rounded())),
            y: max(area.minY, min(area.maxY - self.frame.height, (frame.midY - self.frame.height / 2).rounded()))))
    }

    // A borderless window has no close button for the standard Close command to press.
    override func performClose(_ sender: Any?) { close() }
}
