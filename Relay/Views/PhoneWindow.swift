import SwiftUI
import Combine
import LocalAuthentication

struct PhoneLayout {
    /// Frame around the screen: the title bar on top and a thin border on the other sides.
    static let side: CGFloat = 10
    static let top: CGFloat = 38
    /// Narrowest frame that still fits the window buttons and the title bar's phone buttons, at any rotation.
    static let minimumWidth: CGFloat = 180
    /// Phone window height until the user resizes one.
    static func defaultHeight(in area: CGRect) -> CGFloat { min(780, area.height - 60).rounded() }
    let video: CGSize

    static func radius(for screen: CGSize) -> CGFloat { max(4, min(screen.width, screen.height) * 0.085) }

    /// Long edge of the screen inside a window of this size.
    static func longEdge(of size: CGSize) -> CGFloat { max(size.width - 2 * side, size.height - top - side) }

    func size(in available: CGSize, longEdge: CGFloat = .infinity) -> CGSize {
        let width = 2 * Self.side, height = Self.top + Self.side
        let scale = min((available.width - width) / video.width,
                        (available.height - height) / video.height,
                        longEdge / max(video.width, video.height))
        return CGSize(width: (video.width * scale).rounded() + width,
                      height: (video.height * scale).rounded() + height)
    }

    func resize(from current: CGSize, to proposed: CGSize, in available: CGSize) -> CGSize {
        let widthDriven = abs(proposed.width - current.width) >= abs(proposed.height - current.height)
        let scale = widthDriven ? (proposed.width - 2 * Self.side) / video.width
            : (proposed.height - Self.top - Self.side) / video.height
        // The short edge sets the limit, so one minimum scale holds in portrait and landscape alike.
        let minimum = (Self.minimumWidth - 2 * Self.side) / min(video.width, video.height)
        return size(in: available, longEdge: max(minimum, scale) * max(video.width, video.height))
    }

    func frame(centeredAt center: CGPoint, in area: CGRect, longEdge: CGFloat) -> CGRect {
        let size = size(in: area.size, longEdge: longEdge)
        return CGRect(x: max(area.minX, min(area.maxX - size.width, (center.x - size.width / 2).rounded())),
                      y: max(area.minY, min(area.maxY - size.height, (center.y - size.height / 2).rounded())),
                      width: size.width, height: size.height)
    }
}

/// Lays content out at a fixed design width and scales it to the window,
/// so text and controls grow and shrink with the phone window.
struct DesignScaled<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { proxy in
            let design: CGFloat = 340
            let scale = max(0.01, proxy.size.width / design)
            content
                .frame(width: design, height: proxy.size.height / scale)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
    }
}

/// The window frame shared by setup and mirroring. Like iPhone Mirroring, the border and title bar
/// are always laid out but drawn only on hover, so the screen never moves or slides under the menu bar.
struct PhoneFrame<Content: View>: View {
    let bar: TitleBar
    @ViewBuilder let content: Content
    @State private var hovering = false

    var body: some View {
        GeometryReader { proxy in
            let screen = CGSize(width: max(0, proxy.size.width - 2 * PhoneLayout.side),
                                height: max(0, proxy.size.height - PhoneLayout.top - PhoneLayout.side))
            let radius = PhoneLayout.radius(for: screen)
            let outer = RoundedRectangle(cornerRadius: radius + PhoneLayout.side, style: .continuous)
            ZStack(alignment: .top) {
                ResizeHandle()
                ZStack {
                    outer.fill(.regularMaterial)
                    outer.strokeBorder(.white.opacity(0.16), lineWidth: 1)
                }
                .opacity(hovering ? 1 : 0)
                .allowsHitTesting(false)
                content
                    .frame(width: screen.width, height: screen.height)
                    .background(.black)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .padding(.top, PhoneLayout.top)
                ZStack {
                    // A fully transparent strip would pass the pointer to the window below and never see hover.
                    Color.black.opacity(0.01)
                    WindowHandle()
                    bar.opacity(hovering ? 1 : 0).allowsHitTesting(hovering)
                }
                .frame(height: PhoneLayout.top)
                .onHover { over in
                    withAnimation(.easeInOut(duration: 0.35).delay(over ? 0 : 0.3)) { hovering = over }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { bar.window?.invalidateShadow() }
                }
            }
        }
        .environment(\.colorScheme, .dark)
    }
}

