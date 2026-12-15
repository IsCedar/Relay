import SwiftUI
import Combine
import LocalAuthentication
import LocalAuthenticationEmbeddedUI

struct PhoneLayout {
    static let bezel: CGFloat = 6
    /// Phone window height until the user resizes one.
    static func defaultHeight(in area: CGRect) -> CGFloat { min(780, area.height - 60).rounded() }
    let video: CGSize

    static func controlsFrame(for phone: CGRect, in area: CGRect) -> CGRect {
        let width = min(phone.width, 420)
        let height: CGFloat = 34
        let above = phone.maxY + 5
        let y = above + height <= area.maxY ? above : min(phone.maxY, area.maxY) - height - 9
        return CGRect(x: (phone.midX - width / 2).rounded(), y: y, width: width, height: height)
    }

    func size(in available: CGSize, longEdge: CGFloat = .infinity) -> CGSize {
        let border = 2 * Self.bezel
        let scale = min((available.width - border) / video.width,
                        (available.height - border) / video.height,
                        longEdge / max(video.width, video.height))
        return CGSize(width: (video.width * scale).rounded() + border,
                      height: (video.height * scale).rounded() + border)
    }

    func resize(from current: CGSize, to proposed: CGSize, in available: CGSize) -> CGSize {
        let widthDriven = abs(proposed.width - current.width) >= abs(proposed.height - current.height)
        let scale = widthDriven ? (proposed.width - 2 * Self.bezel) / video.width
            : (proposed.height - 2 * Self.bezel) / video.height
        let minimum = 1 / min(video.width, video.height)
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

/// The phone-shaped bezel shared by the setup window and the mirror window.
struct PhoneFrame<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { proxy in
            let radius = max(PhoneLayout.bezel, min(proxy.size.width, proxy.size.height) * 0.085)
            let outer = RoundedRectangle(cornerRadius: radius, style: .continuous)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: radius - PhoneLayout.bezel, style: .continuous))
                .padding(PhoneLayout.bezel)
                .background(.black, in: outer)
                .overlay {
                    outer.strokeBorder(LinearGradient(
                        colors: [.white.opacity(0.65), .gray.opacity(0.4), .black, .gray],
                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2)
                        .allowsHitTesting(false)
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
    private var authContext: LAContext?
    private var onStop: (() -> Void)?
    private var layout = PhoneLayout(video: CGSize(width: 9, height: 20))
    private var restoredFrame: CGRect?
    private static let placementKey = "phone.frame"
    private let controls = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
    private var hiding: Task<Void, Never>?
    private var showingControls = false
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
        let border = 2 * PhoneLayout.bezel
        if !saved.isEmpty {
            layout = PhoneLayout(video: CGSize(width: saved.width - border, height: saved.height - border))
        }
        let anchor = saved.isEmpty ? area : saved
        let edge = (saved.isEmpty ? PhoneLayout.defaultHeight(in: area) : max(saved.width, saved.height)) - border
        let initial = layout.frame(centeredAt: CGPoint(x: anchor.midX, y: anchor.midY), in: area, longEdge: edge)
        super.init(contentRect: initial, styleMask: [.borderless, .resizable, .miniaturizable, .closable],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        title = "Relay"
        controls.isReleasedWhenClosed = false
        controls.backgroundColor = .clear
        controls.isOpaque = false
        controls.hasShadow = true
        controls.hidesOnDeactivate = false
        delegate = self
        setFrame(initial, display: false)
        let host = NSHostingView(rootView: PhoneFrame {
            DesignScaled { ConnectionView(host: self) }.background(WindowHandle())
        })
        host.sizingOptions = []
        setup = host
        contentView = host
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
        authContext?.invalidate()
        authContext = nil
        detachControls()
        controls.contentView = nil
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
        authContext?.invalidate()
        authContext = nil
        generation = nil
        observation = nil
        makeMirror = nil
        phonePauseReason = nil
        title = "Relay"
        detachControls()
        controls.contentView = nil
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
    private func authenticate(_ context: LAContext, policy: LAPolicy) {
        context.evaluatePolicy(policy, localizedReason: "在 Mac 上继续使用手机") { success, _ in
            Task { @MainActor [weak self] in
                guard success, let self, self.phonePauseReason != nil, self.makeMirror != nil else { return }
                self.privacy.recheck()
                guard !self.privacy.paused else { return }
                self.authContext?.invalidate()
                self.authContext = nil
                self.phonePauseReason = nil
                UserDefaults.standard.set(false, forKey: Self.handoffPendingKey)
                self.showMirror()
            }
        }
    }

    private func showPrivacyScreen(macLocked: Bool) {
        generation = nil
        contentView?.isHidden = true
        detachControls()
        controls.contentView = nil
        contentView = nil
        authContext?.invalidate()
        authContext = nil
        if !macLocked {
            let context = LAContext()
            var error: NSError?
            if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
                authContext = context
            }
        }
        let biometric = authContext
        let detail = macLocked
            ? (phonePauseReason == nil ? "解锁 Mac 后将自动恢复镜像。" : "请先解锁 Mac。")
            : (phonePauseReason ?? "") + "验证 Mac 的指纹或密码即可继续镜像。"
        let host = NSHostingView(rootView: PhoneFrame { DesignScaled {
            GuideLayout(title: macLocked ? "镜像已暂停" : "正在手机上使用", detail: detail) {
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
                    if let biometric {
                        HStack(spacing: 10) {
                            TouchIDView(context: biometric).frame(width: 44, height: 44)
                            Text("用 Touch ID 回到 Mac")
                        }
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    }
                    Button { [weak self] in
                        if macLocked {
                            self?.privacy.recheck()
                        } else {
                            self?.authenticate(LAContext(), policy: .deviceOwnerAuthentication)
                        }
                    } label: {
                        Text(macLocked ? "重新检查" : biometric == nil ? "继续镜像" : "使用密码")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    HStack(spacing: 28) {
                        if !macLocked {
                            Button("管理连接") {
                                NotificationCenter.default.post(name: .manageConnection, object: nil)
                            }
                        }
                        Button("停止镜像") { [weak self] in self?.close() }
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
        // The embedded view must exist before evaluation, or the system shows its own sheet.
        if let biometric { authenticate(biometric, policy: .deviceOwnerAuthenticationWithBiometrics) }
    }

    func updateControls(_ view: AnyView) {
        if let host = controls.contentView as? NSHostingView<AnyView> {
            host.rootView = view
        } else {
            let host = NSHostingView(rootView: view)
            host.sizingOptions = []
            controls.contentView = host
        }
    }

    func hover(_ inside: Bool) {
        guard generation != nil else { return }
        hiding?.cancel()
        if inside {
            guard !showingControls, isVisible, !isMiniaturized else { return }
            showingControls = true
            positionControls()
            if controls.parent == nil {
                controls.alphaValue = 0
                addChildWindow(controls, ordered: .above)
                controls.orderFront(nil)
            }
            NSAnimationContext.runAnimationGroup {
                $0.duration = 0.14
                controls.animator().alphaValue = 1
            }
        } else if showingControls {
            hiding = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(420))
                guard !Task.isCancelled, let self else { return }
                guard !controls.frame.contains(NSEvent.mouseLocation) else { return }
                showingControls = false
                await NSAnimationContext.runAnimationGroup {
                    $0.duration = 0.14
                    controls.animator().alphaValue = 0
                }
                if !Task.isCancelled && !showingControls { detachControls() }
            }
        }
    }

    private func positionControls() {
        controls.setFrame(PhoneLayout.controlsFrame(for: frame, in: area), display: true)
    }

    private func detachControls() {
        showingControls = false
        hiding?.cancel()
        if controls.parent != nil { removeChildWindow(controls) }
        controls.orderOut(nil)
    }

    func finishDrag() {
        setFrameOrigin(CGPoint(x: max(area.minX, min(frame.minX, area.maxX - frame.width)),
                               y: max(area.minY, min(frame.minY, area.maxY - frame.height))))
        positionControls()
        hover(controls.frame.contains(NSEvent.mouseLocation))
    }

    func windowDidResize(_ notification: Notification) {
        if showingControls { positionControls() }
    }

    func windowWillMiniaturize(_ notification: Notification) { detachControls() }

    private var area: CGRect { screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? frame }

    func fit(video: CGSize) {
        guard layout.video != video else { return }
        let edge = max(frame.width, frame.height) - 2 * PhoneLayout.bezel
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
                  edge: max(saved.width, saved.height) - 2 * PhoneLayout.bezel)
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

private struct TouchIDView: NSViewRepresentable {
    let context: LAContext
    func makeNSView(context: Context) -> LAAuthenticationView { LAAuthenticationView(context: self.context) }
    func updateNSView(_ view: LAAuthenticationView, context: Context) {}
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
