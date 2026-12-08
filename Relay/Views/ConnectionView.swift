import SwiftUI

struct ConnectionView: View {
    @AppStorage("phone") private var serial = ""
    @AppStorage("model") private var model = ""
    @State private var devices: [Device] = []
    @State private var message = ""
    @State private var busy = false
    @State private var bridge = Bridge()

    private var wired: Bool {
        devices.contains { $0.usb && $0.id == serial && $0.state == "device" }
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                .font(.system(size: 44)).foregroundStyle(Color.accentColor)
            Text(serial.isEmpty ? "连接 Android 手机" : model).font(.title2.bold())
            if serial.isEmpty {
                Text("用 USB 连接手机，开启 USB 调试并在手机上允许此 Mac。")
                ForEach(devices.filter(\.usb), id: \.id) { phone in
                    if phone.state == "device" {
                        Button("记住 " + phone.model) {
                            model = phone.model
                            serial = phone.id
                            message = ""
                        }.buttonStyle(.borderedProminent)
                    } else {
                        Text(phone.state == "unauthorized" ? "请解锁手机并确认授权" : "USB 设备离线")
                    }
                }
            } else {
                status("USB", connected: wired)
                Button("忘记此设备") {
                    serial = ""; model = ""; message = ""
                }.disabled(busy).buttonStyle(.link)
            }
            if !message.isEmpty { Text(message).font(.callout).textSelection(.enabled) }
        }
        .multilineTextAlignment(.center)
        .padding(28).frame(width: 420).fixedSize(horizontal: false, vertical: true)
        .task {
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
        } catch {
            message = error.localizedDescription
        }
    }
}