final class PhoneWindow: NSWindow, NSWindowDelegate {
    private let privacy = MirrorPrivacy.shared
    private var observation: AnyCancellable?
    private var makeMirror: (() -> MirrorView)?
    fileprivate private(set) var generation: UUID?
    private var phonePauseReason: String?
    private var onStop: (() -> Void)?
    private var layout = PhoneLayout(video: CGSize(width: 9, height: 20))
    private var restoredFrame: CGRect?
    private static let placementKey = "phone.frame"
    static let pinnedKey = "window.pinned"
    private var setup: NSView?
    private var showingSetup = true

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// The app's only window: it shows onboarding and connection setup, and mirrors the phone
    /// in the same frame, so its size is chosen once for both.
    init() {
        let saved = UserDefaults.standard.string(forKey: Self.placementKey).map(NSRectFromString) ?? .zero
        let display = NSScreen.screens.first { !$0.frame.intersection(saved).isEmpty } ?? NSScreen.main
        let area = display?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1024, height: 768)
        if !saved.isEmpty {
            layout = PhoneLayout(video: CGSize(width: saved.width - 2 * PhoneLayout.side,
                                               height: saved.height - PhoneLayout.top - PhoneLayout.side))
        }
        let anchor = saved.isEmpty ? area : saved
        let edge = saved.isEmpty
            ? PhoneLayout.defaultHeight(in: area) - PhoneLayout.top - PhoneLayout.side
            : PhoneLayout.longEdge(of: saved.size)
        let initial = layout.frame(centeredAt: CGPoint(x: anchor.midX, y: anchor.midY), in: area, longEdge: edge)
        super.init(contentRect: initial, styleMask: [.borderless, .resizable, .miniaturizable, .closable],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        title = "Relay"
        level = UserDefaults.standard.bool(forKey: Self.pinnedKey) ? .floating : .normal
        delegate = self
        setFrame(initial, display: false)
        let host = NSHostingView(rootView: PhoneFrame(bar: TitleBar(window: self)) {
            DesignScaled { ConnectionView(host: self) }.background(WindowHandle())
        })
        host.sizingOptions = []
        setup = host
        contentView = host
    }

