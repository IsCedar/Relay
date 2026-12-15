import SwiftUI

/// Onboarding pages shown inside the setup window, each with a looping illustration.
struct GuideView: View {
    enum Page { case debugging, handoff, touchID }

    let page: Page
    let proceed: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 16) {
            illustration
                .frame(height: 280)
                .accessibilityHidden(true)
            Text(title).font(.title2.bold())
            Text(detail).foregroundStyle(.secondary)
            if let note {
                Text(note).font(.callout).foregroundStyle(.tertiary)
            }
            Button("继续", action: proceed)
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }

    private var title: String {
        switch page {
        case .debugging: "开启 USB 调试"
        case .handoff: "连按两下音量键切回手机"
        case .touchID: "用 Touch ID 回到 Mac"
        }
    }

    private var detail: String {
        switch page {
        case .debugging:
            "在「设置」>「关于手机」中连续点击「版本号」7 次（小米为「OS 版本」），然后在「开发者选项」中开启「USB 调试」。"
        case .handoff:
            "镜像时手机屏幕会关闭，但不会锁定。在手机上快速连按两下音量键，即可切回手机继续使用。"
        case .touchID:
            "切回手机后，Relay 窗口中会显示 Touch ID。验证 Mac 的指纹或密码，即可回到 Mac 继续镜像。"
        }
    }

    private var note: String? {
        switch page {
        case .debugging: "小米手机还需开启「USB 调试（安全设置）」。"
        case .handoff: "按电源键会锁定手机并结束镜像。"
        case .touchID: nil
        }
    }

    @ViewBuilder private var illustration: some View {
        switch page {
        case .debugging: loop(DebuggingStep.allCases, DebuggingStep.enabled, debugging)
        case .handoff: loop(HandoffStep.allCases, HandoffStep.phone, handoff)
        case .touchID: loop(TouchIDStep.allCases, TouchIDStep.mirrored, touchID)
        }
    }

    // Reduce Motion shows the outcome instead of looping through the steps.
    @ViewBuilder private func loop<Step: Equatable, Content: View>(
        _ steps: [Step], _ outcome: Step, _ content: @escaping (Step) -> Content
    ) -> some View {
        if reduceMotion {
            content(outcome)
        } else {
            PhaseAnimator(steps, content: content) { _ in .easeInOut(duration: 0.35).delay(0.6) }
        }
    }

    private enum DebuggingStep: CaseIterable { case about, version, developer, enabled }

    private func debugging(_ step: DebuggingStep) -> some View {
        MiniPhone {
            VStack(alignment: .leading, spacing: 6) {
                Text(step == .about || step == .version ? "关于手机" : "开发者选项")
                    .font(.system(size: 11, weight: .bold))
                    .padding(.bottom, 4)
                if step == .about || step == .version {
                    row("设备名称")
                    row("版本号", highlighted: step == .version, tap: step == .version)
                    row("处理器")
                    if step == .version {
                        Text("连续点击 7 次").font(.system(size: 9)).foregroundStyle(.tint)
                    }
                } else {
                    row("无线调试")
                    row("USB 调试", highlighted: true, toggle: step == .enabled)
                    row("USB 调试（安全设置）", toggle: step == .enabled)
                }
                Spacer()
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(white: 0.12))
        }
    }

    private func row(_ label: String, highlighted: Bool = false, tap: Bool = false, toggle: Bool? = nil) -> some View {
        HStack(spacing: 4) {
            Text(label).font(.system(size: 9)).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            if let toggle {
                Capsule().fill(toggle ? Color.green : Color.gray.opacity(0.5))
                    .frame(width: 20, height: 11)
                    .overlay(alignment: toggle ? .trailing : .leading) {
                        Circle().fill(.white).padding(1.5)
                    }
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 22)
        .background(highlighted ? Color.accentColor.opacity(0.35) : Color.white.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 5))
        .overlay {
            if tap {
                Circle().stroke(Color.white.opacity(0.8), lineWidth: 1.5).frame(width: 18, height: 18)
                    .transition(.scale.combined(with: .opacity))
            }
        }
    }

    private enum HandoffStep: CaseIterable { case mac, firstPress, secondPress, phone }

    private func handoff(_ step: HandoffStep) -> some View {
        HStack(spacing: 22) {
            MacBadge(active: step != .phone, label: step == .phone ? "正在手机上使用" : "Mac 使用中")
            MiniPhone(volumePressed: step == .firstPress || step == .secondPress) {
                if step == .phone { HomeScreen() } else { Color.black }
            }
            .overlay(alignment: .trailing) {
                if step == .firstPress || step == .secondPress {
                    Text(step == .firstPress ? "1" : "2")
                        .font(.caption.bold())
                        .foregroundStyle(.tint)
                        .offset(x: 18, y: -60)
                }
            }
        }
    }

    private enum TouchIDStep: CaseIterable { case waiting, verified, mirrored }

    private func touchID(_ step: TouchIDStep) -> some View {
        HStack(spacing: 22) {
            VStack(spacing: 10) {
                MacBadge(active: step == .mirrored, label: step == .mirrored ? "Mac 使用中" : "正在手机上使用")
                Image(systemName: "touchid")
                    .font(.system(size: 34))
                    .foregroundStyle(step == .waiting ? Color.secondary : Color.green)
                    .scaleEffect(step == .verified ? 1.15 : 1)
            }
            MiniPhone {
                if step == .mirrored { Color.black } else { HomeScreen() }
            }
        }
    }
}

private struct MiniPhone<Screen: View>: View {
    var volumePressed = false
    @ViewBuilder let screen: Screen

    var body: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(.black)
            .overlay {
                screen
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(5)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(.gray.opacity(0.6), lineWidth: 1.5)
            }
            .overlay(alignment: .topTrailing) {
                Capsule()
                    .fill(volumePressed ? Color.accentColor : Color.gray)
                    .frame(width: 4, height: 34)
                    .offset(x: volumePressed ? 1 : 3, y: 54)
            }
            .frame(width: 118, height: 240)
    }
}

private struct HomeScreen: View {
    var body: some View {
        LinearGradient(colors: [.cyan, .blue, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(alignment: .top) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(18), spacing: 8), count: 4), spacing: 10) {
                    ForEach(0..<12, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.75)).frame(width: 18, height: 18)
                    }
                }
                .padding(.top, 26)
            }
    }
}

private struct MacBadge: View {
    let active: Bool
    let label: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "laptopcomputer")
                .font(.system(size: 46, weight: .thin))
                .foregroundStyle(active ? Color.accentColor : Color.secondary)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(width: 96)
    }
}
