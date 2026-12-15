import SwiftUI

/// Phone navigation offered in the title bar while mirroring.
enum PhoneCommand: CaseIterable {
    case recent, home, back, bestSize

    var label: String {
        switch self {
        case .recent: "最近任务"
        case .home: "主屏幕"
        case .back: "返回"
        case .bestSize: "最佳大小"
        }
    }

    var symbol: String {
        switch self {
        case .recent: "square.on.square"
        case .home: "circle"
        case .back: "chevron.backward"
        case .bestSize: "arrow.up.left.and.down.right.magnifyingglass"
        }
    }
}

/// The bar that extends the phone window upward on hover, like a window title bar.
/// It also covers the window's top bezel, so the two read as one frame.
struct TitleBar: View {
    static let height: CGFloat = 36

    let window: PhoneWindow?
    var title: String?
    var perform: ((PhoneCommand) -> Void)?
    @State private var hovering = false

    var body: some View {
        // Widest layout that fits: title and buttons, buttons only, then a single menu.
        ViewThatFits(in: .horizontal) {
            if let title, perform != nil {
                HStack(spacing: 8) {
                    lights.frame(width: 112, alignment: .leading)
                    Spacer(minLength: 0)
                    Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1).fixedSize()
                    Spacer(minLength: 0)
                    buttons.frame(width: 112, alignment: .trailing)
                }
            }
            if perform != nil {
                HStack(spacing: 8) {
                    lights
                    Spacer(minLength: 0)
                    buttons
                }
            }
            HStack(spacing: 8) {
                lights
                Spacer(minLength: 0)
                if perform != nil { menu }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .frame(height: Self.height)
        .frame(maxHeight: .infinity, alignment: .top)
        .background { chrome }
        .onHover { window?.hover($0) }
        .environment(\.colorScheme, .dark)
    }

    private var lights: some View {
        HStack(spacing: 8) {
            light(.red, "xmark", "关闭") { window?.close() }
            light(.yellow, "minus", "最小化") { window?.miniaturize(nil) }
            light(.green, "plus", "适应桌面") { window?.zoom(nil) }
        }
        .onHover { hovering = $0 }
    }

    private var buttons: some View {
        HStack(spacing: 4) {
            ForEach(PhoneCommand.allCases, id: \.self) { command in
                Button { perform?(command) } label: {
                    Image(systemName: command.symbol)
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 25, height: 25)
                        .contentShape(Rectangle())
                }
                .help(command.label)
                .accessibilityLabel(command.label)
            }
        }
    }

    private var menu: some View {
        Menu {
            ForEach(PhoneCommand.allCases, id: \.self) { command in
                Button(command.label, systemImage: command.symbol) { perform?(command) }
            }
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

    // The panel reaches down over the window's top corners; the screen shows through a hole
    // cut where the phone frame draws it.
    private var chrome: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let radius = size.height - Self.height
            let bezel = PhoneLayout.bezel
            let outer = UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius, style: .continuous)
            let screen = CGRect(x: bezel, y: Self.height + bezel, width: size.width - 2 * bezel, height: radius * 2)
            ZStack {
                Path { path in
                    path.addPath(outer.path(in: CGRect(origin: .zero, size: size)))
                    path.addPath(RoundedRectangle(cornerRadius: max(0, radius - bezel), style: .continuous).path(in: screen))
                }
                .fill(.black, style: FillStyle(eoFill: true))
                // Taller than the panel so the clipped bottom edge draws no line across the screen.
                outer.strokeBorder(LinearGradient(colors: [.white.opacity(0.65), .gray.opacity(0.4)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2)
                    .frame(height: size.height + 4)
                    .frame(height: size.height, alignment: .top)
                    .clipped()
                WindowHandle().frame(height: Self.height).frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }
}
