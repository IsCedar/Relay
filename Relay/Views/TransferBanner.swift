import SwiftUI

struct Transfer: Equatable {
    enum Phase: Equatable { case sending, sent, openable, failed(String) }

    let id = UUID()
    let name: String
    let folder: Bool
    /// What 打开 opens on the phone: the single dropped item, or the inbox for several.
    let remote: String
    var progress = 0.0
    var phase = Phase.sending
}

struct TransferBanner: View {
    let transfer: Transfer
    let open: () -> Void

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
        if case .failed(let message) = transfer.phase { return message }
        return "存放到 Download/Relay"
    }

    @ViewBuilder private var trailing: some View {
        switch transfer.phase {
        case .sending:
            ZStack {
                Circle().stroke(.white.opacity(0.2), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: transfer.progress)
                    .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.2), value: transfer.progress)
            }
            .frame(width: 24, height: 24)
        case .sent:
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(.green)
                .transition(.scale.combined(with: .opacity))
        case .openable:
            Button("打开", action: open)
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .transition(.opacity)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.title2)
                .foregroundStyle(.red)
        }
    }
}
