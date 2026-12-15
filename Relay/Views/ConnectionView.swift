import LocalAuthentication
import SwiftUI

@MainActor final class ReopenRequest {
    static let notification = Notification.Name("Relay.reopen")
    var handled = false
}

struct ConnectionView: View {
    private enum Step { case launch, welcome, debugging, usb, handoff, wireless, manage, mirroring, idle }

    @State private var step = Step.launch
    @State private var anchor = NSView()
    @State private var manual = false
    @State private var confirmForget = false
    @AppStorage("mirror.autoConnect") private var autoConnect = true
    @AppStorage("phone") private var serial = ""
    @AppStorage("model") private var model = ""
    @State private var devices: [Device] = []
    @State private var wireless: String?
    @State private var address = ""
    @State private var code = ""
    @State private var pairing = false
    @State private var message = ""
    @State private var busy = false
    @State private var connecting = false
    @State private var verifying = false
    @AppStorage(PhoneWindow.handoffPendingKey) private var handoffPending = false
    @State private var retryAfter = Date.distantPast
    @State private var bridge = Bridge()

    @AppStorage("mirror.audio") private var audio = true
    @AppStorage("mirror.clipboard") private var clipboard = false
    @State private var mirror: PhoneWindow?

    private var wired: Bool {
        devices.contains { $0.usb && $0.id == serial && $0.state == "device" }
    }

    private var name: String { Device.displayName(model) }

    private func startMirror() {
        guard let host = anchor.window else { return }
        if let mirror {
            reveal(mirror, from: host)
            return
        }
        guard !serial.isEmpty, !verifying else { return }
        let device = wired ? serial : (wireless ?? serial)
        guard handoffPending else { open(device, from: host); return }
        verifying = true
        Task {
            defer { verifying = false }
            let state = await PhonePower.read(device: device, using: bridge)
            // A locked phone has to be unlocked on the phone itself, which already proves its owner has it.
            if state.power != .asleep && !state.keyguardLocked {
                let approved = try? await LAContext().evaluatePolicy(
                    .deviceOwnerAuthentication, localizedReason: "在 Mac 上继续使用手机")
                guard approved == true else {
                    if step == .launch { step = .manage }
                    return
                }
            }
            handoffPending = false
            if mirror == nil { open(device, from: host) }
        }
    }

    private func open(_ device: String, from host: NSWindow) {
        clearFields()
        pairing = false
        manual = false
        let window = PhoneWindow(connection: host, device: device, serial: serial, model: model,
                                 options: .init(audio: audio, clipboard: clipboard)) {
            if let frame = mirror?.frame { (host as? SetupWindow)?.center(on: frame) }
            mirror = nil
            step = .idle
        }
        mirror = window
        step = .mirroring
        host.orderOut(nil)
        window.present()
    }

    private func reveal(_ mirror: PhoneWindow, from host: NSWindow) {
        step = .mirroring
        host.orderOut(nil)
        bringForward(mirror)
    }

