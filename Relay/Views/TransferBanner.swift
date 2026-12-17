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

    var destination: String {
        incoming ? String(localized: "Saved to \(FilePush.receivedLabel)") : String(localized: "Saved to Download/Relay")
    }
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
        case .cancelled: transfer.count > 1 ? String(localized: "Cancelled after \(transfer.done) of \(transfer.count)") : String(localized: "Cancelled")
        case .sending where transfer.preparing: String(localized: "Photos and videos in iCloud download first")
        case .sending where transfer.count > 1:
            String(localized: "Item \(transfer.done + 1) of \(transfer.count) · \(transfer.destination)")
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
            .help("Cancel Transfer")
            .accessibilityLabel("Cancel Transfer")
        case .sent:
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(.green)
                .transition(.scale.combined(with: .opacity))
        case .openable:
            Button(transfer.revealsOnMac ? String(localized: "Show in Finder") : String(localized: "Open"), action: open)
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
                Text("Send files from the phone to the Mac").font(.headline)
                Text("Put files in Download/Relay/\(FilePush.outboxName) on the phone and they move to \(FilePush.receivedLabel) on the Mac while mirroring.")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(3)
                HStack(spacing: 8) {
                    Button("Open", action: open)
                        .buttonStyle(.borderedProminent)
                        .help("Open this folder on the phone")
                    Button("Don't Show Again", action: silence)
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
            .help("Close")
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
