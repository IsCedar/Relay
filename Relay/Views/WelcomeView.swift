import SwiftUI

struct WelcomeView: View {
    let proceed: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var mirrored = false

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Image(systemName: "laptopcomputer")
                    .font(.system(size: 116, weight: .thin))
                    .foregroundStyle(.secondary)
                phone
                    .scaleEffect(mirrored ? 0.64 : 0.48)
                    .offset(x: mirrored ? 0 : -75, y: -4)
                    .opacity(mirrored ? 1 : 0)
                phone.offset(x: -91, y: 20)
            }
            .frame(height: 150)
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(reduceMotion ? nil : .spring(duration: 0.85).delay(0.18)) { mirrored = true }
            }
            Text("欢迎使用 Relay").font(.largeTitle.bold())
            Text("在 Mac 上查看和操作 Android 手机。\n用键盘输入文字，用触控板滑动浏览。")
                .foregroundStyle(.secondary)
            Button("继续", action: proceed)
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }

    private var phone: some View {
        RoundedRectangle(cornerRadius: 10)
            .fill(LinearGradient(colors: [.cyan, .blue, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.black.opacity(0.8), lineWidth: 3) }
            .overlay(alignment: .bottom) { Capsule().fill(.white).frame(width: 18, height: 2).padding(.bottom, 7) }
            .frame(width: 45, height: 92)
    }
}
