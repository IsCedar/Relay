import SwiftUI
import AVFoundation

struct MirrorView: View {
    let device: String
    let serial: String
    let options: VideoStream.Options
    let phone: PhoneActions
    @State private var hovering = false
    @State private var pointerAtTop = false
    @State private var screen = Screen()
    @State private var size = CGSize(width: 9, height: 20)
    @State private var channel: ControlChannel?
    @State private var power = PhonePower.unknown
    @State private var lastConfirmation: ContinuousClock.Instant?
    @State private var audioAvailable: Bool?
    @State private var reconnecting = false
    @State private var ready = false
    @State private var errorText: String?
    @State private var attempt = 0
    @State private var installed = FileManager.default.fileExists(atPath: VideoStream.server.path)

    var body: some View {
        GeometryReader { proxy in
            let radius = max(PhoneLayout.bezel, min(proxy.size.width, proxy.size.height) * 0.085)
            let outer = RoundedRectangle(cornerRadius: radius, style: .continuous)
            display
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
        .background(ControlHost(phone: phone, content: AnyView(controls)))
        .onContinuousHover { phase in
            let atTop: Bool
            switch phase {
            case .active(let location): atTop = location.y < 24
            case .ended: atTop = false
            }
            if atTop != pointerAtTop {
                pointerAtTop = atTop
                phone.window?.hover(atTop)
            }
        }
        .environment(\.colorScheme, .dark)
        .task(id: monitoredChannel) {
            guard panelConfirmed, let connection = channel else { return }
            while !Task.isCancelled {
                // Separate bridges let both queries run at once inside the watchdog window.
                async let panelReading = PhysicalDisplay.read(device: connection.device, using: Bridge())
                async let stateReading = PhonePower.read(device: connection.device, using: Bridge())
                let (panel, state) = await (panelReading, stateReading)
                guard !Task.isCancelled, channel === connection else { return }
                if panel == .unknown || state.power == .unknown {
                    pause("无法确认手机状态。")
                    return
                }
                // The power key sleeps and locks Android while the panel is already off.
                if state.power == .asleep || state.keyguardLocked {
                    pause("手机已锁定，请先在手机上解锁。")
                    return
                }
                if panel != .off {
                    pause("手机正在使用中。")
                    return
                }
                lastConfirmation = .now
                try? await Task.sleep(for: .milliseconds(650))
            }
        }
        .task(id: monitoredChannel) {
            guard panelConfirmed, let connection = channel else { return }
            while !Task.isCancelled {
                if await VolumeHandoff.waitForDoublePress(device: connection.device) {
                    guard !Task.isCancelled, channel === connection else { return }
                    pause("已切回手机。")
                    return
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .task(id: lastConfirmation) {
            guard let deadline = lastConfirmation, let connection = channel else { return }
            do { try await Task.sleep(until: deadline + .seconds(2), clock: .continuous) }
            catch { return }
            guard !Task.isCancelled, channel === connection,
                  lastConfirmation == deadline else { return }
            pause("手机屏幕状态检查超时。")
        }
        .task(id: attempt) {
            ready = false
            errorText = nil
            guard installed, !MirrorPrivacy.shared.paused, MirrorShutdown.shared.begin() else { return }
            defer { MirrorShutdown.shared.end() }
            reconnecting = false
            do {
                try await VideoStream.mirror(device: device, serial: serial, options: options) { packet in
                    try Task.checkCancellation()
                    try await render(packet)
                }
            } catch {
                guard !Task.isCancelled, phone.window != nil else { return }
                resetDisplay()
                errorText = error.localizedDescription
            }
        }
    }

    private var display: some View {
        ZStack {
            Color.black
            Display(screen: screen, channel: ready && power != .asleep ? channel : nil, video: size)
            if let errorText {
                VStack {
                    Text(errorText).multilineTextAlignment(.center)
                    Button("重试") { attempt += 1 }
                    Button("连接帮助") { NotificationCenter.default.post(name: .manageConnection, object: nil) }
                }.padding()
            } else if !installed {
                VStack(spacing: 12) {
                    Text("镜像需要 scrcpy-server 4.0")
                    Button("从 GitHub 下载并校验") {
                        Task {
                            do {
                                try await VideoStream.install()
                                installed = true
                                attempt += 1
                            } catch { errorText = error.localizedDescription }
                        }
                    }
                }
            } else if power == .asleep {
                Button(action: wakePhone) {
                    VStack(spacing: 14) {
                        Image(systemName: "moon.zzz.fill").font(.largeTitle)
                        Text("手机已休眠").font(.headline)
                        Text("点击唤醒手机").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.black)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else if !ready {
                ProgressView(connectionMessage)
            }
        }
    }

    private var panelConfirmed: Bool { lastConfirmation != nil }

    private var monitoredChannel: ObjectIdentifier? {
        panelConfirmed ? channel.map(ObjectIdentifier.init) : nil
    }

    private var connectionMessage: String {
        if channel != nil && !panelConfirmed { return "正在确认手机已息屏…" }
        return reconnecting ? "连接中断，正在重新寻找手机…" : "正在连接手机…"
    }

    private func pause(_ reason: String) {
        let connection = channel
        resetDisplay()
        phone.pauseForPhone(reason)
        connection?.stop()
    }

    // VideoStream waits for this callback before starting audio, clipboard or video delivery.
    private func prepare(_ connection: ControlChannel) async throws {
        channel = connection
        let bridge = Bridge()
        while true {
            let state = await PhonePower.read(device: connection.device, using: bridge)
            try checkSession(connection)
            let wasAsleep = power == .asleep
            power = state.power
            if power == .unknown {
                pause("无法确认手机电源状态。")
                throw CancellationError()
            }
            if power == .awake {
                if state.keyguardLocked {
                    pause("手机已锁定，请先在手机上解锁。")
                    throw CancellationError()
                }
                if wasAsleep {
                    pause("手机已唤醒。")
                    throw CancellationError()
                }
                break
            }
            try await Task.sleep(for: .milliseconds(800))
        }

        connection.send(Control.displayPower(on: false))
        for _ in 0..<8 {
            try await Task.sleep(for: .milliseconds(150))
            try checkSession(connection)
            let panel = await PhysicalDisplay.read(device: connection.device, using: bridge)
            try checkSession(connection)
            if panel == .off {
                lastConfirmation = .now
                return
            }
            if panel != .on { break }
        }
        pause("未能确认手机实体屏已关闭。")
        throw CancellationError()
    }

    private func checkSession(_ connection: ControlChannel) throws {
        guard !Task.isCancelled, !MirrorPrivacy.shared.paused, phone.window != nil,
              channel === connection else { throw CancellationError() }
    }

    private func wakePhone() {
        guard !MirrorPrivacy.shared.paused, !panelConfirmed, power == .asleep else { return }
        channel?.send(Control.key(.wakeUp))
    }

    private var controls: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                trafficLight(.red, "xmark", "停止镜像") { phone.window?.close() }
                trafficLight(.yellow, "minus", "最小化") { phone.window?.miniaturize(nil) }
                trafficLight(.green, "plus", "适应桌面") { phone.window?.zoom(nil) }
            }
            .onHover { hovering = $0 }
            Spacer(minLength: 0)
            Button("切回手机", systemImage: "iphone") {
                pause("已切回手机。")
            }
            .disabled(!panelConfirmed)
            .labelStyle(.iconOnly)
            .help("暂停镜像并切回手机，也可在手机上连按两下音量键")
            Menu {
                if options.audio {
                    Text(audioAvailable.map { $0 ? "音频正在 Mac 播放" : "手机音频不可用" } ?? "正在连接音频…")
                }
                Button("复制所选文本到 Mac    ⌘C") { channel?.send(Control.copySelection) }
                Divider()
                Button("桌面    ⌘1") { channel?.send(Control.key(.home)) }
                Button("最近任务    ⌘2") { channel?.send(Control.key(.recent)) }
                Button("返回    ⌘3") { channel?.send(Control.key(.back)) }
                Divider()
                SettingsLink { Text("设置…") }
                Text("中文输入和 ⌘V 会替换手机剪贴板")
            } label: {
                Label("手机操作", systemImage: "ellipsis.circle")
            }
            .disabled(!ready || channel == nil)
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .labelStyle(.iconOnly)
            .fixedSize()
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 13)
        .frame(height: 34)
        .onHover { phone.window?.hover($0) }
        .background {
            ZStack {
                Capsule().fill(Color(white: 0.13))
                Capsule().strokeBorder(.white.opacity(0.18))
                Text(phone.window?.title ?? "Relay")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 78)
                WindowHandle()
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private func trafficLight(_ color: Color, _ symbol: String, _ label: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle().fill(color)
                .frame(width: 12, height: 12)
                .overlay {
                    if hovering {
                        Image(systemName: symbol).font(.system(size: 8, weight: .bold)).foregroundStyle(.black.opacity(0.7))
                    }
                }
        }
        .help(label)
        .accessibilityLabel(label)
    }

    private func resetDisplay() {
        power = .unknown
        lastConfirmation = nil
        ready = false
        channel = nil
        audioAvailable = nil
        screen.layer.isHidden = true
        screen.layer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
    }

    @MainActor private func render(_ packet: VideoStream.Packet) async throws {
        guard !Task.isCancelled, !MirrorPrivacy.shared.paused, phone.window != nil else { throw CancellationError() }
        let renderer = screen.layer.sampleBufferRenderer
        switch packet {
        case .reconnecting:
            if panelConfirmed {
                pause("与手机的连接已中断。")
                throw CancellationError()
            }
            resetDisplay()
            reconnecting = true
        case .audioAvailable(let available):
            audioAvailable = available
        case .clipboard(let text):
            guard panelConfirmed else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        case .control(let connection):
            try await prepare(connection)
        case .size(let width, let height):
            guard width > 0, height > 0 else { throw Bridge.Failure("视频尺寸无效。") }
            size = CGSize(width: width, height: height)
            phone.window?.fit(video: size)
        case .configuration(let bytes):
            renderer.flush()
            try screen.decoder.configure(bytes)
        case .frame(let bytes):
            guard panelConfirmed else { throw CancellationError() }
            if renderer.status == .failed { throw Bridge.Failure("视频解码失败，请重试。") }
            renderer.enqueue(try screen.decoder.sample(bytes))
            if !ready {
                screen.layer.isHidden = false
                ready = true
            }
        }
    }
}

@MainActor private final class Screen {
    let layer = AVSampleBufferDisplayLayer()
    var decoder = H264()
}

private struct Display: NSViewRepresentable {
    let screen: Screen
    let channel: ControlChannel?
    let video: CGSize
    var preferences = ScrollPreferences()

    func makeNSView(context: Context) -> InputView {
        let view = InputView()
        screen.layer.videoGravity = .resizeAspect
        view.layer = screen.layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: InputView, context: Context) {
        view.channel = channel
        view.video = video
        view.reverseHorizontal = preferences.reverseHorizontal
        view.contentFollowsFingers = preferences.contentFollowsFingers
    }
}

private struct ControlHost: NSViewRepresentable {
    let phone: PhoneActions
    let content: AnyView

    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        phone.window?.updateControls(content)
    }
}
