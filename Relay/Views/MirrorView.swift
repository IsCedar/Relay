import SwiftUI
import AVFoundation

struct MirrorView: View {
    let device: String
    let serial: String
    let options: VideoStream.Options
    let phone: PhoneActions
    @State private var screen = Screen()
    @State private var size = CGSize(width: 9, height: 20)
    @State private var channel: ControlChannel?
    @State private var power = PhonePower.unknown
    @State private var lastConfirmation: ContinuousClock.Instant?
    @State private var audioAvailable: Bool?
    @State private var reconnecting = false
    @State private var ready = false
    @State private var errorText: String?
    @State private var attempt = 0
    @State private var installed = FileManager.default.fileExists(atPath: VideoStream.server.path)
    @State private var dropTargeted = false
    @State private var transfer: Transfer?
    @State private var transferWork: Task<Void, Error>?
    @State private var transferQueue: [URL] = []

    private static let inbox = "/sdcard/Download/Relay"

    var body: some View {
        PhoneFrame(bar: controls) {
            display.overlay { transferOverlay }
        }
        .environment(\.colorScheme, .dark)
        .task(id: monitoredChannel) {
            guard panelConfirmed, let connection = channel else { return }
            while !Task.isCancelled {
                // Separate bridges let both queries run at once inside the watchdog window.
                async let panelReading = PhysicalDisplay.read(device: connection.device, using: Bridge())
                async let stateReading = PhonePower.read(device: connection.device, using: Bridge())
                let (panel, state) = await (panelReading, stateReading)
                guard !Task.isCancelled, channel === connection else { return }
                if panel == .unknown || state.power == .unknown {
                    pause("无法确认手机状态。")
                    return
                }
                // The power key sleeps and locks Android while the panel is already off.
                if state.power == .asleep || state.keyguardLocked {
                    pause("手机已锁定，请先在手机上解锁。")
                    return
                }
                if panel != .off {
                    pause("手机正在使用中。")
                    return
                }
                lastConfirmation = .now
                try? await Task.sleep(for: .milliseconds(650))
            }
        }
        .task(id: monitoredChannel) {
            guard panelConfirmed, let connection = channel else { return }
            while !Task.isCancelled {
                if await VolumeHandoff.waitForDoublePress(device: connection.device) {
                    guard !Task.isCancelled, channel === connection else { return }
                    pause("已切回手机。")
                    return
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .task(id: lastConfirmation) {
            guard let deadline = lastConfirmation, let connection = channel else { return }
            do { try await Task.sleep(until: deadline + .seconds(2), clock: .continuous) }
            catch { return }
            guard !Task.isCancelled, channel === connection,
                  lastConfirmation == deadline else { return }
            pause("手机屏幕状态检查超时。")
        }
        .task(id: attempt) {
            ready = false
            errorText = nil
            guard installed, !MirrorPrivacy.shared.paused, MirrorShutdown.shared.begin() else { return }
            defer { MirrorShutdown.shared.end() }
            reconnecting = false
            do {
                try await VideoStream.mirror(device: device, serial: serial, options: options) { packet in
                    try Task.checkCancellation()
                    try await render(packet)
                }
            } catch {
                guard !Task.isCancelled, phone.window != nil else { return }
                resetDisplay()
                errorText = error.localizedDescription
            }
        }
    }

    private var display: some View {
        ZStack {
            Color.black
            Display(screen: screen, channel: ready && power != .asleep ? channel : nil, video: size,
                    dropping: { dropTargeted = $0 }, drop: receive)
            if let errorText {
                VStack {
                    Text(errorText).multilineTextAlignment(.center)
                    Button("重试") { attempt += 1 }
                    Button("连接帮助") { NotificationCenter.default.post(name: .manageConnection, object: nil) }
                }.padding()
            } else if !installed {
                VStack(spacing: 12) {
                    Text("镜像需要 scrcpy-server 4.0")
                    Button("从 GitHub 下载并校验") {
                        Task {
                            do {
                                try await VideoStream.install()
                                installed = true
                                attempt += 1
                            } catch { errorText = error.localizedDescription }
                        }
                    }
                }
            } else if power == .asleep {
                Button(action: wakePhone) {
                    VStack(spacing: 14) {
                        Image(systemName: "moon.zzz.fill").font(.largeTitle)
                        Text("手机已休眠").font(.headline)
                        Text("点击唤醒手机").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.black)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else if !ready {
                ProgressView(connectionMessage)
            }
        }
    }

    private var transferOverlay: some View {
        ZStack(alignment: .top) {
            if dropTargeted {
                ZStack {
                    Color.black.opacity(0.6)
                    VStack(spacing: 10) {
                        Image(systemName: "square.and.arrow.down").font(.system(size: 34))
                        Text("松开即可传输到手机").font(.headline)
                        Text("文件存放在 Download/Relay").font(.callout).foregroundStyle(.secondary)
                    }
                }
                .allowsHitTesting(false)
            }
            if let transfer {
                TransferBanner(transfer: transfer) { openInbox() } cancel: { transferWork?.cancel() }
                    .padding(10)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.easeInOut(duration: 0.25), value: dropTargeted)
        .animation(.easeInOut(duration: 0.3), value: transfer?.id)
    }

    /// Files arrive as URLs from Finder but as promises from Photos and similar apps, which export each
    /// one into a folder of ours when asked; the export joins the queue once written, in its original format.
    private func receive(_ pasteboard: NSPasteboard) -> Bool {
        let objects = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self, NSURL.self],
                                             options: [.urlReadingFileURLsOnly: true]) ?? []
        let urls = objects.compactMap { $0 as? URL }
        let promises = objects.compactMap { $0 as? NSFilePromiseReceiver }
        if !urls.isEmpty { _ = send(urls) }
        guard !promises.isEmpty else { return !urls.isEmpty }
        let folder = FilePush.exports.appendingPathComponent(UUID().uuidString)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else {
            return !urls.isEmpty
        }
        // The banner shows at once: an export can take a while, such as an iCloud video being downloaded.
        beginTransfer(named: Self.preparing, folder: false)
        guard let id = transfer?.id else { return false }
        transfer?.count += promises.count
        transfer?.exporting += promises.count
        for promise in promises {
            // The export runs in the promising app; only its completion is called back, on the main queue
            // this view is isolated to.
            promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: .main) { url, error in
                // An export finishing after its transfer was cancelled or failed is not pushed.
                guard transfer?.id == id, transfer?.phase == .sending else {
                    if error == nil { FilePush.discardExport(url) }
                    return
                }
                transfer?.exporting -= 1
                if let error {
                    transfer?.count -= 1
                    transfer?.exportError = error.localizedDescription
                } else {
                    enqueue([url])
                }
            }
        }
        return true
    }

    private static let preparing = "正在准备文件…"

    /// Drops while a transfer runs join its queue; items are pushed one at a time in drop order.
    private func send(_ urls: [URL]) -> Bool {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return false }
        beginTransfer(named: files[0].lastPathComponent,
                      folder: (try? files[0].resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true)
        transfer?.count += files.count
        enqueue(files)
        return true
    }

    private func beginTransfer(named name: String, folder: Bool) {
        guard transfer?.phase != .sending else { return }
        transfer = Transfer(name: name, folder: folder, count: 0)
        transferQueue = []
        startTransfer()
    }

    private func enqueue(_ files: [URL]) {
        guard let id = transfer?.id else { return }
        transferQueue += files
        Task {
            let bytes = await Task.detached { files.reduce(0) { $0 + FilePush.size(of: $1) } }.value
            if transfer?.id == id { transfer?.bytes += bytes }
        }
    }

    private func startTransfer() {
        guard let id = transfer?.id else { return }
        let inbox = Self.inbox
        let work = Task {
            while true {
                if transferQueue.isEmpty {
                    guard let state = transfer, state.id == id, state.exporting > 0 else { break }
                    transfer?.name = Self.preparing
                    transfer?.folder = false
                    try await Task.sleep(for: .milliseconds(250))
                    continue
                }
                let source = transferQueue.removeFirst()
                // Naming each item just before its push also avoids the items queued ahead of it.
                let listing = try await Bridge().run(["-s", device, "shell", "mkdir -p \(inbox) && ls -1a \(inbox)"])
                let existing = listing.split(separator: "\n").map { String($0) }
                let (item, bytes) = await Task.detached {
                    (FilePush.plan([source], into: inbox, existing: existing)[0], FilePush.size(of: source))
                }.value
                try Task.checkCancellation()
                guard transfer?.id == id else { return }
                transfer?.name = (item.remote as NSString).lastPathComponent
                transfer?.folder = item.folder
                transfer?.current = item
                for try await line in FilePush.run([item], device: device) {
                    guard let fraction = FilePush.fraction(line, of: item), transfer?.id == id,
                          let state = transfer else { continue }
                    // Sizes of later drops are summed in the background, so the total may still lag.
                    let total = max(state.bytes, state.finishedBytes + bytes, 1)
                    transfer?.progress = (Double(state.finishedBytes) + Double(bytes) * fraction) / Double(total)
                }
                // The stream ends quietly rather than throwing when cancelled.
                try Task.checkCancellation()
                FilePush.discardExport(source)
                transfer?.current = nil
                transfer?.done += 1
                transfer?.finishedBytes += bytes
            }
            // Set before any suspension so a drop arriving now starts a new transfer instead of joining
            // a queue nobody drains.
            guard transfer?.id == id, let state = transfer else { return }
            if state.count == 0 { throw Bridge.Failure(state.exportError ?? "没有可传输的文件。") }
            transfer?.progress = 1
            transfer?.phase = .sent
            if state.count > 1 {
                transfer?.name = "\(state.count) 项"
                transfer?.folder = true
            }
        }
        transferWork = work
        Task {
            do {
                try await work.value
                try await Task.sleep(for: .seconds(2))
                guard transfer?.id == id, transfer?.phase == .sent else { return }
                transfer?.phase = .openable
                try await Task.sleep(for: .seconds(6))
            } catch is CancellationError {
                guard transfer?.id == id else { return }
                abandonQueue()
                // adb drops a half-pushed file itself, but a folder keeps the files it finished. The
                // folder's name was free before this transfer, so removing it cannot touch older files.
                if let item = transfer?.current, item.folder {
                    _ = try? await Bridge().run(["-s", device, "shell", "rm -rf " + FilePush.quoted(item.remote)])
                }
                transfer?.phase = .cancelled
                try? await Task.sleep(for: .seconds(3))
            } catch {
                guard transfer?.id == id else { return }
                abandonQueue()
                transfer?.phase = .failed(error.localizedDescription)
                try? await Task.sleep(for: .seconds(4))
            }
            if transfer?.id == id { transfer = nil }
        }
    }

    private func abandonQueue() {
        for source in transferQueue + [transfer?.current?.source].compactMap({ $0 }) {
            FilePush.discardExport(source)
        }
        transferQueue = []
    }

    private func openInbox() {
        transfer = nil
        Task { try? await FilePush.openFolder(Self.inbox, device: device) }
    }

    private var panelConfirmed: Bool { lastConfirmation != nil }

    private var monitoredChannel: ObjectIdentifier? {
        panelConfirmed ? channel.map(ObjectIdentifier.init) : nil
    }

    private var connectionMessage: String {
        if channel != nil && !panelConfirmed { return "正在确认手机已息屏…" }
        return reconnecting ? "连接中断，正在重新寻找手机…" : "正在连接手机…"
    }

    private func pause(_ reason: String) {
        let connection = channel
        resetDisplay()
        phone.pauseForPhone(reason)
        connection?.stop()
    }

    // VideoStream waits for this callback before starting audio, clipboard or video delivery.
    private func prepare(_ connection: ControlChannel) async throws {
        channel = connection
        let bridge = Bridge()
        while true {
            let state = await PhonePower.read(device: connection.device, using: bridge)
            try checkSession(connection)
            let wasAsleep = power == .asleep
            power = state.power
            if power == .unknown {
                pause("无法确认手机电源状态。")
                throw CancellationError()
            }
            if power == .awake {
                if state.keyguardLocked {
                    pause("手机已锁定，请先在手机上解锁。")
                    throw CancellationError()
                }
                if wasAsleep {
                    pause("手机已唤醒。")
                    throw CancellationError()
                }
                break
            }
            try await Task.sleep(for: .milliseconds(800))
        }

        connection.send(Control.displayPower(on: false))
        for _ in 0..<8 {
            try await Task.sleep(for: .milliseconds(150))
            try checkSession(connection)
            let panel = await PhysicalDisplay.read(device: connection.device, using: bridge)
            try checkSession(connection)
            if panel == .off {
                lastConfirmation = .now
                return
            }
            if panel != .on { break }
        }
        pause("未能确认手机实体屏已关闭。")
        throw CancellationError()
    }

    private func checkSession(_ connection: ControlChannel) throws {
        guard !Task.isCancelled, !MirrorPrivacy.shared.paused, phone.window != nil,
              channel === connection else { throw CancellationError() }
    }

    private func wakePhone() {
        guard !MirrorPrivacy.shared.paused, !panelConfirmed, power == .asleep else { return }
        channel?.send(Control.key(.wakeUp))
    }

    private var controls: TitleBar {
        TitleBar(window: phone.window) { command in
            switch command {
            case .recent: channel?.send(Control.key(.recent))
            case .home: channel?.send(Control.key(.home))
            case .back: channel?.send(Control.key(.back))
            case .bestSize:
                Task {
                    guard let inches = await PhoneSize.read(device: device, using: Bridge()) else { return }
                    phone.window?.fitPhysical(inches: inches)
                }
            }
        }
    }

    private func resetDisplay() {
        power = .unknown
        lastConfirmation = nil
        ready = false
        channel = nil
        audioAvailable = nil
        screen.layer.isHidden = true
        screen.layer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
    }

    @MainActor private func render(_ packet: VideoStream.Packet) async throws {
        guard !Task.isCancelled, !MirrorPrivacy.shared.paused, phone.window != nil else { throw CancellationError() }
        let renderer = screen.layer.sampleBufferRenderer
        switch packet {
        case .reconnecting:
            if panelConfirmed {
                pause("与手机的连接已中断。")
                throw CancellationError()
            }
            resetDisplay()
            reconnecting = true
        case .audioAvailable(let available):
            audioAvailable = available
        case .clipboard(let text):
            guard panelConfirmed else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        case .control(let connection):
            try await prepare(connection)
        case .size(let width, let height):
            guard width > 0, height > 0 else { throw Bridge.Failure("视频尺寸无效。") }
            size = CGSize(width: width, height: height)
            phone.window?.fit(video: size)
        case .configuration(let bytes):
            renderer.flush()
            try screen.decoder.configure(bytes)
        case .frame(let bytes):
            guard panelConfirmed else { throw CancellationError() }
            if renderer.status == .failed { throw Bridge.Failure("视频解码失败，请重试。") }
            renderer.enqueue(try screen.decoder.sample(bytes))
            if !ready {
                screen.layer.isHidden = false
                ready = true
            }
        }
    }
}

@MainActor private final class Screen {
    let layer = AVSampleBufferDisplayLayer()
    var decoder = H264()
}

private struct Display: NSViewRepresentable {
    let screen: Screen
    let channel: ControlChannel?
    let video: CGSize
    let dropping: (Bool) -> Void
    let drop: (NSPasteboard) -> Bool
    var preferences = ScrollPreferences()

    func makeNSView(context: Context) -> InputView {
        let view = InputView()
        screen.layer.videoGravity = .resizeAspect
        // A hosted layer keeps Core Animation's implicit actions, so every resize step would animate
        // the video's frame behind the window's and flicker.
        screen.layer.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull()]
        view.layer = screen.layer
        view.wantsLayer = true
        view.registerForDraggedTypes([.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map {
            NSPasteboard.PasteboardType($0)
        })
        return view
    }

    func updateNSView(_ view: InputView, context: Context) {
        view.channel = channel
        view.video = video
        view.reverseHorizontal = preferences.reverseHorizontal
        view.contentFollowsFingers = preferences.contentFollowsFingers
        view.dropping = dropping
        view.drop = drop
    }
}
