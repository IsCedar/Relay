import SwiftUI

struct Transfer: Equatable {
    enum Phase: Equatable { case sending, sent, openable, cancelled, failed(String) }

    let id = UUID()
    var name: String
    var folder: Bool
    var progress = 0.0
    var count = 1
    /// Size of every queued item, and of those already pushed, for the overall progress.
    var bytes: Int64 = 0
    var finishedBytes: Int64 = 0
    /// Items finished before `current`, the one being pushed.
    var done = 0
    var current: FilePush.Item?
    /// Promised files still being exported by the app they were dragged from.
    var exporting = 0
    /// Whether the current or last item came from the phone.
    var incoming = false
    /// Files received on the Mac in this transfer.
    var received: [URL] = []
    var exportError: String?
    var phase = Phase.sending

    var preparing: Bool { phase == .sending && current == nil && exporting > 0 }

    /// A transfer that only received files offers them in Finder rather than the phone's folder.
    var revealsOnMac: Bool { !received.isEmpty && received.count == done }

    var destination: String { incoming ? "存放到 " + FilePush.receivedLabel : "存放到 Download/Relay" }
}

struct TransferBanner: View {
    let transfer: Transfer
    let open: () -> Void
    let cancel: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: transfer.folder ? "folder.fill" : "doc.fill")
                .font(.title2)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(transfer.name).font(.headline).lineLimit(1).truncationMode(.middle)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 4)
            trailing.frame(minWidth: 28, minHeight: 28)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .animation(.easeInOut(duration: 0.25), value: transfer.phase)
    }

    private var subtitle: String {
        switch transfer.phase {
        case .failed(let message): message
        case .cancelled: transfer.count > 1 ? "已取消，已传 \(transfer.done)/\(transfer.count) 项" : "已取消"
        case .sending where transfer.preparing: "iCloud 上的照片和视频需要先下载"
        case .sending where transfer.count > 1: "第 \(transfer.done + 1)/\(transfer.count) 项，\(transfer.destination)"
        default: transfer.destination
        }
    }

    @ViewBuilder private var trailing: some View {
        switch transfer.phase {
        case .sending:
            // The stop mark inside the ring, as in Safari's downloads, shows the transfer can be cancelled.
            Button(action: cancel) {
                ZStack {
                    Circle().fill(.white.opacity(hovering ? 0.25 : 0))
                    Circle().stroke(.white.opacity(0.2), lineWidth: 3)
                    if transfer.preparing {
                        Spinner()
                    } else {
                        Circle()
                            .trim(from: 0, to: transfer.progress)
                            .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 0.2), value: transfer.progress)
                    }
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                }
                .frame(width: 28, height: 28)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(.easeInOut(duration: 0.15), value: hovering)
            .help("取消传输")
            .accessibilityLabel("取消传输")
        case .sent:
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(.green)
                .transition(.scale.combined(with: .opacity))
        case .openable:
            Button(transfer.revealsOnMac ? "在 Finder 中显示" : "打开", action: open)
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .transition(.opacity)
        case .cancelled:
            Image(systemName: "xmark.circle.fill")
                .font(.title2)
                .foregroundStyle(.secondary)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.title2)
                .foregroundStyle(.red)
        }
    }
}

/// An arc circling the ring while nothing can be measured yet.
private struct Spinner: View {
    @State private var turning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.25)
            .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            .rotationEffect(.degrees(turning ? 360 : 0))
            .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: turning)
            .onAppear { turning = true }
    }
}

/// Introduces the phone's outbox folder, which nothing on screen would otherwise reveal.
struct OutboxHint: View {
    let open: () -> Void
    let close: () -> Void
    let silence: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "arrow.down.doc.fill")
                .font(.title2)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("从手机传文件到 Mac").font(.headline)
                Text("把文件放进手机的 Download/Relay/发到 Mac，镜像时会传到 Mac 的 " + FilePush.receivedLabel)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(3)
                HStack(spacing: 8) {
                    Button("打开", action: open)
                        .buttonStyle(.borderedProminent)
                        .help("在手机上打开这个文件夹")
                    Button("不再提示", action: silence)
                        .buttonStyle(.bordered)
                }
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .padding(.top, 6)
            }
            Spacer(minLength: 4)
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("关闭")
            .accessibilityLabel("关闭")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
