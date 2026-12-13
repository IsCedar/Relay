import SwiftUI

struct ConnectionView: View {
    @AppStorage("phone") private var serial = ""
    @AppStorage("model") private var model = ""
    @State private var devices: [Device] = []
    @State private var wireless: String?
    @State private var address = ""
    @State private var code = ""
    @State private var pairing = false
    @State private var message = ""
    @State private var busy = false
    @State private var retryAfter = Date.distantPast
    @State private var bridge = Bridge()

    @AppStorage("mirror.audio") private var audio = false
    @AppStorage("mirror.clipboard") private var clipboard = false
    @State private var mirror: PhoneWindow?

    private var wired: Bool {
        devices.contains { $0.usb && $0.id == serial && $0.state == "device" }
    }

    private func startMirror() {
        guard mirror == nil, let device = wired ? serial : wireless else { return }
        let window = PhoneWindow(connection: NSApp.keyWindow, device: device, serial: serial, model: model,
                                 options: .init(audio: audio, clipboard: clipboard)) { mirror = nil }
        mirror = window
        window.present()
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                .font(.system(size: 44)).foregroundStyle(Color.accentColor)
            Text(serial.isEmpty ? "连接 Android 手机" : Device.displayName(model)).font(.title2.bold())
            if serial.isEmpty {
                Text("用 USB 连接手机，开启 USB 调试并在手机上允许此 Mac。")
                ForEach(devices.filter(\.usb), id: \.id) { phone in
                    if phone.state == "device" {
                        Button("记住 " + Device.displayName(phone.model)) {
                            model = phone.model
                            serial = phone.id
                            message = ""
                        }.buttonStyle(.borderedProminent)
                    } else {
                        Text(phone.state == "unauthorized" ? "请解锁手机并确认授权" : "USB 设备离线")
                    }
                }
            } else {
                HStack(spacing: 24) {
                    status("USB", connected: wired)
                    status("无线调试", connected: wireless != nil)
                }
                if wired || wireless != nil {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("在 Mac 上播放手机音频", isOn: $audio)
                        Toggle("自动将手机复制的文本同步到 Mac", isOn: $clipboard)
                        Text("仅在镜像期间生效。自动同步会替换 Mac 剪贴板。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button("开始镜像", action: startMirror)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
                if wireless == nil {
                    Divider()
                    Text("在手机开发者选项中开启无线调试。自动发现失败时，可手动输入地址。")
                    Picker("连接方式", selection: $pairing) {
                        Text("连接").tag(false)
                        Text("使用配对码").tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                        .onChange(of: pairing) { _, _ in address = ""; code = ""; message = "" }
                    TextField(pairing ? "配对弹窗中的 IP 地址和端口" : "无线调试主页的 IP 地址和端口", text: $address)
                    if pairing { SecureField("六位配对码", text: $code) }
                    Button(pairing ? "配对" : "连接") { Task { await connect() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(busy || !Device.endpoint(address) ||
                                  (pairing && !code.wholeMatchOfDigits))
                } else {
                    Text("无线连接已验证，可以拔掉 USB 数据线。")
                }
                Button("忘记此设备") {
                    serial = ""; model = ""; message = ""; wireless = nil
                    address = ""; code = ""; pairing = false
                }.disabled(busy).buttonStyle(.link)
            }
            if !message.isEmpty { Text(message).font(.callout).textSelection(.enabled) }
        }
        .multilineTextAlignment(.center)
        .padding(28).frame(width: 420).fixedSize(horizontal: false, vertical: true)
        .task(id: mirror == nil) {
            guard mirror == nil else { return }
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func status(_ name: String, connected: Bool) -> some View {
        Label(name + (connected ? " 已连接" : " 未连接"), systemImage: "circle.fill")
            .foregroundStyle(connected ? Color.green : Color.secondary)
    }

    private func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            devices = Device.parse(try await bridge.run(["devices", "-l"]))
            guard !serial.isEmpty else { return }
            wireless = await bridge.wirelessID(serial: serial, devices: devices)
            if wireless != nil { message = ""; return }
            guard !pairing, Date() >= retryAfter else { return }
            retryAfter = Date().addingTimeInterval(15)
            let services = try await bridge.run(["mdns", "services"])
            for target in Device.services(services, serial: serial) {
                do {
                    try await verify(target)
                    return
                } catch {
                    message = error.localizedDescription
                }
            }
        } catch {
            message = error.localizedDescription
        }
    }

    private func verify(_ target: String) async throws {
        let result = try await bridge.run(["connect", target])
        guard result.contains("connected to") else { throw Bridge.Failure(result) }
        let id = try await bridge.run(["-s", target, "shell", "getprop", "ro.serialno"])
        guard id == serial else { throw Bridge.Failure("此地址对应另一台设备，请核对手机。") }
        wireless = target
        message = ""
    }

    private func connect() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if pairing {
                let secret = code
                code = ""
                let result = try await bridge.run(["pair", address], input: secret)
                guard result.contains("Successfully paired") else { throw Bridge.Failure("配对失败，请重新获取配对码。") }
                pairing = false
                address = ""
                retryAfter = .distantPast
            } else {
                try await verify(address)
            }
        } catch {
            message = error.localizedDescription
        }
    }
}

private extension String {
    var wholeMatchOfDigits: Bool {
        utf8.count == 6 && utf8.allSatisfy { (48...57).contains($0) }
    }
}