    /// Resizes the window so the mirrored screen matches the phone's physical size.
    func fitPhysical(inches: Double) {
        guard let screen, let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        else { return }
        let millimeters = CGDisplayScreenSize(id)
        guard millimeters.height > 0 else { return }
        let pointsPerInch = screen.frame.height / (millimeters.height / 25.4)
        restoredFrame = nil
        apply(center: CGPoint(x: frame.midX, y: frame.midY), edge: inches * pointsPerInch)
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: Self.placementKey)
    }

    /// Mirrors the phone in this window; `onStop` runs when the session ends.
    func start(device: String, serial: String, model: String, options: VideoStream.Options,
               onStop: @escaping () -> Void) {
        self.onStop = onStop
        title = Device.displayName(model)
        makeMirror = { [weak self] in
            MirrorView(device: device, serial: serial, options: options, phone: PhoneActions(window: self))
        }
        showingSetup = false
        privacy.recheck()
        observation = privacy.$paused.removeDuplicates().sink { [weak self] paused in
            guard let self, !showingSetup else { return }
            if paused || phonePauseReason != nil {
                showPrivacyScreen(macLocked: paused)
            } else {
                showMirror()
            }
        }
        makeKeyAndOrderFront(nil)
    }

    /// Shows the setup pages while a paused session waits behind them.
    func showSetup() {
        guard !showingSetup else { return }
        showingSetup = true
        generation = nil
        upright()
        contentView = setup
    }

    /// Returns from the setup pages to the waiting session.
    func showSession() {
        guard makeMirror != nil, showingSetup else { return }
        showingSetup = false
        if privacy.paused || phonePauseReason != nil {
            showPrivacyScreen(macLocked: privacy.paused)
        } else {
            showMirror()
        }
    }

    func endSession() {
        guard makeMirror != nil else { return }
        UserDefaults.standard.set(handedToPhone, forKey: Self.handoffPendingKey)
        generation = nil
        upright()
        observation = nil
        makeMirror = nil
        phonePauseReason = nil
        title = "Relay"
        showingSetup = true
        contentView = setup
        let stop = onStop
        onStop = nil
        stop?()
    }

    private func showMirror() {
        guard let makeMirror, !showingSetup, generation == nil, phonePauseReason == nil else { return }
        generation = UUID()
        let host = NSHostingView(rootView: makeMirror())
        host.sizingOptions = []
        contentView = host
    }

    /// Set when a session ends while handed to the phone, so the next session also needs the Mac owner.
    static let handoffPendingKey = "mirror.handoffPending"

    /// Paused because control went back to the phone; resuming needs the Mac owner.
    var handedToPhone: Bool { phonePauseReason != nil }

    func pauseForPhone(_ reason: String) {
        guard generation != nil else { return }
        phonePauseReason = reason
        // Quitting the app does not close windows, so record the pending handoff now.
        UserDefaults.standard.set(true, forKey: Self.handoffPendingKey)
        showPrivacyScreen(macLocked: privacy.paused)
    }

    // The phone stays unlocked while handed back, so taking it over again needs the Mac owner.
    private func authenticate() {
        LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: String(localized: "continue using the phone on the Mac")) { success, _ in
            Task { @MainActor [weak self] in
                guard success, let self, self.phonePauseReason != nil, self.makeMirror != nil else { return }
                self.privacy.recheck()
                guard !self.privacy.paused else { return }
                self.phonePauseReason = nil
                UserDefaults.standard.set(false, forKey: Self.handoffPendingKey)
                self.showMirror()
            }
        }
    }

    private func showPrivacyScreen(macLocked: Bool) {
        generation = nil
        upright()
        contentView?.isHidden = true
        contentView = nil
        let detail = macLocked
            ? (phonePauseReason == nil ? String(localized: "Mirroring resumes once the Mac is unlocked.") : String(localized: "Unlock the Mac first."))
            : String(localized: "\(phonePauseReason ?? "") Verify with Touch ID or the Mac password to continue mirroring.")
                .trimmingCharacters(in: .whitespaces)
        let host = NSHostingView(rootView: PhoneFrame(bar: TitleBar(window: self)) { DesignScaled {
            GuideLayout(title: macLocked ? String(localized: "Mirroring Paused") : String(localized: "In Use on the Phone"), detail: detail) {
                HStack(alignment: .bottom, spacing: 18) {
                    Laptop(width: 110) {
                        Image(systemName: macLocked ? "lock.fill" : "touchid")
                            .font(.system(size: 18))
                            .foregroundStyle(.secondary)
                    }
                    MiniPhone(width: 120) {
                        if macLocked { Color.black } else { HomeScreen() }
                    }
                }
            } footer: {
                VStack(spacing: 14) {
                    Button { [weak self] in
                        if macLocked {
                            self?.privacy.recheck()
                        } else {
                            self?.authenticate()
                        }
                    } label: {
                        Text(macLocked ? String(localized: "Check Again") : String(localized: "Use Touch ID or Mac Password"))
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    HStack(spacing: 28) {
                        if !macLocked {
                            Button("Manage Connection") {
                                NotificationCenter.default.post(name: .manageConnection, object: nil)
                            }
                        }
                        Button("Stop Mirroring") { [weak self] in self?.close() }
                            .foregroundStyle(.red.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                    .font(.callout)
                }
            }
            .padding(24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(WindowHandle())
        })
        host.sizingOptions = []
        contentView = host
    }

    /// Resizes from the frame's side or bottom border, keeping the opposite edges in place.
    func resize(from start: CGRect, left: Bool, right: Bool, bottom: Bool, by delta: CGPoint) {
        var proposed = start.size
        if left { proposed.width -= delta.x }
        if right { proposed.width += delta.x }
        if bottom { proposed.height -= delta.y }
        restoredFrame = nil
        let size = layout.resize(from: start.size, to: proposed, in: area.size)
        let x = left ? start.maxX - size.width : right ? start.minX : (start.midX - size.width / 2).rounded()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        setFrame(CGRect(x: x, y: start.maxY - size.height, width: size.width, height: size.height), display: true)
        CATransaction.commit()
    }

    func finishResize() {
        invalidateShadow()
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: Self.placementKey)
    }

    func finishDrag() {
        setFrameOrigin(CGPoint(x: max(area.minX, min(frame.minX, area.maxX - frame.width)),
                               y: max(area.minY, min(frame.minY, area.maxY - frame.height))))
    }

    private var area: CGRect { screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? frame }

    /// Setup and pause pages are laid out for a portrait phone; the mirror refits to the video when it returns.
    private func upright() {
        guard layout.video.width > layout.video.height else { return }
        let edge = PhoneLayout.longEdge(of: frame.size)
        layout = PhoneLayout(video: CGSize(width: layout.video.height, height: layout.video.width))
        apply(center: CGPoint(x: frame.midX, y: frame.midY), edge: edge)
    }

    var pinned: Bool {
        get { level == .floating }
        set {
            level = newValue ? .floating : .normal
            UserDefaults.standard.set(newValue, forKey: Self.pinnedKey)
        }
    }

    func fit(video: CGSize) {
        guard layout.video != video else { return }
        let edge = PhoneLayout.longEdge(of: frame.size)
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
                  edge: PhoneLayout.longEdge(of: saved.size))
        } else {
            restoredFrame = frame
            apply(center: CGPoint(x: frame.midX, y: frame.midY), edge: .infinity)
        }
    }

    func windowWillResize(_ sender: NSWindow, to proposed: NSSize) -> NSSize {
        restoredFrame = nil
        return layout.resize(from: frame.size, to: proposed, in: area.size)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: Self.placementKey)
    }

    func windowWillClose(_ notification: Notification) {
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: Self.placementKey)
        endSession()
    }

    // A borderless window has no close button for the standard Close command to press.
    override func performClose(_ sender: Any?) { close() }
}

