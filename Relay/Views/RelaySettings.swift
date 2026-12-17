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
    @AppStorage("mirror.maxSize") private var maxSize = 1920
    @AppStorage("mirror.maxFps") private var maxFps = 60
    @AppStorage(PhoneWindow.pinnedKey) private var pinned = false
    @AppStorage("control.rightClickPresses") private var rightClickPresses = false
    @AppStorage(FilePush.receivedKey) private var receivedPath = ""
    @AppStorage(FilePush.removeKey) private var removeFromPhone = true
    @AppStorage("transfer.outboxHintDismissed") private var outboxHintDismissed = false

    var body: some View {
        TabView {
            general.tabItem { Label("通用", systemImage: "gearshape") }
            mirror.tabItem { Label("镜像", systemImage: "iphone") }
            controls.tabItem { Label("控制", systemImage: "trackpad") }
            files.tabItem { Label("文件", systemImage: "folder") }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 420)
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
        }
    }

    private var mirror: some View {
        Form {
            Section {
                Picker("画质", selection: $maxSize) {
                    Text("流畅（1280）").tag(1280)
                    Text("均衡（1920）").tag(1920)
                    Text("清晰（手机原始分辨率）").tag(0)
                }
                Picker("帧率", selection: $maxFps) {
                    Text("30 帧").tag(30)
                    Text("60 帧").tag(60)
                }
                Toggle("在 Mac 上播放手机音频", isOn: $audio)
                Toggle("自动将手机复制的文本同步到 Mac", isOn: $clipboard)
            } header: {
                Text("画面与声音")
            } footer: {
                Text("以上选项下次镜像时生效。无线连接或画面卡顿时可降低画质和帧率；自动同步会替换 Mac 剪贴板。")
            }
            Section("窗口") {
                // The window applies its level when set; defaults alone would not reach an open window.
                Toggle("置顶窗口", isOn: Binding(get: { pinned }, set: { value in
                    pinned = value
                    NSApp.windows.compactMap { $0 as? PhoneWindow }.forEach { $0.pinned = value }
                }))
            }
        }
    }

    private var controls: some View {
        Form {
            Section {
                LabeledContent("点按", value: "单击")
                LabeledContent("长按", value: rightClickPresses ? "按住或右键" : "按住")
                LabeledContent("滑动", value: "双指滑动")
                LabeledContent("缩放", value: "双指捏合")
                LabeledContent("返回", value: rightClickPresses ? "Esc 或 ⌘3" : "右键、Esc 或 ⌘3")
                LabeledContent("桌面", value: "⌘1")
                LabeledContent("最近任务", value: "⌘2")
                LabeledContent("复制 / 粘贴文本", value: "⌘C / ⌘V")
            } header: {
                Text("操作")
            } footer: {
                Text("双指滑动和捏合相当于手指在手机屏幕上朝同一方向移动，惯性、翻页和缩放幅度由手机处理。")
            }
            Section {
                Picker("右键", selection: $rightClickPresses) {
                    Text("返回").tag(false)
                    Text("长按").tag(true)
                }
            }
            Section {
                EmptyView()
            } header: {
                Text("切换")
            } footer: {
                Text("镜像时手机屏幕关闭，但不会锁定。在手机上连按两下音量键可切回手机，回到 Mac 需验证 Mac 密码或指纹；按电源键会锁定手机并结束镜像。")
            }
        }
    }

    private var files: some View {
        Form {
            Section {
                LabeledContent("拖到镜像窗口的文件", value: "手机 Download/Relay")
                LabeledContent("放进手机「发到 Mac」的文件", value: "Mac " + FilePush.receivedLabel)
            } header: {
                Text("位置")
            } footer: {
                Text("「发到 Mac」位于手机的 Download/Relay 中，只在镜像时传输。")
            }
            Section {
                HStack {
                    Text("保存到")
                    Spacer()
                    Text(FilePush.receivedLabel).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Button("选择…", action: chooseFolder)
                }
                if !receivedPath.isEmpty {
                    Button("恢复为 下载/Relay") { receivedPath = "" }
                }
                Picker("传到 Mac 后", selection: $removeFromPhone) {
                    Text("删除手机上的文件").tag(true)
                    Text("移到手机「已传到 Mac」文件夹").tag(false)
                }
                Button("在 Finder 中打开") {
                    try? FileManager.default.createDirectory(at: FilePush.received, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(FilePush.received)
                }
            } header: {
                Text("从手机接收")
            }
            Section {
                Button("重新显示「发到 Mac」提示") { outboxHintDismissed = false }
                    .disabled(!outboxHintDismissed)
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = FilePush.received
        guard panel.runModal() == .OK, let url = panel.url else { return }
        receivedPath = url == FilePush.defaultReceived ? "" : url.path
    }
}
