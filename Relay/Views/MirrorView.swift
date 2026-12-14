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
    @State private var keyguardLocked = false
    @State private var screenOff = false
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
        .task(id: channel.map(ObjectIdentifier.init)) {
            guard let connection = channel else { return }
            let bridge = Bridge()
            while !Task.isCancelled && !MirrorPrivacy.shared.paused {
                let state = await PhonePower.read(device: connection.device, using: bridge)
                guard !Task.isCancelled, connection === channel else { return }
                power = state.power
                keyguardLocked = state.keyguardLocked
                try? await Task.sleep(for: state.power == .asleep ? .milliseconds(800) : .seconds(3))
            }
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
                guard !Task.isCancelled else { return }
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
                ProgressView(reconnecting ? "连接中断，正在重新寻找手机…" : "正在连接手机…")
            }
        }
        .overlay(alignment: .top) {
            if ready && power == .awake && keyguardLocked {
                Text("若解锁界面黑屏，请在手机上解锁")
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 10)
                    .padding(.top, 40)
                    .allowsHitTesting(false)
            }
        }
    }

    private func pause(_ reason: String) {
        let connection = channel
        resetDisplay()
        phone.pauseForPhone(reason)
        connection?.stop()
    }

    private func wakePhone() {
        guard !MirrorPrivacy.shared.paused else { return }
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
            Button("唤醒手机", systemImage: "sunrise", action: wakePhone)
                .disabled(channel == nil)
                .labelStyle(.iconOnly)
                .help("唤醒休眠中的手机，不会解锁")
            Button(screenOff ? "切回手机" : "手机息屏", systemImage: screenOff ? "iphone" : "moon") {
                if screenOff {
                    pause("已切回手机。")
                } else {
                    channel?.send(Control.displayPower(on: false))
                    screenOff = true
                }
            }
            .disabled(!ready || channel == nil)
            .labelStyle(.iconOnly)
            .help(screenOff ? "暂停镜像并切回手机" : "关闭手机屏幕并保留镜像")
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
                    .padding(.horizontal, 96)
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
        keyguardLocked = false
        ready = false
        channel = nil
        screenOff = false
        audioAvailable = nil
        screen.layer.isHidden = true
        screen.layer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
    }

    @MainActor private func render(_ packet: VideoStream.Packet) throws {
        guard !Task.isCancelled, !MirrorPrivacy.shared.paused, phone.window != nil else { throw CancellationError() }
        let renderer = screen.layer.sampleBufferRenderer
        switch packet {
        case .reconnecting:
            resetDisplay()
            reconnecting = true
        case .audioAvailable(let available):
            audioAvailable = available
        case .clipboard(let text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        case .control(let connection):
            channel = connection
        case .size(let width, let height):
            guard width > 0, height > 0 else { throw Bridge.Failure("视频尺寸无效。") }
            size = CGSize(width: width, height: height)
            phone.window?.fit(video: size)
        case .configuration(let bytes):
            renderer.flush()
            try screen.decoder.configure(bytes)
        case .frame(let bytes):
            if renderer.status == .failed { throw Bridge.Failure("视频解码失败，请重试。") }
            renderer.enqueue(try screen.decoder.sample(bytes))
            if !ready {
                screen.layer.isHidden = false
                ready = true
                if options.screenOff {
                    channel?.send(Control.displayPower(on: false))
                    screenOff = true
                }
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