    private func bringForward(_ window: NSWindow) {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    private func reopen(_ request: ReopenRequest) {
        guard let host = anchor.window, !request.handled else { return }
        request.handled = true
        if let mirror {
            reveal(mirror, from: host)
        } else if step == .idle && autoConnect && !serial.isEmpty {
            startMirror()
        } else {
            if step == .idle { step = serial.isEmpty ? .welcome : .manage }
            bringForward(host)
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            switch step {
            case .idle:
                EmptyView()
            case .launch, .mirroring:
                ProgressView("正在连接 \(name)…")
            case .welcome:
                GuideView(page: .welcome) { next(.debugging) }
            case .debugging:
                GuideView(page: .debugging) { next(.usb) }
            case .usb:
                GuideView(page: .cable) { usbSetup }
            case .handoff:
                GuideView(page: .handoff) { next(.wireless) }
            case .wireless, .manage:
                connection
            }
            if !message.isEmpty && step != .mirroring {
                Text(message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WindowAnchor(view: anchor))
        .animation(.easeInOut(duration: 0.2), value: step)
        .task(id: step) {
            if step == .launch {
                if serial.isEmpty { step = .welcome; return }
                guard autoConnect else { step = .manage; return }
                while anchor.window == nil {
                    if Task.isCancelled { return }
                    try? await Task.sleep(for: .milliseconds(25))
                }
                guard !Task.isCancelled else { return }
                startMirror()
                return
            }
            guard step == .usb || step == .wireless || step == .manage else { return }
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ReopenRequest.notification)) { note in
            if let request = note.object as? ReopenRequest { reopen(request) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .manageConnection)) { _ in
            guard let host = anchor.window else { return }
            if let mirror, mirror.handedToPhone {
                // Closing would let a fresh session start without the Mac owner's authentication.
                (host as? SetupWindow)?.center(on: mirror.frame)
                mirror.orderOut(nil)
            } else {
                mirror?.close()
            }
            step = serial.isEmpty ? .usb : .manage
            bringForward(host)
        }
        .alert("忘记 \(name)？", isPresented: $confirmForget) {
            Button("取消", role: .cancel) {}
            Button("忘记", role: .destructive) {
                mirror?.close()
                handoffPending = false
                serial = ""
                model = ""
                wireless = nil
                clearFields()
                pairing = false
                manual = false
                step = .usb
            }
        } message: {
            Text("这会清除 Relay 中的设备记录。要撤销调试授权，请在手机的开发者选项中操作。")
        }
    }

    private func next(_ target: Step) -> some View {
        Button("继续") { step = target }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
    }

    @ViewBuilder private var usbSetup: some View {
        if devices.contains(where: { $0.usb && $0.state == "device" }) {
            ForEach(devices.filter { $0.usb && $0.state == "device" }, id: \.id) { phone in
                Button("使用 " + Device.displayName(phone.model)) {
                    model = phone.model
                    serial = phone.id
                    retryAfter = .distantPast
                    message = ""
                    step = .handoff
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
            }
        } else if message.isEmpty {
            ProgressView(devices.contains(where: { $0.state == "unauthorized" }) ? "等待手机授权…" : "等待 USB 连接…")
        }
    }

    private var connection: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            MiniPhone(width: 60) { HomeScreen() }
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(step == .wireless ? "设置无线连接" : name).font(.title2.bold())
                Text(wireless == nil
                     ? "将手机与 Mac 连接到同一网络，并在开发者选项中开启无线调试，之后无需数据线即可镜像。"
                     : "无线连接已就绪，可以拔掉数据线。")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            card {
                status("cable.connector", "USB", connected: wired)
                Divider().padding(.leading, 44)
                status("wifi", "无线调试", connected: wireless != nil)
            }
            if wireless == nil { wirelessHelp }
            Spacer(minLength: 0)
            if wired || wireless != nil || mirror != nil {
                Button(action: startMirror) {
                    Text(mirror != nil ? "返回" : step == .wireless && wireless == nil ? "先使用 USB 镜像" : "开始镜像")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            Button("忘记此设备") { confirmForget = true }
                .buttonStyle(.plain)
                .font(.callout)
                .foregroundStyle(.red.opacity(0.85))
                .padding(.bottom, 8)
        }
    }

    @ViewBuilder private var wirelessHelp: some View {
        if manual {
            card {
                VStack(spacing: 10) {
                    Picker("连接方式", selection: $pairing) {
                        Text("手动连接").tag(false)
                        Text("使用配对码").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .onChange(of: pairing) { _, _ in clearFields() }
                    field(TextField(pairing ? "配对弹窗中的 IP 地址和端口" : "无线调试页面的 IP 地址和端口", text: $address))
                    if pairing { field(SecureField("六位配对码", text: $code)) }
                    HStack {
                        Button("取消") { manual = false; clearFields() }
                        Spacer()
                        if connecting { ProgressView().controlSize(.small) }
                        Button(pairing ? "配对" : "连接") { Task { await connect() } }
                            .buttonStyle(.borderedProminent)
                            .disabled(connecting || !Device.endpoint(address) || (pairing && !code.wholeMatchOfDigits))
                    }
                }
                .padding(12)
            }
            Text("若 Mac 请求本地网络权限，请允许访问。").font(.footnote).foregroundStyle(.tertiary)
        } else {
            Button("没有自动连上？手动输入地址") { manual = true }
                .buttonStyle(.link)
                .font(.callout)
        }
    }

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0, content: content)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func field(_ input: some View) -> some View {
        input
            .textFieldStyle(.plain)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
    }

    private func clearFields() {
        address = ""
        code = ""
        message = ""
    }

    private func status(_ icon: String, _ name: String, connected: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 20)
            Text(name)
            Spacer()
            Text(connected ? "已连接" : "未连接")
                .foregroundStyle(connected ? Color.green : Color.secondary)
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
    }

    private func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let listing = try await bridge.run(["devices", "-l"])
            try Task.checkCancellation()
            devices = Device.parse(listing)
            guard !serial.isEmpty else { message = ""; return }
            let current = serial
            let id = await bridge.wirelessID(serial: current, devices: devices)
            // The device may have been forgotten while the lookup ran.
            guard serial == current else { return }
            wireless = id
            if wireless != nil { clearFields(); pairing = false; manual = false; return }
            guard !manual, !Task.isCancelled, Date() >= retryAfter else { return }
            retryAfter = Date().addingTimeInterval(15)
            let services = try await bridge.run(["mdns", "services"])
            for target in Device.services(services, serial: serial).reversed() {
                guard !Task.isCancelled, !manual else { return }
                do {
                    try await verify(target)
                    return
                } catch {
                    if !Task.isCancelled { message = error.localizedDescription }
                }
            }
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
        }
    }

    private func verify(_ target: String) async throws {
        let result = try await bridge.run(["connect", target])
        guard result.contains("connected to") else { throw Bridge.Failure(result) }
        let id = try await bridge.run(["-s", target, "shell", "getprop", "ro.serialno"])
        guard id == serial else { throw Bridge.Failure("此地址对应另一台设备，请核对手机。") }
        wireless = target
        manual = false
        clearFields()
    }

    private func connect() async {
        guard !connecting else { return }
        connecting = true
        defer { connecting = false }
        // The 3-second refresh shares the adb bridge; wait for it instead of dropping the click.
        while busy { try? await Task.sleep(for: .milliseconds(100)) }
        busy = true
        defer { busy = false }
        do {
            if pairing {
                let secret = code
                code = ""
                let result = try await bridge.run(["pair", address], input: secret)
                guard result.contains("Successfully paired") else { throw Bridge.Failure("配对失败，请重新获取配对码。") }
                manual = false
                pairing = false
                address = ""
                retryAfter = .distantPast
            } else {
                try await verify(address)
            }
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
        }
    }
}

private extension String {
    var wholeMatchOfDigits: Bool {
        utf8.count == 6 && utf8.allSatisfy { (48...57).contains($0) }
    }
}

private struct WindowAnchor: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ view: NSView, context: Context) {}
}