@MainActor struct PhoneActions {
    private weak var owner: PhoneWindow?
    private let generation: UUID?

    init(window: PhoneWindow?) {
        owner = window
        generation = window?.generation
    }

    // A cancelled stream can still deliver events after a manual restart.
    var window: PhoneWindow? {
        guard let generation, owner?.generation == generation else { return nil }
        return owner
    }

    func pauseForPhone(_ reason: String) {
        window?.pauseForPhone(reason)
    }
}

/// The side and bottom borders resize the window. The system's own resize band is only a few
/// points wide, and over the transparent border it lets clicks fall through to the desktop.
private struct ResizeHandle: NSViewRepresentable {
    final class Handle: NSView {
        private var start: (mouse: CGPoint, frame: CGRect, left: Bool, right: Bool, bottom: Bool)?

        override var isFlipped: Bool { false }

        override func viewDidMoveToWindow() {
            wantsLayer = true
            // Nearly clear pixels still belong to the window, so the border catches the pointer.
            layer?.backgroundColor = NSColor.black.withAlphaComponent(0.01).cgColor
        }

        override func resetCursorRects() {
            let side = PhoneLayout.side
            addCursorRect(CGRect(x: 0, y: side, width: side, height: bounds.height - side), cursor: .resizeLeftRight)
            addCursorRect(CGRect(x: bounds.width - side, y: side, width: side, height: bounds.height - side),
                          cursor: .resizeLeftRight)
            addCursorRect(CGRect(x: 0, y: 0, width: bounds.width, height: side), cursor: .resizeUpDown)
        }

        override func mouseDown(with event: NSEvent) {
            guard let phone = window as? PhoneWindow else { return }
            let point = convert(event.locationInWindow, from: nil)
            let side = PhoneLayout.side
            start = (NSEvent.mouseLocation, phone.frame,
                     point.x < side, point.x > bounds.width - side, point.y < side)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start, let phone = window as? PhoneWindow else { return }
            let mouse = NSEvent.mouseLocation
            phone.resize(from: start.frame, left: start.left, right: start.right, bottom: start.bottom,
                         by: CGPoint(x: mouse.x - start.mouse.x, y: mouse.y - start.mouse.y))
        }

        override func mouseUp(with event: NSEvent) {
            if start != nil { (window as? PhoneWindow)?.finishResize() }
            start = nil
        }
    }

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}
}

struct WindowHandle: NSViewRepresentable {
    final class Handle: NSView {
        private var dragStart: (mouse: CGPoint, origin: CGPoint)?

        override func mouseDown(with event: NSEvent) {
            guard let phone = (window?.parent ?? window) as? PhoneWindow else { return }
            if event.clickCount == 2 { phone.zoom(nil) }
            else { dragStart = (NSEvent.mouseLocation, phone.frame.origin) }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start = dragStart, let phone = (window?.parent ?? window) as? PhoneWindow else { return }
            let current = NSEvent.mouseLocation
            phone.setFrameOrigin(CGPoint(x: start.origin.x + current.x - start.mouse.x,
                                         y: start.origin.y + current.y - start.mouse.y))
        }

        override func mouseUp(with event: NSEvent) {
            dragStart = nil
            ((window?.parent ?? window) as? PhoneWindow)?.finishDrag()
        }
    }

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}
}
