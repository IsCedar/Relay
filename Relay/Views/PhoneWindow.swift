import SwiftUI
import Combine
import LocalAuthentication

struct PhoneLayout {
    static let bezel: CGFloat = 6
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
    private let privacy = MirrorPrivacy.shared
    private var observation: AnyCancellable?
    private var makeMirror: (() -> MirrorView)?
    fileprivate private(set) var generation: UUID?
    private var phonePauseReason: String?
    private var onStop: (() -> Void)?
    private var layout = PhoneLayout(video: CGSize(width: 9, height: 20))
    private var restoredFrame: CGRect?
    private let placementKey: String
    private let controls = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
    private var hiding: Task<Void, Never>?
    private var showingControls = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    init(connection: NSWindow?, device: String, serial: String, model: String,
         options: VideoStream.Options, onStop: @escaping () -> Void) {
        self.onStop = onStop
        placementKey = "phone.frame." + serial
        let saved = UserDefaults.standard.string(forKey: placementKey).map(NSRectFromString) ?? .zero
        let display = NSScreen.screens.first { !$0.frame.intersection(saved).isEmpty } ?? connection?.screen ?? NSScreen.main
        let area = display?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1024, height: 768)
        let anchor = saved.isEmpty ? connection?.frame ?? area : saved
        let center = CGPoint(x: anchor.midX, y: anchor.midY)
        let edge = saved.isEmpty ? 800 : max(saved.width, saved.height) - 2 * PhoneLayout.bezel
        let initial = layout.frame(centeredAt: center, in: area, longEdge: edge)
        super.init(contentRect: initial, styleMask: [.borderless, .resizable, .miniaturizable, .closable],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        title = Device.displayName(model)
        controls.isReleasedWhenClosed = false
        controls.backgroundColor = .clear
        controls.isOpaque = false
        controls.hasShadow = true
        controls.hidesOnDeactivate = false
        delegate = self
        makeMirror = { [weak self] in
            MirrorView(device: device, serial: serial, options: options, phone: PhoneActions(window: self))
        }
        setFrame(initial, display: false)
        privacy.recheck()
        observation = privacy.$paused.removeDuplicates().sink { [weak self] paused in
            guard let self else { return }
            if paused || phonePauseReason != nil {
                showPrivacyScreen(macLocked: paused)
            } else {
                showMirror()
            }
        }
    }

    private func showMirror() {
        guard let makeMirror, generation == nil, phonePauseReason == nil else { return }
        generation = UUID()
        let host = NSHostingView(rootView: makeMirror())
        host.sizingOptions = []
        contentView = host
    }

    func pauseForPhone(_ reason: String) {
        guard generation != nil else { return }
        phonePauseReason = reason
        showPrivacyScreen(macLocked: privacy.paused)
    }

    private func resumeFromPhone() {
        guard phonePauseReason != nil, makeMirror != nil else { return }
        // The phone stays unlocked while handed back, so taking it over again needs the Mac owner.
        LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "在 Mac 上继续使用手机") { success, _ in
            Task { @MainActor [weak self] in
                guard success, let self, self.phonePauseReason != nil else { return }
                self.privacy.recheck()
                guard !self.privacy.paused else { return }
                self.phonePauseReason = nil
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
        let reason = macLocked ? (phonePauseReason == nil ? "解锁 Mac 后将自动恢复" : "请先解锁 Mac") : phonePauseReason
        let host = NSHostingView(rootView: VStack(spacing: 10) {
            VStack(spacing: 8) {
                Image(systemName: macLocked ? "lock.fill" : "iphone").font(.title)
                Text(macLocked ? "镜像已暂停" : "正在手机上使用").font(.headline)
                Text(reason ?? "")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .allowsHitTesting(false)
            if macLocked {
                Button("重新检查") { [weak self] in self?.privacy.recheck() }
            } else {
                Button("继续镜像") { [weak self] in self?.resumeFromPhone() }
                    .buttonStyle(.borderedProminent)
                Button("管理连接") {
                    NotificationCenter.default.post(name: .manageConnection, object: nil)
                }
            }
            Button("停止镜像") { [weak self] in self?.close() }
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WindowHandle())
        .background(.black, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .environment(\.colorScheme, .dark))
        host.sizingOptions = []
        contentView = host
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

    func present() {
        makeKeyAndOrderFront(nil)
    }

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

    func windowWillClose(_ notification: Notification) {
        generation = nil
        observation = nil
        makeMirror = nil
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: placementKey)
        detachControls()
        controls.contentView = nil
        contentView = nil
        onStop?()
        onStop = nil
    }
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
