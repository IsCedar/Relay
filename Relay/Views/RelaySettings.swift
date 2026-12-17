import SwiftUI

extension Notification.Name {
    static let manageConnection = Notification.Name("Relay.manageConnection")
}

struct RelaySettings: View {
    @AppStorage("phone") private var phone = ""
    @AppStorage("model") private var model = ""
    @AppStorage("mirror.autoConnect") private var autoConnect = true
    @AppStorage("mirror.audio") private var audio = true
    @AppStorage("mirror.clipboard") private var clipboard = false

    var body: some View {
        TabView {
            general
                .tabItem { Label("通用", systemImage: "gearshape") }
            controls
                .tabItem { Label("控制", systemImage: "trackpad") }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 390)
    }

    private var general: some View {
        Form {
            Section {
                HStack {
                    Label(phone.isEmpty ? "尚未添加手机" : Device.displayName(model), systemImage: "iphone")
                        .lineLimit(1)
                    Spacer()
                    Button("管理连接…") {
                        NotificationCenter.default.post(name: .manageConnection, object: nil)
                    }
                }
                Toggle("启动 Relay 时自动连接已记住的手机", isOn: $autoConnect)
            } header: {
                Text("设备")
            } footer: {
                Text("打开连接管理会停止当前镜像。")
            }

            Section {
                Toggle("在 Mac 上播放手机音频", isOn: $audio)
                Toggle("自动将手机复制的文本同步到 Mac", isOn: $clipboard)
            } header: {
                Text("镜像")
            } footer: {
                Text("镜像前会关闭手机屏幕，但不会锁定手机。在手机上连按两下音量键可切回手机，回到 Mac 需验证 Mac 密码或指纹；按电源键会锁定手机并结束镜像。以上选项下次镜像时生效，自动同步会替换 Mac 剪贴板。")
            }
        }
    }

    private var controls: some View {
        Form {
            Section {
                LabeledContent("滑动", value: "双指滑动")
                LabeledContent("返回", value: "右键或 Esc")
                LabeledContent("桌面", value: "⌘1")
                LabeledContent("最近任务", value: "⌘2")
            } header: {
                Text("常用操作")
            } footer: {
                Text("双指滑动相当于一根手指在手机屏幕上朝同一方向滑动，松手后的惯性和翻页由手机处理。")
            }
        }
    }
}
