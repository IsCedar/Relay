import SwiftUI

/// Phone commands offered in the title bar while mirroring.
enum PhoneCommand {
    case recent, home, bestSize, back

    var label: String {
        switch self {
        case .recent: "最近任务"
        case .home: "主屏幕"
        case .bestSize: "最佳大小"
        case .back: "返回"
        }
    }

    var symbol: String {
        switch self {
        case .recent: "square.on.square"
        case .home: "circle"
        case .bestSize: "arrow.up.left.and.down.right.magnifyingglass"
        case .back: "chevron.backward"
        }
    }
}

/// The window buttons and phone commands at the top of the phone window frame.
struct TitleBar: View {
    let window: PhoneWindow?
    var perform: ((PhoneCommand) -> Void)?
    @State private var hovering = false
    @AppStorage(PhoneWindow.pinnedKey) private var pinned = false

    var body: some View {
        HStack(spacing: 4) {
            lights
            Spacer(minLength: 8)
            if perform != nil {
                button(.recent)
                button(.home)
                menu
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
    }

    private var lights: some View {
        HStack(spacing: 8) {
            light(.red, "xmark", "关闭") { window?.close() }
            light(.yellow, "minus", "最小化") { window?.miniaturize(nil) }
            light(.green, "plus", "适应桌面") { window?.zoom(nil) }
        }
        .onHover { hovering = $0 }
    }

    private func button(_ command: PhoneCommand) -> some View {
        Button { perform?(command) } label: {
            Image(systemName: command.symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 25, height: 25)
                .contentShape(Rectangle())
        }
        .help(command.label)
        .accessibilityLabel(command.label)
    }

    private var menu: some View {
        Menu {
            ForEach([PhoneCommand.bestSize, .back], id: \.self) { command in
                Button(command.label, systemImage: command.symbol) { perform?(command) }
            }
            Divider()
            // Menu items do not run view modifiers such as onChange, so the setter applies the level itself.
            Toggle("置顶窗口", isOn: Binding(get: { pinned }, set: { window?.pinned = $0 }))
        } label: {
            Label("手机操作", systemImage: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .labelStyle(.iconOnly)
        .fixedSize()
    }

    private func light(_ color: Color, _ symbol: String, _ label: String,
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
}
