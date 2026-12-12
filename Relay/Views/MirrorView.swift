import SwiftUI
import AVFoundation

struct MirrorView: View {
    let device: String
    let serial: String
    let options: VideoStream.Options
    let stop: () -> Void
    @State private var screen = Screen()
    @State private var size = CGSize(width: 9, height: 19.5)
    @State private var channel: ControlChannel?
    @State private var screenOff = false
    @State private var audioAvailable: Bool?
    @State private var reconnecting = false
    @State private var ready = false
    @State private var errorText: String?
    @State private var attempt = 0
    @State private var installed = FileManager.default.fileExists(atPath: VideoStream.server.path)

    var body: some View {
        ZStack {
            Color.black
            Display(screen: screen, channel: ready ? channel : nil, video: size)
            if let errorText {
                VStack {
                    Text(errorText).multilineTextAlignment(.center)
                    Button("重试") { attempt += 1 }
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
            } else if !ready {
                ProgressView(reconnecting ? "连接中断，正在重新寻找手机…" : "正在连接手机…")
            }
        }
        .environment(\.colorScheme, .dark)
        .aspectRatio(size, contentMode: .fit)
        .frame(minWidth: 300, idealWidth: size.width > size.height ? 820 : 360, maxWidth: .infinity,
               minHeight: 250, idealHeight: size.width > size.height ? 380 : 760, maxHeight: .infinity)
        .background(.black)
        .toolbar {
            Button(screenOff ? "点亮手机" : "手机息屏", systemImage: screenOff ? "sun.max" : "moon") {
                channel?.send(Control.displayPower(on: screenOff))
                screenOff.toggle()
            }
            .disabled(!ready || channel == nil)
            .help(screenOff ? "点亮手机屏幕" : "关闭手机屏幕并保留镜像")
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
                SettingsLink { Text("滚动设置…") }
                Text("中文输入和 ⌘V 会替换手机剪贴板")
            } label: {
                Label("手机操作", systemImage: "ellipsis.circle")
            }
            .disabled(!ready || channel == nil)
            Button("停止镜像", systemImage: "stop.circle", action: stop)
        }
        .task(id: attempt) {
            ready = false
            errorText = nil
            guard installed else { return }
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

    private func resetDisplay() {
        ready = false
        channel = nil
        screenOff = false
        audioAvailable = nil
        screen.layer.sampleBufferRenderer.flush()
    }

    @MainActor private func render(_ packet: VideoStream.Packet) throws {
        let renderer = screen.layer.sampleBufferRenderer
        switch packet {
        case .reconnecting:
            resetDisplay()
            reconnecting = true
        case .audioAvailable(let available):
            audioAvailable = available
        case .clipboard(let text):
            guard !Task.isCancelled else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        case .control(let connection):
            channel = connection
        case .size(let width, let height):
            guard width > 0, height > 0 else { throw Bridge.Failure("视频尺寸无效。") }
            size = CGSize(width: width, height: height)
        case .configuration(let bytes):
            renderer.flush()
            try screen.decoder.configure(bytes)
        case .frame(let bytes):
            if renderer.status == .failed { throw Bridge.Failure("视频解码失败，请重试。") }
            renderer.enqueue(try screen.decoder.sample(bytes))
            if !ready { ready = true }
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
        view.verticalSensitivity = preferences.sensitivity
    }
}
