import SwiftUI

extension Notification.Name {
    static let manageConnection = Notification.Name("Relay.manageConnection")
}

struct ScrollPreferences: DynamicProperty {
    @AppStorage("scroll.reversed") var reverseHorizontal = true
    @AppStorage("scroll.contentFollowsFingers") var contentFollowsFingers = true
}

struct RelaySettings: View {
    @AppStorage("phone") private var phone = ""
    @AppStorage("model") private var model = ""
    @AppStorage("mirror.autoConnect") private var autoConnect = true
    @AppStorage("mirror.audio") private var audio = true
    @AppStorage("mirror.screenOff") private var screenOff = false
    @AppStorage("mirror.clipboard") private var clipboard = false
    private var preferences = ScrollPreferences()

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
                Toggle("开始镜像时关闭手机屏幕", isOn: $screenOff)
                Toggle("自动将手机复制的文本同步到 Mac", isOn: $clipboard)
            } header: {
                Text("镜像")
            } footer: {
                Text("以上三项从下次镜像起生效。息屏不会锁定手机。自动同步会替换 Mac 剪贴板的内容。")
            }
        }
    }

    private var controls: some View {
        Form {
            Section {
                Toggle("反转左右滑动方向", isOn: preferences.$reverseHorizontal)
                Picker("双指上划时", selection: preferences.$contentFollowsFingers) {
                    Text("内容上移，浏览下方").tag(true)
                    Text("内容下移，回看上方").tag(false)
                }
            } header: {
                Text("触控板")
            } footer: {
                Text("双指滑动相当于在手机上用一根手指滑动。松手后的惯性和翻页由手机应用控制。")
            }
            Section("常用操作") {
                LabeledContent("返回", value: "右键或 Esc")
                LabeledContent("桌面", value: "⌘1")
                LabeledContent("最近任务", value: "⌘2")
            }
        }
    }
}
